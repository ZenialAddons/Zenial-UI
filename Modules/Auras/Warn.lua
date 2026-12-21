local ADDON, ns = ...

local C, D, E, DB, Auras = ns.C, ns.D, ns.E, ns.DB, ns.Auras

local type, pairs, pcall, next, tostring = type, pairs, pcall, next, tostring
local GetTime = GetTime
local min = math.min

-- Auras: expiry warning and missing buffs (N-05, NOTIFICATIONS-PLAN.md).
--
-- 1. Expiry warning: the remaining-time text of an aura icon turns the theme's warning colour at or below
--    notify.expireAt seconds and the danger colour for the last seconds. Nothing in Lua compares a remaining time: the
--    client's duration text binding evaluates a colour curve on the remaining duration itself, also in combat and for
--    secret auras (DurationTextBinding:SetTextColorCurve(curve, property) of Blizzard_APIDocumentationGenerated/
--    DurationTextBindingObjectAPIDocumentation.lua:305; on the container path the same through the textColor option of
--    SetDurationText, AuraContainerUtilDocumentation.lua:328 and Blizzard_CustomAuraButton.lua:205). The API offers no
--    animation or alpha that follows a remaining time (the pandemic animations follow the refresh window, not a
--    threshold), so the colour is the whole warning; there is no pulse and no per-frame work.
-- 2. Missing long-term buffs, out of combat only: the addon learns which long self-buffs the player casts and
--    reminds in the alert row of the cooldown module when one is missing.
-- 3. Missing weapon enchantments (shaman weapon spells, poisons by spell, oils by spell), same rules: they are no auras
--    but temporary enchantments of the weapon (C_Item.GetWeaponEnchantInfo), so they are learned from an own spell that
--    is followed by a new enchantment of at least four minutes on a weapon slot, and judged by the slot's enchantment.

local Warn = {}
Auras.Warn = Warn

local KEY_CURVE, KEY_EXPIRY, KEY_READ, KEY_HINT = "auras.warn.curve", "auras.warn.expiry", "auras.warn.read",
    "auras.warn.hint"
local KEY_ENCHANT = "auras.warn.enchant"

-- Quiet failures --------------------------------------------------------------------------------------------------------

local logged = {}

-- At most three logged failures per key; never a breaker (the objects belong to the client).
local function noteFailure(key, err)
    logged[key] = (logged[key] or 0) + 1
    if logged[key] <= 3 then
        C.LogFailure(key, err)
    end
end

-- Expiry colours -----------------------------------------------------------------------------------------------------------

local DEFAULT_AT, DANGER_MAX = 5, 3
-- The step curve changes its value AT a point, so a point sits a hair above the threshold: "at or below" warns.
local EPS, FAR = 0.001, 31536000

-- The warning threshold in seconds (Advanced setting notify.expireAt).
function Warn.ExpireAt()
    local profile = DB.profile
    local value = profile and profile.notify and profile.notify.expireAt
    if type(value) ~= "number" or value ~= value or value < 1 then
        return DEFAULT_AT
    end
    return value
end

-- The remaining time below which the danger colour shows instead of the warning colour.
function Warn.DangerAt()
    return min(DANGER_MAX, Warn.ExpireAt() / 2)
end

-- Does the warning apply: all settings levels (notify.enabled, notify.auras.mode) are in
-- Notify.On. False once the client refused the colour curve (the feature then stays off for the session).
function Warn.Active()
    local Notify = ns.Notify
    if Warn.broken or type(Notify) ~= "table" or type(Notify.On) ~= "function" then
        return false
    end
    return Notify.On("expire") == true
end

-- The colour (r, g, b) the time text has at `seconds` remaining; nil = the normal text colour. The plain model of the
-- curve below, used where the remaining time is a plain number (the settings preview).
function Warn.ColorFor(seconds)
    if type(seconds) ~= "number" or not Warn.Active() then
        return nil
    end
    if seconds <= Warn.DangerAt() then
        return D.color("danger")
    elseif seconds <= Warn.ExpireAt() then
        return D.color("warning")
    end
    return nil
end

local curves, signature = {}, nil

-- A stepped colour curve over the remaining duration: danger, then warning, then the normal text colour. flat = only the
-- normal colour (undoes a warning that was applied before).
local function build(flat)
    local make = type(C_CurveUtil) == "table" and C_CurveUtil.CreateColorCurve
    if type(make) ~= "function" or type(Enum) ~= "table" or type(Enum.LuaCurveType) ~= "table" then
        return nil
    end
    local curve = make()
    curve:SetType(Enum.LuaCurveType.Step)
    local tr, tg, tb = D.color("text")
    local normal = CreateColor(tr, tg, tb, 1)
    if flat then
        curve:AddPoint(0, normal)
    else
        local wr, wg, wb = D.color("warning")
        local dr, dg, db = D.color("danger")
        curve:AddPoint(0, CreateColor(dr, dg, db, 1))
        curve:AddPoint(Warn.DangerAt() + EPS, CreateColor(wr, wg, wb, 1))
        curve:AddPoint(Warn.ExpireAt() + EPS, normal)
    end
    curve:AddPoint(FAR, normal)
    return curve
end

local function currentSignature()
    local parts = { Warn.ExpireAt() }
    for _, key in ipairs({ "text", "warning", "danger" }) do
        local r, g, b = D.color(key)
        parts[#parts + 1] = r + g * 7 + b * 49
    end
    return table.concat(parts, ":")
end

-- The curve for the current thresholds and theme colours, rebuilt when they change; nil when the client has none.
function Warn.Curve(flat)
    local sig = currentSignature()
    if sig ~= signature then
        signature = sig
        curves[1], curves[2] = nil, nil
    end
    local slot = flat and 2 or 1
    if not curves[slot] then
        -- client calls: a failure is logged (three times at most) and tried again at the next styling, never a breaker
        local ok, made = pcall(build, flat == true)
        if ok then
            curves[slot] = made
        else
            noteFailure(KEY_CURVE, made)
        end
    end
    return curves[slot]
end

local function property()
    local enum = type(Enum) == "table" and Enum.DurationTextBindingProperty
    return type(enum) == "table" and enum.RemainingDuration or nil
end

-- The colour curve of one text: warning curve when active, the flat curve when a warning was applied before, else nil.
-- Returns the textColor option table ({ curve, property }) and whether a warning (not the flat one) is meant.
local function colorOption(warned)
    local prop = property()
    if prop == nil or Warn.broken then
        return nil
    end
    local on = Warn.Active()
    if not on and not warned then
        return nil
    end
    local curve = Warn.Curve(not on)
    if not curve then
        return nil
    end
    return { curve = curve, property = prop }
end

-- Container path: SetDurationText of one button with the colour curve added. `parts` is the module's record of the
-- button (parts.warned = a colour curve was handed over before). Runs inside the creation callback or when the button may
-- be touched. A failure of the call WITH the curve and success WITHOUT it is the curve's fault: it is logged and the
-- feature stays off. A failure of both is the button's (it refused addon code) and goes on as before.
function Warn.SetDurationText(btn, fontString, options, parts)
    local textColor = colorOption(parts.warned)
    if not textColor then
        return btn:SetDurationText(fontString, options)
    end
    options.textColor = textColor
    local ok, err = pcall(btn.SetDurationText, btn, fontString, options)
    if ok then
        parts.warned = true
        return
    end
    options.textColor = nil
    local ok2, err2 = pcall(btn.SetDurationText, btn, fontString, options)
    if not ok2 then
        error(err2, 0)
    end
    Warn.broken = true
    noteFailure(KEY_EXPIRY, err)
end

-- Own icon path: the same curve on the icon's own duration text binding. Called from Auras.StyleIcon.
function Warn.StyleIcon(icon)
    local binding = icon.binding
    if not binding then
        return
    end
    -- the binding is our own: switching off clears the curve instead of handing over a flat one
    local textColor = Warn.Active() and colorOption(false) or nil
    if textColor then
        local set = binding.SetTextColorCurve
        if type(set) ~= "function" then
            Warn.broken = true -- this client's binding has no colour curve: the warning stays off, quietly
        else
            local ok, err = pcall(set, binding, textColor.curve, textColor.property)
            if ok then
                icon.zuiWarned = true
            else
                Warn.broken = true
                noteFailure(KEY_EXPIRY, err)
            end
        end
    end
    if not textColor and icon.zuiWarned and not Warn.broken then
        local clear = binding.ClearTextColorCurve
        local ok, err = pcall(clear, binding)
        if not ok then
            noteFailure(KEY_EXPIRY, err)
        end
        icon.zuiWarned = nil
        icon.time:SetTextColor(D.color("text"))
    end
end

-- Settings preview (plain remaining time): the time text in the colour the curve gives at `seconds`.
function Warn.PreviewColor(icon, seconds)
    local r, g, b = Warn.ColorFor(seconds)
    if r then
        icon.time:SetTextColor(r, g, b)
    else
        icon.time:SetTextColor(D.color("text"))
    end
end

-- Missing long-term buffs ------------------------------------------------------------------------------------------------

local KIND = "missing"
local MAX_LEARNED = 12
local MIN_DURATION = 300 -- seconds: a long-term buff has a finite duration of at least five minutes (forms, stances, stealth and mounts last "forever" and are no reminders)
local LEARN_WINDOW = 1 -- seconds after the cast in which its aura must show up
local CHECK_GAP = 0.5 -- at most one check per half second
local TICK = "zui_warn_check"
local EVENTS = { "UNIT_AURA", "UNIT_SPELLCAST_SUCCEEDED" }
local MAX_IMBUES = 8 -- learned weapon spells per class
local ENCHANT_MIN = 240 -- seconds: a fresh enchantment lasts at least four minutes (a plain refresh of a stone or oil may be shorter)
local ENCHANT_JUMP = 5 -- seconds: an expiry moving back by more than this means the enchantment was applied again
local INV_SLOT = { [0] = 16, [1] = 17 } -- Enum.WeaponSlot MainHand / OffHand -> inventory slot
local WEAPON_CLASS, FISHING_POLE = 2, 20 -- item class "Weapon" and its sub class "Fishing Pole"

local module, frame
local running = false
local pending = {} -- spellID -> time until which an own cast waits for its aura
local held = {} -- spellID -> true: the alert row shows it
local fired = {} -- spellID -> true: the message of this missing period was sent
local lastCheck, timerOn = -1000, false
local snap = {} -- weapon slot -> { id, expires }: the enchantment seen last
local applied = {} -- weapon slot -> time a new enchantment of at least ENCHANT_MIN showed up
local wanted = {} -- spellID -> true: missing in this check (reused)
local names = {} -- name -> true: aura names of this check (reused)
local wantedName = {} -- family key or name -> spellID: the rank of a missing buff this check reminds of (reused)

local function classToken()
    local ok, _, class = pcall(UnitClass, "player")
    class = ok and C.plain(class) or nil
    if type(class) ~= "string" or class == "" then
        class = ns.Situation and ns.Situation.class
    end
    if type(class) == "string" and class ~= "" then
        return class
    end
end

-- The learned buffs of a class: DB.global.notify.buffs[class] = { [spellID] = true } (account wide); nil when none.
local function learned(class, create)
    local g = DB.global
    if type(g) ~= "table" or not class then
        return nil
    end
    local notify = g.notify
    if type(notify) ~= "table" then
        if not create then
            return nil
        end
        notify = {}
        g.notify = notify
    end
    local all = notify.buffs
    if type(all) ~= "table" then
        if not create then
            return nil
        end
        all = {}
        notify.buffs = all
    end
    local list = all[class]
    if type(list) ~= "table" and create then
        list = {}
        all[class] = list
    end
    return list
end

-- Rank families (UI-I-03, UI-I-05) ----------------------------------------------------------------------------------------------
-- The ranks of a spell come from the shared buff data (ns.BuffData, `ranks`: chains of spell ids in learning order; every chain
-- is one family). An id the data does not know is no member of a family: it stands for itself (and, for the display and the
-- check of buffs only, for the spells of its own name, as before). An entry with several chains means "any one of these"
-- (Lightning or Water Shield, the armors, aspects, blessings): its chains share one `alt` key, a rank of any of them covers all.
local familyIndex = {} -- class -> { [spellID] = { fam = "key:chain", rank = position in the chain, alt = "key" or nil } }

local function indexOf(class)
    local index = familyIndex[class]
    if index then
        return index
    end
    index = {}
    -- `classes` (the reminder entries) and `families` (rank chains of learned imbues and buffs without an entry of their own)
    for _, field in ipairs({ "classes", "families" }) do
        local data = type(ns.BuffData) == "table" and ns.BuffData[field]
        local entries = type(data) == "table" and data[class]
        if type(entries) == "table" then
            for _, entry in ipairs(entries) do
                if type(entry) == "table" and type(entry.ranks) == "table" then
                    local alt = #entry.ranks > 1 and ("a:" .. tostring(entry.key)) or nil
                    for c, chain in ipairs(entry.ranks) do
                        for position, id in ipairs(chain) do
                            if index[id] == nil then
                                index[id] = { fam = tostring(entry.key) .. ":" .. c, rank = position, alt = alt }
                            end
                        end
                    end
                end
            end
        end
    end
    familyIndex[class] = index
    return index
end

-- The family key of a spell id and its position in the family; nil when the data does not know the id.
local function familyOf(class, id)
    local rec = class and indexOf(class)[id]
    if rec then
        return rec.fam, rec.rank
    end
end
Warn.FamilyOf = familyOf

-- The key of the "any one of these" entry a spell id belongs to; nil for a spell without alternatives.
local function altOf(class, id)
    local rec = class and indexOf(class)[id]
    return rec and rec.alt or nil
end
Warn.AltOf = altOf

-- The next number of the learning order of a list ({ [id] = number }; an old `true` counts as 0, the oldest).
local function nextStamp(list)
    local top = 0
    for _, v in pairs(list) do
        if type(v) == "number" and v > top then
            top = v
        end
    end
    return top + 1
end

local function stampOf(v)
    return type(v) == "number" and v or 0
end

-- Is it fine to read and judge the player's auras: out of combat, auras not secret.
local function readable()
    return not C.fighting() and not C.inCombat() and not Auras.Restricted()
end

-- The player's auras of a filter; nil when the client has no reader or it raised (logged three times at most).
local function helpful(filter)
    local get = type(C_UnitAuras) == "table" and C_UnitAuras.GetUnitAuras
    if type(get) ~= "function" then
        return nil
    end
    local ok, auras = pcall(get, "player", filter)
    if not ok then
        noteFailure(KEY_READ, auras)
        return nil
    end
    return auras
end

local function plainNumber(v)
    v = C.plain(v)
    return type(v) == "number" and v or nil
end

-- The imbue memory of a class: DB.global.notify.imbues[class] = { spells = { [spellID] = slot }, current = { [slot] = spellID } }
-- (account wide); nil when there is none (or, without `create`, it is incomplete).
local function imbueStore(class, create)
    local g = DB.global
    if type(g) ~= "table" or not class then
        return nil
    end
    local notify = g.notify
    if type(notify) ~= "table" then
        if not create then
            return nil
        end
        notify = {}
        g.notify = notify
    end
    local all = notify.imbues
    if type(all) ~= "table" then
        if not create then
            return nil
        end
        all = {}
        notify.imbues = all
    end
    local store = all[class]
    if type(store) ~= "table" then
        if not create then
            return nil
        end
        store = {}
        all[class] = store
    end
    if type(store.spells) ~= "table" or type(store.current) ~= "table" then
        if not create then
            return nil
        end
        store.spells = type(store.spells) == "table" and store.spells or {}
        store.current = type(store.current) == "table" and store.current or {}
    end
    return store
end

local function fieldOf(record, key)
    return record[key]
end

-- One field of an aura record as a plain number; nil when the record raises or the value is secret.
local function numberField(record, key)
    local ok, value = pcall(fieldOf, record, key)
    if not ok then
        return nil
    end
    return plainNumber(value)
end

-- One field of an aura record as a plain string; nil when the record raises, the value is secret or empty.
local function stringField(record, key)
    local ok, value = pcall(fieldOf, record, key)
    if not ok then
        return nil
    end
    value = C.plain(value)
    return type(value) == "string" and value ~= "" and value or nil
end

-- Weapon enchantments ---------------------------------------------------------------------------------------------------

-- Walks the enchantment list of one weapon slot (the client returns a list of entries). Returns "has", seconds left and
-- the enchant id of the longest one, or "none", or "unreadable" (any secret field). Raises on a failing client call.
local function scanEnchant(get, slot)
    local list = get(slot)
    if C.secret(list) or type(list) ~= "table" then
        return "unreadable"
    end
    local left, id
    for _, entry in pairs(list) do
        if C.secret(entry) or type(entry) ~= "table" then
            return "unreadable"
        end
        local has, ms, eid = entry.hasEnchant, entry.timeLeft, entry.enchantID
        if C.secret(has) or C.secret(ms) or C.secret(eid) then
            return "unreadable"
        end
        if has == true then
            if type(ms) ~= "number" then
                return "unreadable"
            end
            if not left or ms / 1000 > left then
                left, id = ms / 1000, eid
            end
        end
    end
    if left then
        return "has", left, id
    end
    return "none"
end

local function readEnchant(slot)
    local get = type(C_Item) == "table" and C_Item.GetWeaponEnchantInfo
    if type(get) ~= "function" then
        return "unreadable"
    end
    local ok, state, left, id = pcall(scanEnchant, get, slot)
    if not ok then
        noteFailure(KEY_ENCHANT, state)
        return "unreadable"
    end
    return state, left, id
end

-- Reads both slots into the snapshot. With `detect`, a new enchantment (other enchant id or an expiry that moved back,
-- with at least ENCHANT_MIN left) is noted in `applied`.
local function readSlots(detect)
    local now = GetTime()
    for slot = 0, 1 do
        local state, left, id = readEnchant(slot)
        if state == "has" then
            local expires = now + left
            local prev = snap[slot]
            if detect and left >= ENCHANT_MIN and (not prev or prev.id ~= id or expires > prev.expires + ENCHANT_JUMP) then
                applied[slot] = now
            end
            prev = prev or {}
            prev.id, prev.expires = id, expires
            snap[slot] = prev
        elseif state == "none" then
            snap[slot] = nil
        end
    end
end

-- Is a weapon (not a fishing pole) in the weapon slot; false when unknown.
local function weaponIn(slot)
    local get = type(GetInventoryItemID) == "function" and GetInventoryItemID
    local info = type(C_Item) == "table" and C_Item.GetItemInfoInstant
    if not get or type(info) ~= "function" then
        return false
    end
    local ok, itemID = pcall(get, "player", INV_SLOT[slot])
    itemID = ok and C.plain(itemID) or nil
    if type(itemID) ~= "number" then
        return false
    end
    local ok2, _, _, _, _, _, classID, subClassID = pcall(info, itemID)
    if not ok2 then
        return false
    end
    classID, subClassID = C.plain(classID), C.plain(subClassID)
    return classID == WEAPON_CLASS and subClassID ~= FISHING_POLE
end

-- Learning: an own cast whose aura (same spell id, cast by the player) lasts at least five minutes or forever.
-- Only the highest rank of a spell stays in the list: lower ranks of the same family are removed. Returns true when something
-- was removed.
local function pruneRanks(class, list)
    local best = {}
    for id in pairs(list) do
        local fam, rank = familyOf(class, id)
        if fam and (not best[fam] or rank > best[fam]) then
            best[fam] = rank
        end
    end
    local removed = false
    for id in pairs(list) do
        local fam, rank = familyOf(class, id)
        if fam and rank < best[fam] then
            list[id] = nil
            fired[id] = nil
            removed = true
        end
    end
    return removed
end

-- The oldest entry of `list` ({ [id] = number | true }); `keep` (id -> true) is never taken.
local function oldest(list, keep)
    local pick, pickStamp
    for id, v in pairs(list) do
        if not (keep and keep[id]) then
            local s = stampOf(v)
            if not pick or s < pickStamp or (s == pickStamp and id < pick) then
                pick, pickStamp = id, s
            end
        end
    end
    return pick
end

local function learn(class, id)
    local list = learned(class, true)
    if not list then
        return
    end
    local fam, rank = familyOf(class, id)
    if list[id] then
        list[id] = nextStamp(list) -- cast again: the youngest entry
        return
    end
    if fam then
        for other in pairs(list) do
            local f2, r2 = familyOf(class, other)
            if f2 == fam and r2 > rank then
                return -- a higher rank of the spell is known: the lower one is not kept
            end
        end
    end
    if fam then
        for other in pairs(list) do
            if familyOf(class, other) == fam then
                list[other] = nil
                fired[other] = nil
            end
        end
    end
    local n = 0
    for _ in pairs(list) do
        n = n + 1
    end
    if n >= MAX_LEARNED then
        local old = oldest(list)
        if old then
            list[old] = nil
            fired[old] = nil
        end
    end
    list[id] = nextStamp(list)
    E.Fire("ZUI_WARN_BUFFS_CHANGED")
end

local function known(id)
    local CD = ns.CD
    return type(CD) == "table" and type(CD.Known) == "function" and CD.Known(id) == true
end

-- The id to remind of for a learned buff: the learned id when this character knows it, else the highest rank of the same
-- family that it does know (the learned lists are account-wide and keep only the highest rank, an alt may know less).
local function knownRankOf(class, id)
    if known(id) then
        return id
    end
    local fam = familyOf(class, id)
    if not fam then
        return nil
    end
    local best, bestRank
    for other, rec in pairs(indexOf(class)) do
        if rec.fam == fam and (not bestRank or rec.rank > bestRank) and known(other) then
            best, bestRank = other, rec.rank
        end
    end
    return best
end

local function learnImbue(class, id, slot)
    local store = imbueStore(class, true)
    if not store then
        return
    end
    -- the learning order (additive field; spells learned before have none and count as the oldest)
    if type(store.stamp) ~= "table" then
        store.stamp = {}
    end
    local isNew = store.spells[id] == nil
    local fam, rank = familyOf(class, id)
    if isNew and fam then
        -- one spell per family, the highest rank (the data decides, not the age): a higher rank that is known stands for it,
        -- lower ranks make room
        local lower
        for other in pairs(store.spells) do
            local f2, r2 = familyOf(class, other)
            if f2 == fam then
                if r2 > rank then
                    store.current[slot] = other
                    return
                end
                lower = lower or {}
                lower[#lower + 1] = other
            end
        end
        for _, other in ipairs(lower or {}) do
            store.spells[other], fired[other] = nil, nil
            if type(store.stamp) == "table" then
                store.stamp[other] = nil
            end
            for s, current in pairs(store.current) do
                if current == other then
                    store.current[s] = id
                end
            end
        end
    end
    if isNew then
        local n = 0
        for _ in pairs(store.spells) do
            n = n + 1
        end
        if n >= MAX_IMBUES then
            -- full: the oldest spell that is not the current one of a slot makes room
            local inUse = {}
            for _, current in pairs(store.current) do
                inUse[current] = true
            end
            local pick, pickStamp
            for spell in pairs(store.spells) do
                if not inUse[spell] then
                    local s = stampOf(store.stamp[spell])
                    if not pick or s < pickStamp or (s == pickStamp and spell < pick) then
                        pick, pickStamp = spell, s
                    end
                end
            end
            if not pick then
                return
            end
            store.spells[pick], store.stamp[pick], fired[pick] = nil, nil, nil
        end
    end
    store.spells[id], store.current[slot] = slot, id
    store.stamp[id] = nextStamp(store.stamp)
    if isNew then
        E.Fire("ZUI_WARN_BUFFS_CHANGED")
    end
end

-- Pairs a new enchantment with the youngest pending own spell the player knows (either event may come first).
local function matchImbue()
    if next(applied) == nil or next(pending) == nil or not readable() then
        return
    end
    local class = classToken()
    if not class then
        return
    end
    local now = GetTime()
    for slot, at in pairs(applied) do
        if at + LEARN_WINDOW < now then
            applied[slot] = nil
        else
            local best, bestUntil
            for id, untilTime in pairs(pending) do
                if untilTime >= now and (not bestUntil or untilTime > bestUntil) and known(id) then
                    best, bestUntil = id, untilTime
                end
            end
            if best then
                applied[slot], pending[best] = nil, nil
                learnImbue(class, best, slot)
            end
        end
    end
end

-- An own cast of a learned weapon spell makes it the current one of its slot (plain table access, also in combat).
local function noteCast(spellID)
    spellID = C.plain(spellID)
    if type(spellID) ~= "number" then
        return
    end
    local store = imbueStore(classToken(), false)
    local slot = store and store.spells[spellID]
    if slot ~= nil then
        store.current[slot] = spellID
    elseif store then
        -- another rank of a learned spell (the store keeps the highest known): that one is the current spell of its slot
        local class = classToken()
        local fam = familyOf(class, spellID)
        if fam then
            for id, s in pairs(store.spells) do
                if familyOf(class, id) == fam then
                    store.current[s] = id
                    break
                end
            end
        end
    end
end

local function learnPass()
    local now = GetTime()
    for id, untilTime in pairs(pending) do
        if untilTime < now then
            pending[id] = nil
        end
    end
    if next(pending) == nil then
        return
    end
    local auras = helpful("HELPFUL|PLAYER")
    if type(auras) ~= "table" then
        return
    end
    local class = classToken()
    if not class then
        return
    end
    for i = 1, #auras do
        local aura = auras[i]
        local id = numberField(aura, "spellId")
        if id and pending[id] then
            local duration = numberField(aura, "duration")
            if duration and duration >= MIN_DURATION then
                pending[id] = nil
                learn(class, id)
            end
        end
    end
end

-- Names and icons ------------------------------------------------------------------------------------------------------

local function spellName(id)
    local CD = ns.CD
    if type(CD) == "table" and type(CD.Name) == "function" then
        local ok, name = pcall(CD.Name, id)
        if ok and type(name) == "string" and name ~= "" then
            return name
        end
    end
    return tostring(id)
end

local function spellIcon(id)
    local CD = ns.CD
    if type(CD) == "table" and type(CD.Texture) == "function" then
        local ok, icon = pcall(CD.Texture, id)
        if ok then
            return icon
        end
    end
end

-- The learned buffs and weapon spells of the player's class, sorted by name, one entry per spell (the ranks of a spell
-- have their own ids; the data of the ranks decides, an id it does not know is grouped by its name):
-- { { spellID (the highest rank), ids (all ranks, ascending), name, icon[, weapon] }, ... }.
function Warn.Buffs()
    local out, seen, byKey, rankOf = {}, {}, {}, {}
    local class = classToken()
    local function add(id, weapon)
        local fam, rank = familyOf(class, id)
        local key = (weapon and "w:" or "b:") .. (fam or ("n:" .. spellName(id)))
        local entry = byKey[key]
        if not entry then
            entry = { spellID = id, ids = {}, name = spellName(id), icon = spellIcon(id), weapon = weapon or nil }
            byKey[key] = entry
            out[#out + 1] = entry
            rankOf[entry] = rank or id
        elseif (rank or id) > rankOf[entry] then
            entry.spellID, entry.icon, entry.name = id, spellIcon(id), spellName(id)
            rankOf[entry] = rank or id
        end
        entry.ids[#entry.ids + 1] = id
    end
    local list = learned(class, false)
    if list then
        for id in pairs(list) do
            seen[id] = true
            add(id, false)
        end
    end
    local store = imbueStore(class, false)
    if store then
        for id in pairs(store.spells) do
            if not seen[id] then
                add(id, true)
            end
        end
    end
    for i = 1, #out do
        table.sort(out[i].ids)
    end
    table.sort(out, function(a, b)
        if a.name ~= b.name then
            return a.name < b.name
        end
        return a.spellID < b.spellID
    end)
    return out
end

-- The reminders the alert row holds now, for the click surface (WarnClick.lua): { { id (the rank to cast), ids (every rank
-- of the entry), name, weapon }, ... } in the order of Warn.Buffs().
function Warn.Held()
    local out = {}
    local entries = Warn.Buffs()
    local class = classToken()
    for i = 1, #entries do
        local entry = entries[i]
        local seen = {}
        for j = 1, #entry.ids do
            local learnedId = entry.ids[j]
            -- the reminder may be held under the highest rank this character knows (an alt of a higher-rank main)
            local id = held[learnedId] and learnedId or (class and knownRankOf(class, learnedId))
            if id and held[id] and not seen[id] then
                seen[id] = true
                out[#out + 1] = { id = id, ids = entry.ids, name = entry.name, weapon = entry.weapon }
            end
        end
    end
    return out
end

-- Alert row (cooldown module) ------------------------------------------------------------------------------------------

-- ns.CD.HintHold / HintRelease are looked up at call time; true when the call went through.
local function hint(name, id)
    local CD = ns.CD
    local fn = type(CD) == "table" and CD[name]
    if type(fn) ~= "function" then
        return false
    end
    local ok, result = pcall(fn, id, KIND)
    if not ok then
        noteFailure(KEY_HINT, result)
        return false
    end
    return result == true
end

local function release(id)
    if held[id] then
        held[id] = nil
        hint("HintRelease", id)
        E.Fire("ZUI_WARN_HELD_CHANGED")
    end
end

local function releaseAll()
    local any = false
    for id in pairs(held) do
        held[id] = nil
        hint("HintRelease", id)
        any = true
    end
    if any then
        E.Fire("ZUI_WARN_HELD_CHANGED")
    end
    for id in pairs(fired) do
        fired[id] = nil
    end
end

-- Checking ---------------------------------------------------------------------------------------------------------------

local function playerFine()
    local ok, dead = pcall(UnitIsDeadOrGhost, "player")
    if not ok or C.plain(dead) ~= false then
        return false
    end
    if type(IsResting) == "function" and IsResting() == true then
        return false
    end
    if type(UnitOnTaxi) == "function" and UnitOnTaxi("player") == true then
        return false
    end
    return true
end

local present = {}
local presentFam = {} -- family key -> true: a rank of the family is up in this check (reused)
local presentAlt = {} -- alternative key -> true: a rank of any chain of the entry is up in this check (reused)
local wantedStamp = {} -- reminder key -> learning stamp of the buff it reminds of (reused)

local function sayMissing(id)
    if held[id] then
        return
    end
    -- only an accepted request counts: otherwise the next check tries again, without a message
    if not hint("HintHold", id) then
        return
    end
    held[id] = true
    E.Fire("ZUI_WARN_HELD_CHANGED")
    if not fired[id] then
        fired[id] = true
        local Notify = ns.Notify
        if type(Notify) == "table" and type(Notify.Fire) == "function" then
            pcall(Notify.Fire, KIND, nil, { spellID = id })
        end
    end
end

-- Buffs: the spell ids that are missing go into `wanted`. Returns false when the auras cannot be judged (unreadable, or
-- an aura whose spell id is secret may be any learned buff); nothing is then wanted from the buffs.
local function checkBuffs(list, Notify)
    local class = classToken()
    local auras = helpful("HELPFUL")
    if type(auras) ~= "table" then
        return false
    end
    local uncertain = false
    for id in pairs(present) do
        present[id] = nil
    end
    for name in pairs(names) do
        names[name] = nil
    end
    for key in pairs(wantedName) do
        wantedName[key] = nil
    end
    for fam in pairs(presentFam) do
        presentFam[fam] = nil
    end
    for key in pairs(presentAlt) do
        presentAlt[key] = nil
    end
    for key in pairs(wantedStamp) do
        wantedStamp[key] = nil
    end
    for i = 1, #auras do
        local record = auras[i]
        local id = numberField(record, "spellId")
        if id then
            present[id] = numberField(record, "duration") or true
            local fam = familyOf(class, id)
            if fam then
                presentFam[fam] = true
            end
            local alt = altOf(class, id)
            if alt then
                presentAlt[alt] = true
            end
            local name = stringField(record, "name")
            if name then
                names[name] = true
            end
        else
            uncertain = true
        end
    end
    if uncertain then
        return false
    end
    for id in pairs(list) do
        if present[id] == 0 then
            -- a permanent aura (form, stance, stealth, mount) was learned by an older version: forgotten
            list[id] = nil
            fired[id] = nil
            release(id)
            E.Fire("ZUI_WARN_BUFFS_CHANGED")
        else
            local fam, rank = familyOf(class, id)
            local alt = altOf(class, id)
            if present[id] or (fam and presentFam[fam]) or (alt and presentAlt[alt]) or (not fam and names[spellName(id)]) then
                -- another rank of the same spell is up (the family of the buff data; an id without family: the same name), or
                -- one of its alternatives (only one of them can be up)
                fired[id] = nil
                local mine = knownRankOf(class, id)
                if mine then
                    fired[mine] = nil
                end
            elseif knownRankOf(class, id) and Notify.On(KIND, id) then
                -- one reminder per spell: of several learned ranks the highest; for the highest known rank of the chain.
                -- Of several alternatives (Lightning or Water Shield) one reminder too: the one cast last.
                local mine = knownRankOf(class, id)
                local key = alt or fam or ("n:" .. spellName(id))
                local other = wantedName[key]
                local stamp = stampOf(list[id])
                local better = not other
                if other and familyOf(class, other) == familyOf(class, mine) then
                    local myRank = select(2, familyOf(class, mine)) or mine
                    local otherRank = select(2, familyOf(class, other)) or other
                    better = myRank > otherRank
                elseif other then
                    better = stamp > wantedStamp[key] or (stamp == wantedStamp[key] and mine > other)
                end
                if better then
                    if other then
                        wanted[other] = nil
                    end
                    wanted[mine], wantedName[key], wantedStamp[key] = true, mine, stamp
                end
            end
        end
    end
    return true
end

-- Weapon spells: the current spell of a weapon slot is missing when the slot holds a weapon without any enchantment.
local function checkWeapons(store, Notify)
    for slot, id in pairs(store.current) do
        if type(id) == "number" and store.spells[id] ~= nil and INV_SLOT[slot] then
            local state = readEnchant(slot)
            if state == "has" then
                fired[id] = nil
                local mine = knownRankOf(classToken(), id)
                if mine then
                    fired[mine] = nil
                end
            else
                -- the highest rank of the family this character knows (the store keeps only the highest learned one)
                local mine = state == "none" and weaponIn(slot) and knownRankOf(classToken(), id)
                if mine and Notify.On(KIND, id) then
                    wanted[mine] = true
                end
            end
        end
    end
end

local function check()
    lastCheck = GetTime()
    local Notify = ns.Notify
    local class = classToken()
    local list = learned(class, false)
    local store = imbueStore(class, false)
    if store and next(store.spells) == nil then
        store = nil
    end
    if not (running and type(Notify) == "table" and type(Notify.On) == "function") or not (list or store)
        or not readable() or not playerFine() then
        releaseAll()
        return
    end
    for id in pairs(wanted) do
        wanted[id] = nil
    end
    if store then
        checkWeapons(store, Notify)
    end
    local judged = true
    if list then
        judged = checkBuffs(list, Notify)
    end
    if not judged then
        -- nothing can be said about the buffs: a missing period that was shown starts anew (as releaseAll does)
        for id in pairs(fired) do
            if not wanted[id] then
                fired[id] = nil
            end
        end
    end
    -- what is held and no longer wanted (present, unknown, switched off, no longer learned) leaves the row
    for id in pairs(held) do
        if not wanted[id] then
            release(id)
        end
    end
    for id in pairs(wanted) do
        sayMissing(id)
    end
end

local function tickCheck()
    E.Cancel(TICK)
    timerOn = false
    check()
end

-- Bundled: a check at once when the last one is half a second old, else one when it is.
local function request()
    if timerOn then
        return
    end
    local wait = CHECK_GAP - (GetTime() - lastCheck)
    if wait <= 0 then
        check()
        return
    end
    timerOn = true
    E.Every(TICK, wait, tickCheck)
end

-- Events -----------------------------------------------------------------------------------------------------------------

local function onUnit(_, event, _, _, spellID)
    if not running then
        return
    end
    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        noteCast(spellID)
    end
    if C.fighting() then
        return
    end
    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        spellID = C.plain(spellID)
        if type(spellID) == "number" and readable() then
            pending[spellID] = GetTime() + LEARN_WINDOW
            matchImbue()
        end
        return
    end
    if not readable() then
        return
    end
    if next(pending) ~= nil then
        learnPass()
    end
    request()
end

local function onCombatStart()
    for id in pairs(pending) do
        pending[id] = nil
    end
    for slot in pairs(applied) do
        applied[slot] = nil
    end
    releaseAll()
end

local function onRest()
    if type(IsResting) == "function" and IsResting() == true then
        releaseAll()
    else
        request()
    end
end

local function onDeath()
    releaseAll()
end

local function onChange()
    if running then
        request()
    end
end

local function onWorld()
    releaseAll()
    if running then
        readSlots(false)
    end
    onChange()
end

-- A weapon enchantment appeared, changed or ran out: noted (and learned) out of combat, then judged anew.
local function onEnchant()
    if not running then
        return
    end
    local detect = readable()
    readSlots(detect)
    if detect then
        matchImbue()
    end
    if not C.fighting() then
        request()
    end
end

-- Another weapon: only taken into the snapshot, never counted as applied.
local function onWeaponSlot()
    if not running then
        return
    end
    for slot in pairs(applied) do
        applied[slot] = nil
    end
    readSlots(false)
    if not C.fighting() then
        request()
    end
end

-- Starts or stops the work with the module's enabled flag.
function Warn.Sync()
    local on = module ~= nil and module.enabled == true
    if on == running then
        return
    end
    running = on
    if on then
        local class = classToken()
        local list = class and learned(class, false)
        if list and pruneRanks(class, list) then
            E.Fire("ZUI_WARN_BUFFS_CHANGED")
        end
        readSlots(false)
        request()
    else
        for id in pairs(pending) do
            pending[id] = nil
        end
        for slot in pairs(applied) do
            applied[slot] = nil
        end
        for slot in pairs(snap) do
            snap[slot] = nil
        end
        releaseAll()
        E.Cancel(TICK)
        timerOn = false
    end
end

-- A setting that changes the expiry look: every display is styled again (waits while auras are restricted).
local function onSetting(_, path)
    if type(path) ~= "string" then
        return
    end
    if path == "modules.auras.enabled" then
        Warn.Sync()
    elseif path:find("^notify%.") then
        if path == "notify.expireAt" or path == "notify.enabled" or path == "notify.auras.mode" then
            Auras.RestyleAll()
        end
        onChange()
    end
end

local function onProfile()
    Warn.Sync()
    onChange()
end

-- Called by the module's OnEnable (the events belong to the module through its id).
function Warn.Enable(m)
    module = m
    if not frame then
        frame = CreateFrame("Frame")
    end
    E.UnitEvents(frame, m.id, "player", EVENTS, onUnit)
    m:On("PLAYER_REGEN_DISABLED", onCombatStart)
    m:On("PLAYER_REGEN_ENABLED", onChange)
    m:On("ADDON_RESTRICTION_STATE_CHANGED", onChange)
    m:On("PLAYER_ENTERING_WORLD", onWorld)
    m:On("PLAYER_UPDATE_RESTING", onRest)
    m:On("WEAPON_ENCHANT_CHANGED", onEnchant)
    m:On("WEAPON_SLOT_CHANGED", onWeaponSlot)
    m:On("PLAYER_DEAD", onDeath)
    m:On("PLAYER_ALIVE", onChange)
    m:On("PLAYER_UNGHOST", onChange)
    m:On("PLAYER_CONTROL_LOST", onChange)
    m:On("PLAYER_CONTROL_GAINED", onChange)
    m:On("ZUI_SETTING_CHANGED", onSetting)
    m:On("ZUI_PROFILE_CHANGED", onProfile)
    running = false
    Warn.Sync()
    if Auras.WarnClick then
        Auras.WarnClick.Enable(m)
    end
end

-- Stops everything the missing-buff reminder started: nothing stays in the alert row.
function Warn.Disable()
    running = false
    for id in pairs(pending) do
        pending[id] = nil
    end
    for slot in pairs(applied) do
        applied[slot] = nil
    end
    for slot in pairs(snap) do
        snap[slot] = nil
    end
    releaseAll()
    E.Cancel(TICK)
    timerOn = false
    if frame then
        E.ReleaseUnitFrame(frame)
    end
    if Auras.WarnClick then
        Auras.WarnClick.Disable()
    end
end
