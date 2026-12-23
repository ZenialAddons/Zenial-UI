local ADDON, ns = ...

local C, RM = ns.C, ns.RM

local type, pairs, pcall, tonumber = type, pairs, pcall, tonumber
local secret = C.secret

-- The evaluation of the reminders: what to show right now. Pure functions without frames, fachlich the warning system of
-- ZENIAL Utility (Modules/Reminders/Reminders.lua): states "missing", "expiring" (time left at or below the warning time, or
-- one charge left), "rank" (a higher rank is learned than the one that is up) and "group" (members in reach lack the buff).
-- Everything the client is asked goes through a reader (Ev.Client below; the tests hand in their own), so the rules can be
-- checked without the client. Detection is by spell ID; names only for the ranks the data does not list (the client gives the
-- name of an ID and of an aura in the same language). Auras are read only while they are readable: out of combat and while the
-- client does not make them secret. Nothing here allocates in the repeated path: the context keeps its tables.
local Ev = {}
RM.Eval = Ev

local POISONS = 2842 -- the rogue's Poisons skill: marks the poison entries of the buff data
local CHARGE_WARN = 1
local WEAPON_WARN = 180
local MAX_AURAS = 40

-- A short buff warns shortly before it ends, a long one earlier. An own value wins.
function Ev.WarnSeconds(duration, override)
    if type(override) == "number" and override > 0 then
        return override
    end
    duration = tonumber(duration) or 0
    if duration <= 0 then
        return 0
    end
    if duration < 600 then
        return 10
    end
    if duration <= 1800 then
        return 180
    end
    return 300
end

local function wipe(t)
    for k in pairs(t) do
        t[k] = nil
    end
end

-- Context --------------------------------------------------------------------------------------------------------------------

-- One context per user (the module has one). items[1..n] are the result of the last run; the tables are reused.
function Ev.NewContext(reader)
    return {
        read = reader or Ev.Client,
        items = {}, n = 0,
        rows = {}, rowCount = 0, byID = {}, byName = {}, -- the player's auras of the last scan
        scanned = false,         -- the last scan succeeded
        active = {},             -- tracking spell -> true
        hands = {},              -- weapon slot -> true: the hand has its icon
        groupCounts = {},        -- key -> members in reach without the buff
        units = {}, names = {},  -- scratch of the group count
        locked = false, pollWeapons = false, nextWake = nil,
    }
end

-- The player's auras ---------------------------------------------------------------------------------------------------------

-- Reads the player's buffs into the context. False (and nothing usable) when the auras are locked or any value is secret.
function Ev.Scan(ctx)
    local read = ctx.read
    local byID, byName = ctx.byID, ctx.byName
    wipe(byID)
    wipe(byName)
    ctx.rowCount = 0
    ctx.scanned = false
    if read.aurasLocked() then
        return false
    end
    local ok = read.scan(ctx)
    ctx.scanned = ok == true
    if not ctx.scanned then
        wipe(byID)
        wipe(byName)
        ctx.rowCount = 0
    end
    return ctx.scanned
end

-- Adds one plain aura to the scan (called by the reader). The row tables are reused.
function Ev.AddAura(ctx, spell, name, expires, duration, stacks)
    local n = ctx.rowCount + 1
    ctx.rowCount = n
    local row = ctx.rows[n]
    if not row then
        row = {}
        ctx.rows[n] = row
    end
    row.spell, row.name = spell, name
    row.expires, row.duration, row.stacks = tonumber(expires) or 0, tonumber(duration) or 0, tonumber(stacks) or 0
    if spell then
        ctx.byID[spell] = row
    end
    if name then
        ctx.byName[name] = row
    end
end

-- The aura of an entry: the row, the chain and the rank it matched (by ID), or only the row (group version, by name).
local function findAura(ctx, data)
    local byID, byName = ctx.byID, ctx.byName
    local ranks = data.ranks
    if ranks then
        for c = 1, #ranks do
            local chain = ranks[c]
            for r = 1, #chain do
                local row = byID[chain[r]]
                if row then
                    return row, c, r
                end
            end
        end
    end
    local also = data.also
    if also then
        for i = 1, #also do
            local row = byID[also[i]]
            if row then
                return row
            end
        end
    end
    if data.exact then
        return nil
    end
    -- names catch ranks the table does not list, in every client language (the client names both)
    local read = ctx.read
    if ranks then
        for c = 1, #ranks do
            local name = read.spellName(ranks[c][1])
            local row = name and byName[name]
            if row then
                return row, c
            end
        end
    end
    if also then
        for i = 1, #also do
            local name = read.spellName(also[i])
            local row = name and byName[name]
            if row then
                return row
            end
        end
    end
    return nil
end
Ev.FindAura = findAura

-- Learning ---------------------------------------------------------------------------------------------------------------------

local function knownAny(read, list)
    if not list then
        return true
    end
    for i = 1, #list do
        if read.known(list[i]) then
            return true
        end
    end
    return false
end

-- Rank chains are known through the highest learned rank, so a low rank ID alone never decides.
local function learnedRankIndex(read, chain)
    local best
    for i = 1, #chain do
        if read.playerSpell(chain[i]) then
            best = i
        end
    end
    return best
end
Ev.LearnedRankIndex = learnedRankIndex

function Ev.IsLearned(read, data)
    if data.tracking then
        return knownAny(read, data.tracking)
    end
    if data.learn then
        return knownAny(read, data.learn)
    end
    -- consumables and camp benefits are not spells the player learns
    if data.exact or data.free or data.kind == "weapon" then
        return true
    end
    local ranks = data.ranks
    if ranks then
        for c = 1, #ranks do
            if learnedRankIndex(read, ranks[c]) then
                return true
            end
        end
    end
    return false
end

-- The spell a click would cast for an aura entry: the highest learned rank of the chain that is up, else of the first learned
-- chain; nil when none is learned.
local function castSpell(read, data, chainIndex)
    local ranks = data.ranks
    if not ranks then
        return nil
    end
    if chainIndex and ranks[chainIndex] then
        local best = learnedRankIndex(read, ranks[chainIndex])
        if best then
            return ranks[chainIndex][best]
        end
    end
    for c = 1, #ranks do
        local best = learnedRankIndex(read, ranks[c])
        if best then
            return ranks[c][best]
        end
    end
    return nil
end

-- Title and icon -------------------------------------------------------------------------------------------------------------

local function firstSpell(data)
    if data.ranks and data.ranks[1] then
        return data.ranks[1][1]
    end
    if data.tracking then
        return data.tracking[1]
    end
    if data.learn then
        return data.learn[1]
    end
end
Ev.FirstSpell = firstSpell

function Ev.Title(read, rec)
    local data = rec.data
    if data.de then
        return ns.L(data.de, data.en or data.de)
    end
    local spell = firstSpell(data)
    return (spell and read.spellName(spell)) or rec.key
end

function Ev.Icon(read, rec)
    local data = rec.data
    local icons = ns.BuffData and ns.BuffData.icons or {}
    local spell = firstSpell(data)
    if data.kind == "weapon" and not spell then
        return icons.weapon
    end
    return (spell and read.spellIcon(spell)) or icons.tracking
end

-- Used once ---------------------------------------------------------------------------------------------------------------------

-- A consumable that is up switches its entry on for this character; of the flasks (`one`) only the one used last is asked for.
-- Returns true when `used` changed.
function Ev.LearnUsed(ctx, cat, used)
    if not ctx.scanned then
        return false
    end
    local changed = false
    for i = 1, #cat do
        local rec = cat[i]
        local data = rec.data
        if rec.section == "consumables" and data.kind ~= "weapon" and findAura(ctx, data) then
            if data.one then
                for j = 1, #cat do
                    local other = cat[j]
                    if other ~= rec and other.section == "consumables" and other.data.one == data.one and used[other.key] then
                        used[other.key] = nil
                        changed = true
                    end
                end
            end
            if not used[rec.key] then
                used[rec.key] = true
                changed = true
            end
        end
    end
    return changed
end

-- Evaluation -----------------------------------------------------------------------------------------------------------------------

local function noteWake(ctx, at)
    if not ctx.nextWake or at < ctx.nextWake then
        ctx.nextWake = at
    end
end

-- Another entry of a kind that allows only one at a time (flasks) is up.
local function otherActive(ctx, cat, rec)
    local one = rec.data.one
    for i = 1, #cat do
        local other = cat[i]
        if other ~= rec and other.section == "consumables" and other.data.one == one and findAura(ctx, other.data) then
            return true
        end
    end
    return false
end

local function take(ctx)
    local n = ctx.n + 1
    ctx.n = n
    local item = ctx.items[n]
    if not item then
        item = {}
        ctx.items[n] = item
    end
    item.state, item.expires, item.window, item.charges, item.count, item.nextSpell, item.cast = nil, nil, nil, nil, nil, nil, nil
    return item
end

local function evaluateAura(ctx, cat, rec, now)
    local data = rec.data
    local read = ctx.read
    local row, chainIndex, rank = findAura(ctx, data)
    if not row then
        if data.one and otherActive(ctx, cat, rec) then
            return nil
        end
        local item = take(ctx)
        item.state, item.cast = "missing", castSpell(read, data)
        return item
    end
    local left = row.expires > 0 and row.expires - now or nil
    if data.charges and row.stacks > 0 and row.stacks <= CHARGE_WARN then
        local item = take(ctx)
        item.state, item.charges, item.cast = "expiring", row.stacks, castSpell(read, data, chainIndex)
        return item
    end
    if left then
        local warn = Ev.WarnSeconds(row.duration, RM.Warn(rec.key))
        if left <= warn then
            local item = take(ctx)
            item.state, item.expires, item.window = "expiring", row.expires, warn
            item.cast = castSpell(read, data, chainIndex)
            return item
        end
        noteWake(ctx, row.expires - warn)
    end
    if chainIndex and rank then
        local chain = data.ranks[chainIndex]
        local learned = learnedRankIndex(read, chain)
        if learned and learned > rank then
            local item = take(ctx)
            item.state, item.nextSpell, item.cast = "rank", chain[learned], chain[learned]
            return item
        end
    end
    return nil
end

local function evaluateWeapon(ctx, rec, now)
    local data = rec.data
    local read = ctx.read
    local has, left = read.weapon(data.slot)
    if has == nil then
        return nil
    end
    ctx.pollWeapons = true
    -- a poison entry asks for any poison, and only while a usable one is in the bags
    if data.learn and data.learn[1] == POISONS and not read.carriesPoison() then
        return nil
    end
    if not has then
        local item = take(ctx)
        item.state = "missing"
        return item
    end
    local warn = RM.Warn(rec.key) or WEAPON_WARN
    left = tonumber(left) or 0
    if left <= warn then
        local item = take(ctx)
        item.state, item.expires, item.window = "expiring", now + left, warn
        return item
    end
    noteWake(ctx, now + left - warn)
    return nil
end

local function evaluateTracking(ctx, data)
    local active = ctx.active
    for i = 1, #data.tracking do
        if active[data.tracking[i]] then
            return nil
        end
    end
    -- the spell to cast and to show: the first of the list the player knows (herbs or minerals)
    local read, cast = ctx.read, data.tracking[1]
    for i = 1, #data.tracking do
        if read.known(data.tracking[i]) then
            cast = data.tracking[i]
            break
        end
    end
    local item = take(ctx)
    item.state, item.cast = "missing", cast
    return item
end

-- One pass: ctx.items[1..ctx.n] are what to show (fields key, rec, bar, state, expires, window, charges, count, nextSpell,
-- cast). `cfg` is modules.reminders, `used` the per-character set, `ignored` the session set of the right click. Returns n.
function Ev.Run(ctx, cat, cfg, used, ignored)
    local read = ctx.read
    ctx.n, ctx.pollWeapons, ctx.nextWake, ctx.locked = 0, false, nil, false
    if read.suppressed(cfg) then
        return 0
    end
    local now = read.now()
    local active = ctx.active
    wipe(active)
    local trackingKnown = read.tracking(active)
    local hands = ctx.hands
    hands.main, hands.off = nil, nil
    -- in combat or while the client keeps them secret the auras say nothing: no aura reminder (the last known state would
    -- miss every buff cast or lost since). Weapons and tracking stay.
    ctx.locked = read.aurasLocked() or not ctx.scanned
    local groupOn = RM.CountsGroup(cfg)
    for i = 1, #cat do
        local rec = cat[i]
        local data = rec.data
        if not (ignored and ignored[rec.key]) and RM.IsOn(rec, used) and Ev.IsLearned(read, data) then
            local item
            if data.kind == "weapon" then
                -- one icon per hand: the poison or imbue of the class comes before the stone
                if not hands[data.slot] then
                    item = evaluateWeapon(ctx, rec, now)
                    if item then
                        hands[data.slot] = true
                    end
                end
            elseif data.kind == "tracking" then
                if trackingKnown then
                    item = evaluateTracking(ctx, data)
                end
            elseif not ctx.locked then
                item = evaluateAura(ctx, cat, rec, now)
            end
            local count = not ctx.locked and data.group and groupOn and ctx.groupCounts[rec.key] or 0
            if not item and count > 0 then
                item = take(ctx)
                item.state, item.cast = "group", castSpell(read, data)
            end
            if item then
                item.key, item.rec, item.bar = rec.key, rec, RM.BarOf(rec)
                if count > 0 then
                    item.count = count
                end
            end
        end
    end
    return ctx.n
end

-- Group ------------------------------------------------------------------------------------------------------------------------

-- How many group members near the player lack the buff of `rec`; nil when the auras cannot be read. Unchecked range counts as
-- reachable (UnitInRange answers "was checked" second).
function Ev.CountMissing(ctx, rec)
    local read = ctx.read
    if read.aurasLocked() then
        return nil
    end
    local data = rec.data
    local names = ctx.names
    local nn = 0
    if data.ranks then
        for c = 1, #data.ranks do
            local name = read.spellName(data.ranks[c][1])
            if name then
                nn = nn + 1
                names[nn] = name
            end
        end
    end
    if data.also then
        for i = 1, #data.also do
            local name = read.spellName(data.also[i])
            if name then
                nn = nn + 1
                names[nn] = name
            end
        end
    end
    for i = nn + 1, #names do
        names[i] = nil
    end
    local units = ctx.units
    local count = read.groupUnits(units)
    local missing = 0
    for i = 1, count do
        local unit = units[i]
        if read.reachable(unit) then
            local has = read.unitHas(unit, data, names)
            if has == nil then
                return nil
            end
            if not has then
                missing = missing + 1
            end
        end
    end
    return missing
end

-- Counts every group entry that is on and learned. Nothing in combat or without the setting.
function Ev.RefreshGroup(ctx, cat, cfg, used)
    local counts = ctx.groupCounts
    wipe(counts)
    local read = ctx.read
    if not RM.CountsGroup(cfg) or read.fighting() then
        return
    end
    for i = 1, #cat do
        local rec = cat[i]
        if rec.data.group and RM.IsOn(rec, used) and Ev.IsLearned(read, rec.data) then
            counts[rec.key] = Ev.CountMissing(ctx, rec)
        end
    end
end

-- Does any entry on this bar set need the group (the module listens to the group's auras only then).
function Ev.WantsGroup(cat, cfg, used)
    if not RM.CountsGroup(cfg) then
        return false
    end
    for i = 1, #cat do
        local rec = cat[i]
        if rec.data.group and RM.IsOn(rec, used) then
            return true
        end
    end
    return false
end

-- Does any entry need the weapons (stones, oils, poisons, imbues): only then are the weapon events and the poll of use.
function Ev.WantsWeapons(cat, used)
    for i = 1, #cat do
        local rec = cat[i]
        if rec.data.kind == "weapon" and RM.IsOn(rec, used) then
            return true
        end
    end
    return false
end

-- Any entry on at all (without one the module does no work).
function Ev.AnyOn(cat, used)
    for i = 1, #cat do
        if RM.IsOn(cat[i], used) then
            return true
        end
    end
    return false
end

-- The client ---------------------------------------------------------------------------------------------------------------------
-- The reader of the real client. Every call is protected; an unreadable answer means "unknown", never "missing".

local Client = {}
Ev.Client = Client

-- pcall that gives back the first two results, nil for an error or a secret value.
local function ask(fn, ...)
    if type(fn) ~= "function" then
        return nil
    end
    local ok, a, b = pcall(fn, ...)
    if not ok or secret(a) or secret(b) then
        return nil
    end
    return a, b
end
Client.ask = ask

local function plainTrue(fn, ...)
    local v = ask(fn, ...)
    return v == true
end

function Client.now()
    return tonumber((ask(GetTime))) or 0
end

function Client.fighting()
    return C.fighting() or C.inCombat()
end

function Client.aurasSecret()
    local api = _G.C_Secrets
    return type(api) == "table" and plainTrue(api.ShouldAurasBeSecret)
end

function Client.aurasLocked()
    return Client.fighting() or Client.aurasSecret()
end

function Client.spellName(spell)
    local api = _G.C_Spell
    local name = type(api) == "table" and ask(api.GetSpellName, spell) or nil
    if type(name) == "string" and name ~= "" then
        return name
    end
    return nil
end

function Client.spellIcon(spell)
    local api = _G.C_Spell
    return type(api) == "table" and ask(api.GetSpellTexture, spell) or nil
end

function Client.playerSpell(spell)
    return plainTrue(_G.IsPlayerSpell, spell)
end

-- A spell counts as known by rank-independent name too, so rank 1 IDs still match a higher learned rank.
function Client.known(spell)
    if plainTrue(_G.IsPlayerSpell, spell) then
        return true
    end
    if plainTrue(_G.IsSpellKnown, spell) or plainTrue(_G.IsSpellKnown, spell, true) then
        return true
    end
    local name = Client.spellName(spell)
    local api = _G.C_Spell
    if not name or type(api) ~= "table" then
        return false
    end
    return ask(api.GetSpellInfo, name) ~= nil
end

local function field(record, key)
    return record[key]
end

local function readAura(aura)
    return aura.spellId, aura.name, aura.expirationTime, aura.duration, aura.applications
end

-- The player's buffs; false when any value is secret or a call fails.
function Client.scan(ctx)
    local api = _G.C_UnitAuras
    if type(api) ~= "table" then
        return false
    end
    if type(api.GetUnitAuras) == "function" then
        local ok, list = pcall(api.GetUnitAuras, "player", "HELPFUL")
        if not ok or secret(list) or type(list) ~= "table" then
            return false
        end
        for i = 1, #list do
            local aura = list[i]
            if secret(aura) or type(aura) ~= "table" then
                return false
            end
            local read, spell, name, expires, duration, stacks = pcall(readAura, aura)
            if not read or secret(spell) or secret(name) or secret(expires) or secret(duration) or secret(stacks) then
                return false
            end
            Ev.AddAura(ctx, spell, name, expires, duration, stacks)
        end
        return true
    end
    if type(api.GetBuffDataByIndex) == "function" then
        for index = 1, MAX_AURAS do
            local ok, aura = pcall(api.GetBuffDataByIndex, "player", index, "HELPFUL")
            if not ok or secret(aura) then
                return false
            end
            if not aura then
                break
            end
            local read, spell, name, expires, duration, stacks = pcall(readAura, aura)
            if not read or secret(spell) or secret(name) or secret(expires) or secret(duration) or secret(stacks) then
                return false
            end
            Ev.AddAura(ctx, spell, name, expires, duration, stacks)
        end
        return true
    end
    return false
end

-- Temporary enchant of an inventory slot: has it, seconds left. nil means unknown, not missing.
local function readEnchant(info)
    return info.remainingTimeMs
end

local function longestEnchant(list)
    local permanent = _G.Enum and _G.Enum.ItemEnchantType and _G.Enum.ItemEnchantType.Permanent or 1
    local has, left = false, 0
    local single = list.hasEnchant ~= nil
    local n = single and 1 or #list
    for i = 1, n do
        local entry = single and list or list[i]
        if secret(entry) or type(entry) ~= "table" or secret(entry.hasEnchant) or secret(entry.enchantType) then
            return nil
        end
        if entry.hasEnchant and entry.enchantType ~= permanent then
            -- an unreadable time still means "there is one": it must not count as expiring
            local ms = (not secret(entry.timeLeft)) and tonumber(entry.timeLeft) or math.huge
            local s = ms / 1000
            has = true
            if s > left then
                left = s
            end
        end
    end
    return has, left
end

local function enchantOf(slot)
    local paper = _G.C_PaperDollInfo
    if type(paper) == "table" and type(paper.GetTemporaryEnchantmentInfo) == "function" then
        local ok, info = pcall(paper.GetTemporaryEnchantmentInfo, slot)
        if not ok or secret(info) then
            return nil
        end
        if not info then
            return false, 0
        end
        local read, ms = pcall(readEnchant, info)
        if not read or secret(ms) then
            return nil
        end
        return true, (tonumber(ms) or 0) / 1000
    end
    local items = _G.C_Item
    if type(items) == "table" and type(items.GetWeaponEnchantInfo) == "function" then
        local ok, list = pcall(items.GetWeaponEnchantInfo, slot == 17 and 1 or 0) -- Enum.WeaponSlot: main hand 0, off hand 1
        if not ok or secret(list) or type(list) ~= "table" then
            return nil
        end
        local read, has, left = pcall(longestEnchant, list)
        if not read then
            return nil
        end
        return has, left
    end
    if type(_G.GetWeaponEnchantInfo) ~= "function" then
        return nil
    end
    local ok, main, mainLeft, _, _, off, offLeft = pcall(_G.GetWeaponEnchantInfo)
    if not ok or main == nil or secret(main) or secret(off) or secret(mainLeft) or secret(offLeft) then
        return nil
    end
    if slot == 16 then
        return main == true, main == true and (tonumber(mainLeft) or 0) / 1000 or 0
    end
    return off == true, off == true and (tonumber(offLeft) or 0) / 1000 or 0
end
Client.enchant = enchantOf

local WEAPON_CLASS, FISHING_POLE = 2, 20

-- has, seconds left of a weapon hand ("main", "off"); nil when the hand holds nothing to put an enchant on or the answer is
-- unreadable. A fishing pole is nothing to poison or oil; enchants only exist on a real off-hand weapon, not a shield or book.
function Client.weapon(slot)
    if slot == "main" then
        local item = ask(_G.GetInventoryItemID, "player", 16)
        if not item then
            return nil
        end
        local items = _G.C_Item
        if type(items) == "table" and type(items.GetItemInfoInstant) == "function" then
            local ok, _, _, _, _, _, class, subclass = pcall(items.GetItemInfoInstant, item)
            if ok and not secret(class) and not secret(subclass) and class == WEAPON_CLASS and subclass == FISHING_POLE then
                return nil
            end
        end
        return enchantOf(16)
    end
    local paper = _G.C_PaperDollInfo
    if type(paper) ~= "table" or not plainTrue(paper.OffhandHasWeapon) then
        return nil
    end
    return enchantOf(17)
end

-- Fills `active` with the active tracking spells; false when the client lists no tracking at all.
function Client.tracking(active)
    local api = _G.C_Minimap
    if type(api) ~= "table" then
        return false
    end
    local count = tonumber((ask(api.GetNumTrackingTypes))) or 0
    for index = 1, count do
        local info = ask(api.GetTrackingInfo, index)
        if type(info) == "table" and not secret(info.active) and not secret(info.spellID) and info.active and info.spellID then
            active[info.spellID] = true
        end
    end
    return count > 0
end

-- Any usable poison in the bags (the item list is shared data, ns.BuffData.poisonItems).
function Client.carriesPoison()
    local list = ns.BuffData and ns.BuffData.poisonItems
    if type(list) ~= "table" then
        return true
    end
    local api = _G.C_Item
    if type(api) ~= "table" then
        return false
    end
    for i = 1, #list do
        local item = list[i]
        local count = tonumber((ask(api.GetItemCount, item))) or 0
        if count > 0 and plainTrue(api.IsUsableItem, item) then
            return true
        end
    end
    return false
end

-- Dead, on a flight path or in a vehicle there is nothing to do about a missing buff; mounted and rested by the settings.
function Client.suppressed(cfg)
    if plainTrue(_G.UnitIsDeadOrGhost, "player") then
        return true
    end
    if plainTrue(_G.UnitOnTaxi, "player") or plainTrue(_G.UnitInVehicle, "player") then
        return true
    end
    if cfg.mounted ~= true and plainTrue(_G.IsMounted) then
        return true
    end
    if cfg.resting ~= true and plainTrue(_G.IsResting) then
        return true
    end
    return false
end

-- The group units into `out`; returns their number.
function Client.groupUnits(out)
    local n = 0
    if plainTrue(_G.IsInRaid) then
        local members = tonumber((ask(_G.GetNumGroupMembers))) or 0
        for i = 1, members do
            n = n + 1
            out[n] = RM.RAID_UNITS[i]
        end
    elseif plainTrue(_G.IsInGroup) then
        for i = 1, 4 do
            local unit = RM.PARTY_UNITS[i]
            if plainTrue(_G.UnitExists, unit) then
                n = n + 1
                out[n] = unit
            end
        end
    end
    for i = n + 1, #out do
        out[i] = nil
    end
    return n
end

RM.PARTY_UNITS, RM.RAID_UNITS = {}, {}
for i = 1, 4 do
    RM.PARTY_UNITS[i] = "party" .. i
end
for i = 1, 40 do
    RM.RAID_UNITS[i] = "raid" .. i
end

-- Connected, alive and, when the client checked the range, in range (the raid list includes the player, as in Utility).
function Client.reachable(unit)
    if not plainTrue(_G.UnitIsConnected, unit) or plainTrue(_G.UnitIsDeadOrGhost, unit) then
        return false
    end
    local inRange, checked = ask(_G.UnitInRange, unit)
    if checked == true and inRange ~= true then
        return false
    end
    return true
end

local function anyRank(data, id)
    local ranks = data.ranks
    if ranks then
        for c = 1, #ranks do
            local chain = ranks[c]
            for r = 1, #chain do
                if chain[r] == id then
                    return true
                end
            end
        end
    end
    local also = data.also
    if also then
        for i = 1, #also do
            if also[i] == id then
                return true
            end
        end
    end
    return false
end

-- Does the unit carry the buff (any rank, the group version, or an aura of one of `names`); nil when it cannot be read.
function Client.unitHas(unit, data, names)
    local api = _G.C_UnitAuras
    if type(api) ~= "table" or type(api.GetUnitAuras) ~= "function" then
        return nil
    end
    local ok, list = pcall(api.GetUnitAuras, unit, "HELPFUL")
    if not ok or secret(list) or type(list) ~= "table" then
        return nil
    end
    for i = 1, #list do
        local aura = list[i]
        if secret(aura) or type(aura) ~= "table" then
            return nil
        end
        local got, id = pcall(field, aura, "spellId")
        local gotName, name = pcall(field, aura, "name")
        if not got or not gotName or secret(id) or secret(name) then
            return nil
        end
        if id and anyRank(data, id) then
            return true
        end
        if name then
            for j = 1, #names do
                if names[j] == name then
                    return true
                end
            end
        end
    end
    return false
end
