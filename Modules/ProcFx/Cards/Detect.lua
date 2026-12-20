-- Proc detection for the cards, pure logic: time and every signal are handed in, nothing here reads the game.
-- Ported from ZENIAL Crit (Procs.lua) without the class gate and with a third source:
--   "extra"    an extra attack of any origin (combat text EXTRA_ATTACKS of the own unit)
--   "cooldown" Windfury Weapon / Totem, found by their cooldown event (spell IDs as data, no class check)
--   "spell"    an own SPELL_DAMAGE line right after an own swing without an own cast or channel before it
-- A proc is emitted once, after its lines had time to arrive (the settle delay); there is no update call.
-- Known limits of the heuristics (accepted, see the Task 6 report):
--   * no Windfury grant signal: a Windfury burst can show as an "extra" card when the cooldown source is off or rejected;
--   * with an unreadable GUID two targets compare equal (only the target revision tells them apart);
--   * a projectile spell cast more than 1.5 s earlier can give a false spell card;
--   * a spell card shows on the swing's target even if the line hit another mob; no target nameplate, no card.
-- Combat log lines stay opaque: only their public kind (from the line colour) is read, the line is carried through.
local ADDON, ns = ...
local D = {}
ns.ProcFx = ns.ProcFx or {}
ns.ProcFx.Cards = ns.ProcFx.Cards or {}
ns.ProcFx.Cards.Detect = D

local ipairs, pairs, type, math, table, setmetatable = ipairs, pairs, type, math, table, setmetatable

D.WEAPON_IDS = { 439440, 16361 }
D.TOTEM_IDS = { 8516, 10608, 10610 }
D.STORMSTRIKE = 17364
D.SWING_LAG = 0.20   -- weapon: the proc event follows the swing (or Stormstrike) at most this long
D.TOTEM_LAG = 0.25
D.SWING_LEAD = 0.05  -- the event may come this much BEFORE the swing: it waits for the swing
D.WEAPON_GAP = 1.4   -- shortest distance between two accepted weapon procs
D.TOTEM_GAP = 0.6
D.CAST_GUARD = 0.5   -- an own cast of the same totem this short before rules the proc out
D.EXTRA_GAP, D.EXTRA_MIN_PERIOD, D.EXTRA_GRACE = 0.45, 1, 0.25
D.LINE_TAIL = 0.23        -- a strike's line follows its swing at most this long
D.LINE_MISS_TAIL = 0.42   -- a strike's miss line may come later
D.STRIKES_MAX = 2         -- Windfury Weapon strikes per proc (also the line cap of a spell proc)
D.SPELL_CAST_WINDOW = 1.5 -- an own cast this short before a spell line rules the spell proc out

local SWING_LAG, TOTEM_LAG, SWING_LEAD = D.SWING_LAG, D.TOTEM_LAG, D.SWING_LEAD
local WEAPON_GAP, TOTEM_GAP, CAST_GUARD = D.WEAPON_GAP, D.TOTEM_GAP, D.CAST_GUARD
local EXTRA_GAP, EXTRA_MIN_PERIOD, EXTRA_GRACE = D.EXTRA_GAP, D.EXTRA_MIN_PERIOD, D.EXTRA_GRACE
local LINE_TAIL, LINE_MISS_TAIL, STRIKES_MAX = D.LINE_TAIL, D.LINE_MISS_TAIL, D.STRIKES_MAX
local SPELL_CAST_WINDOW = D.SPELL_CAST_WINDOW
local STORMSTRIKE = D.STORMSTRIKE
local MAX_OPEN, MAX_ANCHORS, MAX_SEEN, MAX_LINES, LINE_KEEP, CAST_KEEP = 8, 8, 64, 24, 1.5, 3
local EPSILON = 1e-9
local MAX_CASTS, INNATE_RUN = 16, 2

-- Auto-repeat shots are no casts for the spell source's cast guard (an unreadable ID still counts as a cast).
local AUTO_REPEAT = { [75] = true, [2480] = true, [7918] = true, [7919] = true, [5019] = true }
D.AUTO_REPEAT = AUTO_REPEAT

-- spell ID -> family; the only table the cooldown handler touches for a foreign ID.
local family = {}
for _, id in ipairs(D.WEAPON_IDS) do family[id] = "weapon" end
for _, id in ipairs(D.TOTEM_IDS) do family[id] = "totem" end
D.Family = family

local totemSet = {}
for _, id in ipairs(D.TOTEM_IDS) do totemSet[id] = true end

local FAMILIES = { "weapon", "totem" }

local function window(fam) return fam == "weapon" and SWING_LAG or TOTEM_LAG end

local function finite(value) return type(value) == "number" and value > -math.huge and value < math.huge end

-- {unit, guid}: the unit token of the target at the swing and its public GUID (nil when protected).
local function targetSnapshot(ref)
    if type(ref) ~= "table" then return nil end
    local unit, guid = ref.unit, ref.guid
    if type(unit) ~= "string" or unit == "" or (guid ~= nil and (type(guid) ~= "string" or guid == "")) then
        return nil
    end
    return { unit = unit, guid = guid }
end

local function sameTarget(a, b) return a.unit == b.unit and a.guid == b.guid end

local function copyTarget(t) return { unit = t.unit, guid = t.guid } end

local M = {}
local Meta = { __index = M }

local function init(s)
    s.anchorAt = nil
    s.lastProc = {}
    s.castAt = { [8516] = -math.huge, [10608] = -math.huge, [10610] = -math.huge }
    s.cooldowns = {}
    s.pending = {}
    s.anchors = {}
    s.candidates = {}
    s.finalized = {}
    s.unkeyed = {}
    s.targetRevision = 0
    s.lines = {}
    s.lineSeq = 0         -- log order of the own lines (frames hold several lines at one time stamp)
    s.casts = {}          -- times of own cast starts/successes (spell source)
    s.channel = false
    s.swingAny = nil      -- last own swing of any hand {at, targetRef, revision}
    s.spellCands = {}
    s.candRun = 0         -- consecutive melee swings that had a spell candidate (innate on-hit effects)
    s.white = nil         -- own white lines that came just before their swing {at, missed, landed}
    s.lastExtraAt = nil
    s.extraGrant, s.droppedAnchorAt, s.lastSwing, s.castMark = nil, nil, nil, nil
    s.stats = {}          -- count of rejections by reason (diagnostics, tests)
end

-- config = {extra=bool, cooldown=bool, spell=bool}; missing keys mean off.
function D.New(config)
    local s = setmetatable({ nextID = 0, wantLines = false, onProc = nil, onDiag = nil,
        diag = { cards = {}, rejects = {} } }, Meta)
    s.config = { extra = false, cooldown = false, spell = false }
    init(s)
    if config then s:SetConfig(config) end
    return s
end

function M:SetOnProc(fn) self.onProc = fn end

-- A changed source switch starts the state afresh (open candidates belong to the old setting).
function M:SetConfig(config)
    local c, changed = self.config, false
    for _, key in ipairs({ "extra", "cooldown", "spell" }) do
        local on = type(config) == "table" and config[key] == true
        if c[key] ~= on then c[key], changed = on, true end
    end
    if changed then self:Reset() end
end

function M:Reset()
    init(self)
end

-- Whether cards wait for own combat-log lines (amounts are on and the log is ready). The "spell" source needs them.
function M:SetLines(enabled)
    self.wantLines = enabled == true
    if not self.wantLines then
        self.lines, self.castMark, self.lastSwing, self.spellCands, self.white = {}, nil, nil, {}, nil
    end
end

-- Diagnostics: the last DIAG_MAX weapon/totem cards and the last DIAG_MAX rejected cooldown events, numbers and short
-- notes only. They survive Reset; the glue copies each record to the saved variables (SetOnDiag).
D.DIAG_MAX = 20
local DIAG_MAX = D.DIAG_MAX

function D.RingPush(list, record, max)
    list[#list + 1] = record
    while #list > (max or DIAG_MAX) do table.remove(list, 1) end
end

local function diag(s, kind, record)
    D.RingPush(s.diag[kind], record, DIAG_MAX)
    if s.onDiag then s.onDiag(kind, record) end
end

function M:SetOnDiag(fn) self.onDiag = fn end

-- The rings {cards = {...}, rejects = {...}} (the live tables).
function M:Diagnostics() return self.diag end

local function stat(s, reason)
    if reason then s.stats[reason] = (s.stats[reason] or 0) + 1 end
end

-- The unkeyed claim keeps one representative per target and family (a second report of the same proc).
local function claimUnkeyed(s, fam, target, now)
    for index = #s.unkeyed, 1, -1 do
        local entry = s.unkeyed[index]
        if entry.untilAt <= now then
            table.remove(s.unkeyed, index)
        elseif entry.family == fam and sameTarget(entry.targetRef, target) then
            return "duplicate"
        end
    end
    if #s.unkeyed >= MAX_SEEN then return "queue_full" end
    local gap = fam == "weapon" and WEAPON_GAP or fam == "totem" and TOTEM_GAP or TOTEM_LAG
    s.unkeyed[#s.unkeyed + 1] = { family = fam, targetRef = target, untilAt = now + gap }
end

local function anchorFits(anchorAt, cooldownAt, lag)
    return anchorAt >= cooldownAt - lag - EPSILON and anchorAt <= cooldownAt + SWING_LEAD + EPSILON
end

-- The anchor of an event: the latest one at or before it (the hit that triggered the proc, measured a few ms
-- before the event; a Stormstrike 0.18 s earlier is not it), else the first one up to SWING_LEAD after it.
local function nearestAnchor(s, at, lag)
    local before, after
    for _, anchor in ipairs(s.anchors) do
        if anchor.targetRef and anchorFits(anchor.at, at, lag) then
            if anchor.at <= at + EPSILON then
                if not before or anchor.at >= before.at then before = anchor end
            elseif not after then
                after = anchor
            end
        end
    end
    return before or after
end

local function addCandidate(s, fam, cooldown)
    local lag = window(fam)
    local anchor = nearestAnchor(s, cooldown.at, lag)
    if not anchor then return end
    if #s.candidates >= MAX_OPEN then
        stat(s, "queue_full")
        return
    end
    local deadline = cooldown.at + lag
    local due
    -- With amounts the card waits until the strike lines (or a late extra swing) can be there.
    if s.wantLines then
        due = math.max(deadline, anchor.at + LINE_TAIL, fam == "totem" and anchor.at + EXTRA_GAP or 0,
            fam == "weapon" and anchor.at + TOTEM_LAG + EPSILON or 0)
    end
    s.candidates[#s.candidates + 1] = {
        family = fam, at = cooldown.at, deadline = deadline, due = due,
        spellID = cooldown.spellID, targetRef = cooldown.targetRef, revision = cooldown.revision, anchor = anchor,
    }
end

-- The own lines of one kind in a time span that no card has taken; misses count as a strike.
-- A line that an own cast marked belongs to that cast.
local function freeLines(s, from, to, damage, miss, missTo)
    local list = {}
    for _, entry in ipairs(s.lines) do
        if not entry.used and not entry.cast and entry.at >= from - EPSILON then
            if entry.kind == damage and entry.at <= to + EPSILON then
                list[#list + 1] = entry
            elseif miss and entry.kind == miss and entry.at <= (missTo or to) + EPSILON then
                list[#list + 1] = entry
            end
        end
    end
    return list
end

-- The line that came right after a swing (its own white line, landed or missed).
local function swingLines(s, anchor)
    local list = {}
    for _, entry in ipairs(s.lines) do
        if not entry.used and entry.after == anchor
            and (entry.kind == "SWING_DAMAGE" or entry.kind == "SWING_MISSED") then list[#list + 1] = entry end
    end
    return list
end

-- The next main-hand swing after a root swing (a granted extra attack), if exactly one; it may share the root's frame.
local function extraSwing(s, root)
    local seen, found = false, nil
    for _, anchor in ipairs(s.anchors) do
        if anchor == root then
            seen = true
        elseif seen and anchor.swing and anchor.at <= root.at + EXTRA_GAP + EPSILON then
            if found then return nil end
            found = anchor
        end
    end
    return found
end

-- Windfury Weapon from Stormstrike: the spell lines from the cast on in log order, the cast's own marked lines included.
-- The first is Stormstrike's own and is left out (with a proc its line comes first and the strike lines follow).
local function strikeLines(s, at, to)
    local list, own = {}, false
    for _, entry in ipairs(s.lines) do
        if not entry.used and entry.at >= at - EPSILON and (not entry.cast or entry.castAt == at)
            and ((entry.kind == "SPELL_DAMAGE" and entry.at <= to + EPSILON)
                or (entry.kind == "SPELL_MISSED" and entry.at <= at + LINE_MISS_TAIL + EPSILON)) then
            if own then list[#list + 1] = entry else own = true end
        end
    end
    return list
end

-- The white line of a melee swing: the own SWING line that came with its event (it may come SWING_LEAD before it).
local function whiteLine(s, root)
    local best
    for _, entry in ipairs(s.lines) do
        if not entry.used and (entry.kind == "SWING_DAMAGE" or entry.kind == "SWING_MISSED")
            and entry.at >= root.at - SWING_LEAD - EPSILON and entry.at <= root.at + SWING_LEAD + EPSILON then
            if entry.after == root then return entry end
            best = best or entry
        end
    end
    return best
end

-- The latest Stormstrike anchor of the own casts after a swing (not a swing itself).
local function laterStormstrike(s, root)
    local found
    for _, anchor in ipairs(s.anchors) do
        if not anchor.swing and anchor.at >= root.at - EPSILON then found = anchor end
    end
    return found
end

-- The spell lines that follow a swing, in log order: after its white line (a line before it is another hit's), up to
-- SWING_LEAD before the swing event. Lines of a Stormstrike cast after the swing are that cast's: of its frame's lines
-- one beside its own is read as the swing's (the swing's proc line comes first); a line unmarked at or after that
-- cast leaves the card ambiguous. When the cast's own line already stands before the white line (Stormstrike struck
-- first in the same frame, his log of 2026-12-20), the cast has its line: its marked lines after the white line are the
-- swing's and later unmarked lines are not the cast's. Stormstrike writes one line of its own (one weapon in Forever).
local function swingWindowLines(s, root, late)
    local at = root.at
    local to = at + (late and LINE_MISS_TAIL or LINE_TAIL)
    local white = whiteLine(s, root)
    local from = white and at - SWING_LEAD or at
    local strike = laterStormstrike(s, root)
    local ownBefore = false
    if strike and white then
        for _, entry in ipairs(s.lines) do
            if entry.cast and entry.castAt == strike.at and entry.seq < white.seq
                and (entry.kind == "SPELL_DAMAGE" or entry.kind == "SPELL_MISSED") then ownBefore = true end
        end
    end
    local marked, ambiguous = {}, false
    for _, entry in ipairs(s.lines) do
        if not entry.used and (not white or entry.seq > white.seq) and entry.at >= from - EPSILON
            and ((entry.kind == "SPELL_DAMAGE" and entry.at <= to + EPSILON)
                or (entry.kind == "SPELL_MISSED" and entry.at <= at + LINE_MISS_TAIL + EPSILON)) then
            if entry.cast then
                if strike and entry.castAt == strike.at then marked[#marked + 1] = entry end
            elseif strike and not ownBefore and entry.at >= strike.at - EPSILON then
                ambiguous = true
            end
        end
    end
    local keep = #marked == 2 and marked[1] or nil
    local list = {}
    for _, entry in ipairs(s.lines) do
        if not entry.used and (not white or entry.seq > white.seq) and entry.at >= from - EPSILON
            and ((entry.kind == "SPELL_DAMAGE" and entry.at <= to + EPSILON)
                or (entry.kind == "SPELL_MISSED" and entry.at <= at + LINE_MISS_TAIL + EPSILON)) then
            if (not entry.cast) or entry == keep or (ownBefore and entry.castAt == strike.at) then list[#list + 1] = entry end
        end
    end
    return list, ambiguous
end

-- The lines of a weapon card from one root, and whether foreign lines make them ambiguous.
local function weaponLines(s, root, late)
    if not root.swing then return strikeLines(s, root.at, root.at + (late and LINE_MISS_TAIL or LINE_TAIL)), false end
    return swingWindowLines(s, root, late)
end

-- Weapon card: a swing and a Stormstrike close together both fit the event. The root that has lines wins; a swing with
-- its own lines before Stormstrike's wins over a Stormstrike with one strike or none. Returns root, lines, ambiguous.
local function chooseWeaponRoot(s, root, cdAt, late)
    local list, ambiguous = weaponLines(s, root, late)
    local alt
    if #list > 0 or ambiguous then
        if root.swing or #list > 1 then return root, list, ambiguous end
        for _, anchor in ipairs(s.anchors) do
            if anchor.swing and anchor.targetRef and anchor.at <= root.at + EPSILON and whiteLine(s, anchor)
                and (not cdAt or anchorFits(anchor.at, cdAt, SWING_LAG)) then
                alt = anchor
            end
        end
    else
        for _, anchor in ipairs(s.anchors) do
            if anchor ~= root and anchor.targetRef and (anchor.swing and true or false) ~= (root.swing and true or false)
                and (not cdAt or anchorFits(anchor.at, cdAt, SWING_LAG)) and anchor.at <= (cdAt or root.at) + SWING_LEAD + EPSILON then
                alt = anchor
            end
        end
    end
    if alt then
        local other, mixed = weaponLines(s, alt, late)
        if #other > 0 and not mixed then return alt, other, false end
    end
    return root, list, ambiguous
end

-- The lines a card of this family would choose from. A re-armed (late) card accepts lines up to the miss tail.
local function selectLines(s, fam, root, extra, late)
    local at = root.at
    local to = at + (late and LINE_MISS_TAIL or LINE_TAIL)
    if fam == "weapon" then
        return weaponLines(s, root, late)
    end
    -- A shaman's own totem from Stormstrike: its extra attack is the first spell line after Stormstrike's own.
    if fam == "totem" and not root.swing then return strikeLines(s, at, to) end
    extra = extra or extraSwing(s, root)
    if extra then return swingLines(s, extra) end
    -- A shaman's own totem: its extra attack is a spell line; the weapon took the strikes after it.
    if fam == "totem" then return swingWindowLines(s, root, late) end
    return {}
end

local function lineHit(entry)
    entry.used = true
    return { at = entry.at, kind = entry.kind, line = entry.line, reason = entry.reason,
        miss = (entry.kind == "SWING_MISSED" or entry.kind == "SPELL_MISSED") or nil }
end

-- Lines of a settled card from the own lines of its swing. Ambiguity leaves the title only.
local function attachLines(s, result, root, extra, late)
    result.late = late == true or nil
    if not s.wantLines then result.note = "lines_off"; return end
    if type(root) ~= "table" or (not root.swing and result.family ~= "weapon" and result.family ~= "totem") then
        result.note = "no_swing_root"
        return
    end
    local fam, picked = result.family, nil
    local origin = root
    local list, ambiguous
    if fam == "weapon" then
        root, list, ambiguous = chooseWeaponRoot(s, root, result.triggerAt, late)
    else
        list, ambiguous = selectLines(s, fam, root, extra, late)
    end
    result.lineCount = #list
    result.anchorKind = root.swing and "swing" or "strike"
    result.ambiguous = ambiguous or nil
    if fam == "weapon" then
        -- A totem proc on the same swing writes one more spell line (a shaman's own totem), before or after the strikes
        -- (both orders seen, 2026-11-29 and 2026-12-11) and as unreadable as they are. Weapon and totem become one card
        -- with all three lines in log order (owner's choice 2026-12-11); the totem's own card is dropped.
        local want = STRIKES_MAX
        for _, candidate in ipairs(s.candidates) do
            if candidate.family == "totem" and (candidate.anchor == root or candidate.anchor == origin) and not candidate.merged then
                candidate.merged = true
                result.alsoSpellID = candidate.spellID
                want = STRIKES_MAX + 1
            end
        end
        -- An innate on-hit effect (a Flametongue totem) writes one more line per landed hit, after the strikes: while
        -- one is known (the run that also keeps the spell cards away), more lines are no ambiguity and the strikes are
        -- the first ones. Any other line more leaves the card without figures (never a foreign figure).
        if #list >= 1 and not ambiguous and (#list <= want or s.candRun >= INNATE_RUN) then
            picked = {}
            for index = 1, math.min(#list, want) do picked[#picked + 1] = list[index] end
        end
        result.want = want
    elseif #list == 1 and not ambiguous then
        picked = list
    end
    local function record()
        if fam ~= "weapon" and fam ~= "totem" then return end
        diag(s, "cards", { t = result.triggerAt, family = fam, note = result.note, lines = #list,
            want = result.want, anchor = result.anchorKind, late = result.late == true, merged = result.alsoSpellID ~= nil,
            ambiguous = ambiguous == true })
    end
    if not picked then
        result.note = (#list == 0 and not ambiguous) and "none" or "many"
        record()
        result.want = nil
        return
    end
    result.note = "ok"
    record()
    local hits = {}
    for _, entry in ipairs(picked) do hits[#hits + 1] = lineHit(entry) end
    result.hits = hits
    result.complete = #hits == (result.want or 1)
    result.want = nil
end

local function publish(s, result)
    if #s.finalized >= MAX_OPEN then
        stat(s, "queue_full")
        return
    end
    local fam = result.family
    s.nextID = s.nextID + 1
    result.id = s.nextID
    result.source = fam == "extra" and "extra" or fam == "spell" and "spell" or "cooldown"
    s.finalized[#s.finalized + 1] = result
end

local function due(at, now, inclusive) return at < now or (inclusive and at == now) end

-- A recognized own proc shows its name on the swing's target if nothing contradicts it.
local function fallbackTarget(s, candidate)
    local lag = window(candidate.family)
    if s.droppedAnchorAt and s.droppedAnchorAt >= candidate.at - lag - EPSILON then return nil, "card_dropped_anchor" end
    local cast = s.castAt[candidate.spellID]
    if cast and cast >= candidate.at - CAST_GUARD and cast <= candidate.deadline then return nil, "card_own_cast" end
    -- The target is the swing's own: every fitting anchor must know it, and all must agree.
    local target
    for _, anchor in ipairs(s.anchors) do
        if anchorFits(anchor.at, candidate.at, lag) then
            if not anchor.targetRef then return nil, "card_no_target" end
            if target and not sameTarget(target, anchor.targetRef) then return nil, "card_targets_differ" end
            -- Same target view as the swing, yet another target: the event does not belong to it.
            if candidate.targetRef and candidate.revision == anchor.revision
                and not sameTarget(candidate.targetRef, anchor.targetRef) then
                return nil, "card_targets_differ"
            end
            target = anchor.targetRef
        end
    end
    if not target then return nil, "card_no_target" end
    return target
end

local function settleExtra(s, now)
    local grant = s.extraGrant
    if not grant or now < grant.deadline then return end
    s.extraGrant = nil
    if grant.revision ~= s.targetRevision then return end
    if s.droppedAnchorAt and s.droppedAnchorAt >= grant.at - EXTRA_GAP then return end

    -- Windfury found by its cooldown takes precedence over the generic combat-text notification.
    local windfury = math.max(s.lastProc.weapon or -math.huge, s.lastProc.totem or -math.huge)
    if windfury >= grant.at - EXTRA_GAP and windfury <= grant.deadline then return end

    local previous, root, extra
    for _, anchor in ipairs(s.anchors) do
        if anchor.period and anchor.at >= grant.at - EXTRA_GAP and anchor.at <= grant.at + EXTRA_GAP then
            if anchor.revision ~= grant.revision or not anchor.targetRef or not sameTarget(anchor.targetRef, grant.targetRef) then
                return
            end
            if previous and previous.period >= EXTRA_MIN_PERIOD and anchor.at >= previous.at
                and anchor.at - previous.at <= EXTRA_GAP then
                if grant.paired then extra = nil else root, extra = previous, anchor end
                grant.paired = true
            end
            previous = anchor
        end
    end
    if grant.paired and not claimUnkeyed(s, "extra", grant.targetRef, grant.at) then
        local result = { family = "extra", triggerAt = grant.at, targetRef = grant.targetRef,
            spellID = grant.spellID, hits = {}, complete = false }
        if extra then attachLines(s, result, root, extra) end
        publish(s, result)
    end
end

local function rearmHasLines(s, candidate, anchor)
    local list, ambiguous
    if candidate.family == "weapon" then
        local _
        _, list, ambiguous = chooseWeaponRoot(s, anchor, candidate.at, false)
    else
        list, ambiguous = selectLines(s, candidate.family, anchor, nil, false)
    end
    return #list > 0 or ambiguous == true
end

-- A due card with no line yet waits once more, up to the miss tail.
local function rearm(s, candidate)
    local anchor = candidate.anchor
    if not s.wantLines or candidate.due == nil or candidate.late or type(anchor) ~= "table"
        or (not anchor.swing and candidate.family ~= "weapon" and candidate.family ~= "totem")
        or anchor.at + LINE_MISS_TAIL <= candidate.due
        or rearmHasLines(s, candidate, anchor) then return false end
    candidate.late, candidate.due = true, anchor.at + LINE_MISS_TAIL
    return true
end

local function expireRecords(s, now, inclusive)
    local ready, any = {}, false
    for _, candidate in ipairs(s.candidates) do
        if due(candidate.due or candidate.deadline, now, inclusive) then
            if not rearm(s, candidate) or due(candidate.due, now, inclusive) then
                ready[candidate], any = true, true
            end
        end
    end
    if not any then return end
    local retained, order = {}, {}
    -- The weapon takes its strike lines before a totem on the same swing takes what is left.
    for _, candidate in ipairs(s.candidates) do
        if ready[candidate] and candidate.family == "weapon" then order[#order + 1] = candidate end
    end
    for _, candidate in ipairs(s.candidates) do
        if ready[candidate] and candidate.family ~= "weapon" then order[#order + 1] = candidate end
        if not ready[candidate] then retained[#retained + 1] = candidate end
    end
    for _, candidate in ipairs(order) do
        local target, why
        if candidate.merged then
            why = "card_merged"
        else
            target, why = fallbackTarget(s, candidate)
        end
        if target then
            local claimed = claimUnkeyed(s, candidate.family, target, candidate.at)
            if claimed then
                stat(s, "card_" .. claimed)
            else
                local result = { family = candidate.family, triggerAt = candidate.at, spellID = candidate.spellID,
                    targetRef = target, hits = {}, complete = false }
                attachLines(s, result, candidate.anchor, nil, candidate.late)
                publish(s, result)
            end
        else
            stat(s, why)
        end
    end
    -- a totem merged into the weapon's card on the same swing has no card of its own, even when it is not due yet
    local kept = {}
    for _, candidate in ipairs(retained) do
        if candidate.merged then stat(s, "card_merged") else kept[#kept + 1] = candidate end
    end
    s.candidates = kept
end

-- Spell source ---------------------------------------------------------------------------------------------------

local function castBefore(s, at)
    for _, cast in ipairs(s.casts) do
        if cast >= at - SPELL_CAST_WINDOW - EPSILON and cast <= at + EPSILON then return true end
    end
    return false
end

-- Another source already covers this swing (a Windfury cooldown, a pending one, or an extra attack).
local function coveredElsewhere(s, swingAt)
    local from, to = swingAt - SWING_LEAD - EPSILON, swingAt + LINE_TAIL + EPSILON
    for _, fam in ipairs(FAMILIES) do
        local at = s.lastProc[fam]
        if at and at >= from and at <= to then return true end
        local pending = s.pending[fam]
        if pending and pending.at >= from and pending.at <= to then return true end
    end
    for _, candidate in ipairs(s.candidates) do
        if candidate.at >= from and candidate.at <= to then return true end
    end
    local grant = s.extraGrant
    if grant and grant.at >= swingAt - EXTRA_GAP - EPSILON and grant.at <= swingAt + EXTRA_GAP + EPSILON then return true end
    local last = s.lastExtraAt
    return last ~= nil and last >= swingAt - EXTRA_GAP - EPSILON and last <= swingAt + EXTRA_GAP + EPSILON
end

local function settleSpell(s, now, inclusive)
    if #s.spellCands == 0 then return end
    local keep = {}
    for _, cand in ipairs(s.spellCands) do
        if not due(cand.due, now, inclusive) then
            keep[#keep + 1] = cand
        elseif s.config.spell and s.wantLines then
            local swing = cand.swing
            if castBefore(s, cand.lineAt) then
                stat(s, "spell_own_cast")
            elseif coveredElsewhere(s, swing.at) then
                stat(s, "spell_covered")
            elseif not swing.targetRef or swing.revision ~= s.targetRevision then
                stat(s, "spell_no_target")
            else
                local result = { family = "spell", triggerAt = swing.at, targetRef = swing.targetRef,
                    hits = {}, complete = false, note = "ok" }
                if cand.many then
                    result.note = "many"
                else
                    for _, entry in ipairs(cand.entries) do result.hits[#result.hits + 1] = lineHit(entry) end
                    result.complete = true
                end
                publish(s, result)
            end
        end
    end
    s.spellCands = keep
end

local function spellLine(s, now, entry)
    local swing = s.swingAny
    -- a line may come SWING_LEAD before its swing (frame order); never one already given to a swing
    if not swing or entry.spellDone or now < swing.at - SWING_LEAD - EPSILON or now > swing.at + LINE_TAIL + EPSILON then
        return
    end
    local kind = entry.kind
    for _, cand in ipairs(s.spellCands) do
        if cand.swing == swing then
            entry.spellDone = true
            if kind == "SPELL_DAMAGE" or kind == "SPELL_MISSED" then
                if #cand.entries < STRIKES_MAX then cand.entries[#cand.entries + 1] = entry else cand.many = true end
            end
            return
        end
    end
    if kind ~= "SPELL_DAMAGE" then return end
    -- A swing that had a candidate counts for the run even when suppressed (an own cast does not restart it).
    swing.hadCand = true
    if s.channel or castBefore(s, now) then return end
    entry.spellDone = true
    -- Innate on-hit effects (a seal) write a spell line after every swing: after INNATE_RUN swings in a row with
    -- one, no more spell cards until a landed swing without one.
    if s.candRun >= INNATE_RUN then stat(s, "spell_innate"); return end
    if #s.spellCands >= MAX_OPEN then stat(s, "queue_full"); return end
    s.spellCands[#s.spellCands + 1] = { swing = swing, lineAt = now, due = swing.at + LINE_TAIL, entries = { entry } }
end

-- Emission -------------------------------------------------------------------------------------------------------

local function flush(s)
    while s.finalized[1] do
        local result = table.remove(s.finalized, 1)
        local proc = {
            id = result.id, source = result.source, spellID = result.spellID, family = result.family,
            target = copyTarget(result.targetRef), time = result.triggerAt, lines = result.hits,
            complete = result.complete, note = result.note, alsoSpellID = result.alsoSpellID,
        }
        if s.onProc then s.onProc(proc) end
    end
end

-- Earliest moment Expire has something to do (nil when idle).
function M:Deadline()
    local at = self.extraGrant and self.extraGrant.deadline or math.huge
    for _, candidate in pairs(self.pending) do at = math.min(at, candidate.at + SWING_LEAD + EPSILON) end
    for _, candidate in ipairs(self.candidates) do at = math.min(at, candidate.due or candidate.deadline) end
    for _, cand in ipairs(self.spellCands) do at = math.min(at, cand.due) end
    if at ~= math.huge then return at end
end

function M:Expire(now)
    for _, fam in ipairs(FAMILIES) do
        local pending = self.pending[fam]
        if pending and due(pending.at + SWING_LEAD + EPSILON, now, true) then
            self.pending[fam] = nil
            stat(self, "no_swing")
        end
    end
    expireRecords(self, now, true)
    settleExtra(self, now)
    settleSpell(self, now, true)
    flush(self)
end

-- Closes every open candidate at once as "no swing" (end of a test).
function M:Settle()
    for _, fam in ipairs(FAMILIES) do
        if self.pending[fam] then self.pending[fam] = nil; stat(self, "no_swing") end
    end
end

-- Inputs ---------------------------------------------------------------------------------------------------------

local function settlePending(s, now, anchored)
    for _, fam in ipairs(FAMILIES) do
        local pending = s.pending[fam]
        if pending and (not anchored or now >= pending.at) then
            s.pending[fam] = nil
            if anchored and now - pending.at <= SWING_LEAD + EPSILON then
                s.lastProc[fam] = pending.at
                addCandidate(s, fam, pending)
            else
                stat(s, "no_swing")
            end
        end
    end
end

local function addAnchor(s, now, targetRef, period, swing)
    expireRecords(s, now, false)
    s.anchorAt = math.max(s.anchorAt or now, now)
    if #s.anchors >= MAX_ANCHORS then
        local dropped = table.remove(s.anchors, 1)
        s.droppedAnchorAt = math.max(s.droppedAnchorAt or dropped.at, dropped.at)
    end
    local anchor = { at = now, targetRef = targetSnapshot(targetRef), revision = s.targetRevision,
        period = period, swing = swing }
    s.anchors[#s.anchors + 1] = anchor
    -- The next own line in this frame is this swing's white line.
    s.lastSwing = swing and anchor or nil
    settlePending(s, now, true)
end

function M:OnTargetChanged()
    self.targetRevision = self.targetRevision + 1
end

-- hand 0 = main hand: an anchor for Windfury and extra attacks. Melee swings (hands 0 and 1) are swings for the
-- spell source; a ranged swing (hand 2, wand or auto-repeat shot) is none.
function M:OnSwing(now, hand, targetRef, period)
    if not finite(now) then return end
    if hand == 0 or hand == 1 then
        local prev = self.swingAny
        local swing = { at = now, targetRef = targetSnapshot(targetRef), revision = self.targetRevision }
        if prev and now - prev.at <= SWING_LEAD + EPSILON and now >= prev.at then
            -- both hands in one frame: one step of the run, their lines are still to come
            swing.hadCand, swing.missed, swing.landed = prev.hadCand, prev.missed, prev.landed
        elseif prev then
            -- A swing that did not land (its white line is a miss) writes no on-hit line: it leaves the run as it is.
            if prev.hadCand then
                self.candRun = self.candRun + 1
            elseif not (prev.missed and not prev.landed) then
                self.candRun = 0
            end
        end
        local white = self.white
        self.white = nil
        if white and white.at <= now + EPSILON and white.at >= now - SWING_LEAD - EPSILON then
            swing.missed, swing.landed = swing.missed or white.missed, swing.landed or white.landed
        end
        self.swingAny = swing
        -- Lines stored just before this swing (same frame, other order) belong to it. Also with the spell source off:
        -- the run of an innate effect counts for the Windfury card (settleSpell hands out no card then).
        for _, entry in ipairs(self.lines) do
            if not entry.spellDone and not entry.cast and entry.at <= now + EPSILON
                and entry.at >= now - SWING_LEAD - EPSILON then
                spellLine(self, entry.at, entry)
            end
        end
    end
    if hand == 0 then
        addAnchor(self, now, targetRef, finite(period) and period or nil, true)
    end
    flush(self)
end

-- Extra attack of any origin (combat text of the own unit).
function M:OnExtraAttack(now, targetRef, spellID)
    if not self.config.extra or not finite(now) then return end
    local target = targetSnapshot(targetRef)
    if not target then return end
    settleExtra(self, now)
    self.lastExtraAt = now
    local grant = self.extraGrant
    if grant and grant.revision == self.targetRevision and sameTarget(grant.targetRef, target) then
        if spellID and grant.spellID and spellID ~= grant.spellID then grant.mixed = true end
        if grant.mixed then grant.spellID = nil elseif spellID then grant.spellID = spellID end
    else
        self.extraGrant = { at = now, deadline = now + EXTRA_GAP + EXTRA_GRACE, targetRef = target,
            spellID = spellID, revision = self.targetRevision }
    end
    flush(self)
end

-- An own combat-log line, typed by its public colour (kind and, for a miss, the reason). The line itself stays
-- opaque: it is only carried to the card, never read, compared or stored beyond that.
function M:OnLogLine(now, kind, line, reason)
    if not self.wantLines or not finite(now) or type(kind) ~= "string" or line == nil then return end
    local lines = self.lines
    while lines[1] and (lines[1].at < now - LINE_KEEP or #lines >= MAX_LINES) do table.remove(lines, 1) end
    local swing = self.lastSwing
    self.lastSwing = nil
    -- The next line in the frame of an own cast is that cast's line (all of them for Stormstrike).
    local mark, cast = self.castMark, nil
    if mark then
        if mark.at == now then
            cast = true
            if not mark.whole then self.castMark = nil end
        else
            self.castMark = nil
        end
    end
    self.lineSeq = self.lineSeq + 1
    local entry = { at = now, seq = self.lineSeq, kind = kind, line = line, reason = reason, cast = cast, castAt = cast and now or nil,
        after = swing and swing.at == now and swing or nil }
    lines[#lines + 1] = entry
    if kind == "SWING_MISSED" or kind == "SWING_DAMAGE" then
        -- the white line of the last melee swing (same frame), or of the one whose event is still to come
        local any = self.swingAny
        local key = kind == "SWING_MISSED" and "missed" or "landed"
        if any and now >= any.at - EPSILON and now <= any.at + SWING_LEAD + EPSILON then
            any[key] = true
        else
            local white = self.white
            if not white or white.at ~= now then
                white = { at = now }
                self.white = white
            end
            white[key] = true
        end
    end
    spellLine(self, now, entry)
    flush(self)
end

local function noteCast(s, now)
    local casts = s.casts
    while casts[1] and casts[1] < now - CAST_KEEP do table.remove(casts, 1) end
    casts[#casts + 1] = now
    while #casts > MAX_CASTS do table.remove(casts, 1) end
end

-- An own cast succeeded (UNIT_SPELLCAST_SUCCEEDED of the player). Stormstrike is an anchor like a swing; an own
-- totem cast is remembered per ID. An own cast marks its own line, which never becomes a proc's amount; the
-- Windfury Weapon proc's own IDs mark nothing.
function M:OnCast(now, spellID, targetRef)
    if not finite(now) then return end
    if spellID ~= nil and AUTO_REPEAT[spellID] then return end
    noteCast(self, now)
    if self.wantLines and family[spellID] ~= "weapon" then
        self.castMark = { at = now, whole = spellID == STORMSTRIKE }
    end
    if spellID == STORMSTRIKE then
        addAnchor(self, now, targetRef)
    elseif totemSet[spellID] then
        self.castAt[spellID] = now
        local pending = self.pending.totem
        if pending and pending.spellID == spellID and now >= pending.at and now - pending.at <= SWING_LEAD + EPSILON then
            self.pending.totem = nil
            stat(self, "own_cast")
        end
    end
    flush(self)
end

-- UNIT_SPELLCAST_START / _CHANNEL_START of the player (channel = true for the latter).
function M:OnCastStart(now, channel)
    if not finite(now) then return end
    noteCast(self, now)
    if channel then self.channel = true end
end

function M:OnChannelStop()
    self.channel = false
end

function M:ObserveCooldownBaseline(spellID, active)
    if not family[spellID] or type(active) ~= "boolean" then return end
    if not self.cooldowns[spellID] then self.cooldowns[spellID] = { active = active, tracked = active } end
end

local function cooldownRejection(s, now, spellID, active, onGCD)
    if onGCD == true then return "cooldown_gcd" end
    local previous = s.cooldowns[spellID]
    if previous and previous.at and now < previous.at then return "out_of_order" end
    local tracked = (previous and previous.tracked) or (active == true and onGCD == false)
    s.cooldowns[spellID] = { at = now, active = active, tracked = tracked }
    -- Not for the totem: the client reports its proc's cooldown as active from one proc to the next; the swing in
    -- the window, the cast guard and the gap still apply.
    if active == true and previous and previous.active == true and family[spellID] ~= "totem" then
        return "cooldown_active"
    end
    if active == false and tracked then
        return previous.active == true and "cooldown_end" or "cooldown_inactive"
    end
end

-- SPELL_UPDATE_COOLDOWN of a known ID. Returns family, result ("proc"|"waiting"|"rejected"), reason, lag.
local function cooldownEvent(self, now, spellID, active, onGCD, targetRef)
    local fam = family[spellID]
    if not fam or not finite(now) then return nil end
    if not self.config.cooldown then return fam, "rejected", "off" end
    expireRecords(self, now, false)
    local reason = cooldownRejection(self, now, spellID, active, onGCD)
    if reason then return fam, "rejected", reason end
    -- A candidate that waited too long is closed first, then this event counts.
    local pending = self.pending[fam]
    if pending then
        if now - pending.at <= SWING_LEAD + EPSILON then return fam, "rejected", "too_soon" end -- the same proc, a second ID
        self.pending[fam] = nil
        stat(self, "no_swing")
    end
    if fam == "totem" then
        local cast = self.castAt[spellID]
        if now >= cast and now - cast < CAST_GUARD then return fam, "rejected", "own_cast" end
    end
    local last = self.lastProc[fam]
    local gap = fam == "weapon" and WEAPON_GAP or TOTEM_GAP
    if last and now >= last and now - last < gap then return fam, "rejected", "too_soon" end
    local lag = self.anchorAt and now - self.anchorAt
    local cooldown = { at = now, spellID = spellID, targetRef = targetSnapshot(targetRef), revision = self.targetRevision }
    if lag and lag >= 0 and lag <= window(fam) then
        self.lastProc[fam] = now
        addCandidate(self, fam, cooldown)
        return fam, "proc", nil, lag
    end
    self.pending[fam] = cooldown
    return fam, "waiting"
end

-- Records that settle inside the call (expireRecords) are handed out on every path.
function M:OnCooldown(now, spellID, active, onGCD, targetRef)
    local fam, result, reason, lag = cooldownEvent(self, now, spellID, active, onGCD, targetRef)
    if result == "rejected" and reason ~= "off" then diag(self, "rejects", { t = now, family = fam, reason = reason }) end
    flush(self)
    return fam, result, reason, lag
end

return D
