local ADDON, ns = ...

-- Diagnostics of the weapon and totem cards: the last cards (note, line count, expected count, anchor swing/strike, late,
-- merged) and the last rejected cooldown events, kept in ZenialUIDB.global.procfxCards for the developer to read from disk.
-- Numbers and short notes only, no game text. /zui procfx cards prints them, /zui procfx cards clear empties them.
local PF = ns.ProcFx or {}
ns.ProcFx = PF
PF.Cards = PF.Cards or {}
PF.commands = PF.commands or {}

local Diag = {}
PF.Cards.Diag = Diag

local L = ns.L
local type, ipairs, tostring = type, ipairs, tostring
local MAX = 20
Diag.MAX = MAX

local function push(list, record)
    list[#list + 1] = record
    while #list > MAX do table.remove(list, 1) end
end
Diag.Push = push

-- Keeps only numbers, booleans and short strings of a record.
local function clean(record)
    local out = {}
    for key, value in pairs(record) do
        local kind = type(value)
        if kind == "number" then
            out[key] = math.floor(value * 1000 + 0.5) / 1000
        elseif kind == "boolean" then
            out[key] = value
        elseif kind == "string" then
            out[key] = string.sub(value, 1, 24)
        end
    end
    return out
end
Diag.Clean = clean

-- The saved tables {cards, rejects}, created or repaired when missing.
function Diag.Store(create)
    local db = _G.ZenialUIDB
    if type(db) ~= "table" then return nil end
    if type(db.global) ~= "table" then
        if not create then return nil end
        db.global = {}
    end
    local saved = db.global.procfxCards
    if type(saved) ~= "table" then
        if not create then return nil end
        saved = {}
        db.global.procfxCards = saved
    end
    for _, key in ipairs({ "cards", "rejects" }) do
        if type(saved[key]) ~= "table" then
            if not create then return saved end
            saved[key] = {}
        end
        while #saved[key] > MAX do table.remove(saved[key], 1) end
    end
    return saved
end

-- The detector's record of one kind ("cards" or "rejects") goes to the saved variables.
function Diag.Record(kind, record)
    if kind ~= "cards" and kind ~= "rejects" then return end
    local saved = Diag.Store(true)
    if saved then push(saved[kind], clean(record)) end
end

local function lineOf(kind, record)
    if kind == "rejects" then
        return ("%.2f %s %s"):format(record.t or 0, tostring(record.family), tostring(record.reason))
    end
    return ("%.2f %s %s Zeilen %s/%s %s%s%s%s"):format(record.t or 0, tostring(record.family), tostring(record.note),
        tostring(record.lines), tostring(record.want or "-"), tostring(record.anchor),
        record.late and " spät" or "", record.merged and " zusammen" or "", record.ambiguous and " mehrdeutig" or "")
end
Diag.Line = lineOf

PF.commands.cards = function(arg)
    if arg == "clear" then
        local saved = Diag.Store(false)
        if saved then saved.cards, saved.rejects = {}, {} end
        local ev = PF.Cards.Events
        local shared = ev and ev.Shared and ev.Shared()
        if shared and shared.detector then
            local rings = shared.detector:Diagnostics()
            rings.cards, rings.rejects = {}, {}
        end
        ns.Print(L("Karten-Diagnose geleert.", "Card diagnostics cleared."))
        return
    end
    local saved = Diag.Store(false)
    local cards, rejects = saved and saved.cards or {}, saved and saved.rejects or {}
    if #cards == 0 and #rejects == 0 then
        ns.Print(L("Noch keine Einträge.", "No entries yet."))
        return
    end
    ns.Print(L("Karten (Zeit, Familie, Notiz, Zeilen/erwartet, Anker):", "Cards (time, family, note, lines/expected, anchor):"))
    for _, record in ipairs(cards) do ns.Print(lineOf("cards", record)) end
    if #rejects > 0 then
        ns.Print(L("Abgelehnte Ereignisse:", "Rejected events:"))
        for _, record in ipairs(rejects) do ns.Print(lineOf("rejects", record)) end
    end
end
