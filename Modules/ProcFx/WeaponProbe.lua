local ADDON, ns = ...

-- Probe for weapon effects with instant damage (on-hit procs of a weapon): can the effect spell ID be read from
-- UNIT_SPELLCAST_SUCCEEDED("player") and SPELL_UPDATE_COOLDOWN, does C_Item.GetItemSpell give it for the worn weapon, and how
-- far are those events from the swing event and from the next own spell damage line. It only measures: the card detection is
-- not touched. /zui procfx wproc on|off|clear, /zui procfx wproc shows the result. The data stays in
-- ZenialUIDB.probe.weaponProc (numbers and booleans only, at most MAX_EVENTS events), switched on for one session.
local PF = ns.ProcFx or {}
ns.ProcFx = PF
PF.commands = PF.commands or {}

local C, E, L = ns.C, ns.E, ns.L
local type, pcall, pairs, ipairs, tonumber = type, pcall, pairs, ipairs, tonumber

local OWNER = "procfxWeaponProbe"
local MAX_EVENTS, LINE_WINDOW = 40, 0.6
local SLOTS = { 16, 17 }
local EVENTS = { "SPELL_UPDATE_COOLDOWN", "PLAYER_SWING", "COMBAT_LOG_MESSAGE", "PLAYER_EQUIPMENT_CHANGED" }
local UNIT_EVENTS = { "UNIT_SPELLCAST_SUCCEEDED" }

local WP = { on = false }
PF.WeaponProbe = WP

local pairsSet -- item -> effect spell, spell -> true (from the generated data), built once
local function data()
    if pairsSet then return pairsSet end
    pairsSet = { item = {}, spell = {} }
    local source = PF.WeaponProcData
    if type(source) == "table" and type(source.pairs) == "string" then
        for item, spell in source.pairs:gmatch("(%d+):(%d+)") do
            item, spell = tonumber(item), tonumber(spell)
            pairsSet.item[item], pairsSet.spell[spell] = spell, true
        end
    end
    return pairsSet
end
WP.Data = data

local function now()
    local ok, t = pcall(_G.GetTime)
    t = ok and C.plain(t) or nil
    if type(t) == "number" and t == t then return t end
end

local function store()
    local db = _G.ZenialUIDB
    if type(db) ~= "table" then return nil end
    if type(db.probe) ~= "table" then db.probe = {} end
    local p = db.probe.weaponProc
    if type(p) ~= "table" then
        p = { v = 1, events = {}, weapons = {}, counts = {} }
        db.probe.weaponProc = p
    end
    p.events, p.weapons, p.counts = p.events or {}, p.weapons or {}, p.counts or {}
    return p
end

local function count(p, key)
    p.counts[key] = (p.counts[key] or 0) + 1
end

-- The worn weapons: item ID, the effect spell of the generated data and what C_Item.GetItemSpell tells.
local function readWeapons(p)
    p.weapons = {}
    local list = data()
    for _, slot in ipairs(SLOTS) do
        local okId, id = pcall(_G.GetInventoryItemID, "player", slot)
        id = okId and C.plain(id) or nil
        if type(id) == "number" then
            local entry = { item = id, data = list.item[id] or false, known = list.item[id] ~= nil }
            local items = _G.C_Item
            if type(items) == "table" and type(items.GetItemSpell) == "function" then
                local ok, _, spellID = pcall(items.GetItemSpell, id)
                spellID = ok and C.plain(spellID) or nil
                entry.itemSpell = type(spellID) == "number" and spellID or false
                entry.readable = type(spellID) == "number"
            end
            p.weapons[tostring(slot)] = entry
        end
    end
end

local last = { swing = nil, event = nil }

local function push(p, record)
    local list = p.events
    list[#list + 1] = record
    while #list > MAX_EVENTS do table.remove(list, 1) end
    last.event = record
end

-- A spell event: counted by readability; only a readable effect ID of a listed weapon (or of the worn one) is kept.
local function spellEvent(kind, spellID)
    local p = store()
    if not p then return end
    local t = now()
    if not t then return end
    spellID = C.plain(spellID)
    if type(spellID) ~= "number" then
        count(p, kind .. "Unreadable")
        return
    end
    count(p, kind .. "Readable")
    local listed = data().spell[spellID] == true
    if not listed then
        for _, entry in pairs(p.weapons) do
            if entry.itemSpell == spellID then listed = true end
        end
    end
    if not listed then return end
    push(p, { kind = kind, spell = spellID, t = math.floor(t * 1000 + 0.5) / 1000,
        swingDt = last.swing and math.floor((t - last.swing) * 1000 + 0.5) / 1000 or nil })
end

local handlers = {}
handlers.SPELL_UPDATE_COOLDOWN = function(_, spellID) spellEvent("cooldown", spellID) end
handlers.PLAYER_SWING = function() last.swing = now() end
handlers.PLAYER_EQUIPMENT_CHANGED = function()
    local p = store()
    if p then readWeapons(p) end
end
handlers.COMBAT_LOG_MESSAGE = function(_, _, r, g, b, order)
    local record = last.event
    if not record or record.lineDt then return end
    local LC = PF.LogColors
    if not (LC and LC.Classify) then return end
    local kind = LC.Classify(r, g, b, order)
    local t = now()
    if kind == "SPELL_DAMAGE" and t then
        local dt = t - record.t
        if dt >= 0 and dt <= LINE_WINDOW then record.lineDt = math.floor(dt * 1000 + 0.5) / 1000 end
    end
end
local unitFrame
local function unitHandler(_, event, unit, _, spellID)
    if event == "UNIT_SPELLCAST_SUCCEEDED" and C.plain(unit) == "player" then spellEvent("succeeded", spellID) end
end

local function start()
    if C.inCombat() then
        ns.Print(L("Die Sonde lässt sich nur außerhalb des Kampfes einschalten.", "The probe can only be switched on out of combat."))
        return
    end
    local p = store()
    if not p then return end
    if WP.on then
        ns.Print(L("Die Waffen-Sonde läuft schon.", "The weapon probe is already running."))
        return
    end
    local source = PF.WeaponProcData
    p.dataBuild = type(source) == "table" and source.build or nil
    readWeapons(p)
    for _, event in ipairs(EVENTS) do E.On(event, handlers[event], OWNER) end
    unitFrame = unitFrame or _G.CreateFrame("Frame")
    E.UnitEvents(unitFrame, OWNER, "player", UNIT_EVENTS, unitHandler)
    WP.on = true
    ns.Print(L("Waffen-Sonde an. /zui procfx wproc zeigt das Ergebnis.", "Weapon probe on. /zui procfx wproc shows the result."))
end

local function stop()
    if not WP.on then return end
    if C.inCombat() then
        ns.Print(L("Die Sonde lässt sich nur außerhalb des Kampfes ausschalten.", "The probe can only be switched off out of combat."))
        return
    end
    for _, event in ipairs(EVENTS) do E.Off(event, handlers[event]) end
    if unitFrame then E.ReleaseUnitFrame(unitFrame) end
    WP.on = false
    ns.Print(L("Waffen-Sonde aus.", "Weapon probe off."))
end

local function show()
    local p = store()
    if not p then return end
    local c = p.counts
    ns.Print(("Sonde %s: succeeded les/unles %d/%d, cooldown les/unles %d/%d, Ereignisse %d"):format(WP.on and "an" or "aus",
        c.succeededReadable or 0, c.succeededUnreadable or 0, c.cooldownReadable or 0, c.cooldownUnreadable or 0, #p.events))
    for slot, entry in pairs(p.weapons) do
        ns.Print(("Slot %s: Item %s, Daten %s, GetItemSpell %s"):format(slot, tostring(entry.item), tostring(entry.data),
            tostring(entry.itemSpell)))
    end
    for _, record in ipairs(p.events) do
        ns.Print(("%.2f %s %s Schlag %s Zeile %s"):format(record.t, record.kind, record.spell, tostring(record.swingDt), tostring(record.lineDt)))
    end
end

PF.commands.wproc = function(arg)
    if arg == "on" then
        start()
    elseif arg == "off" then
        stop()
    elseif arg == "clear" then
        local p = store()
        if p then p.events, p.counts = {}, {} end
        last.event = nil
        ns.Print(L("Sonden-Daten geleert.", "Probe data cleared."))
    else
        show()
    end
end
