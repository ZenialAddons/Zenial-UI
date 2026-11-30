local ADDON, ns = ...

-- Radial menu entries (Modules/Radial/Store.lua) -> secure action attributes, display info, cursor capture and the picker lists.
-- Everything works through IDs (macros through the player's own macro name); client values are only ever used unprotected.
-- Attributes(entry) -> type, key1, value1, key2, value2 (nil when the entry cannot be triggered).
local C, L = ns.C, ns.L

local type, tostring, ipairs = type, tostring, ipairs
local pcall, floor = pcall, math.floor

local RA = {}
ns.RadialActions = RA

local MARKER_TEXTURE = "Interface\\TargetingFrame\\UI-RaidTargetingIcons"
local MARKER_COLUMNS, MARKER_ROWS = 4, 4
-- World marker id of the raid target index 1 .. 8; copy of WORLD in GroupFrames/LeaderTools.lua (that file loads after this one).
local WORLD = { 5, 6, 3, 2, 7, 1, 4, 8 }
local CLEAR_ICON = "Interface\\Icons\\INV_Misc_QuestionMark"

local function plain(v)
    return C.plain(v)
end

local function isString(v)
    return type(v) == "string" and v ~= ""
end

-- Client lookups -------------------------------------------------------------------------------------------------------

local function spellName(id)
    if C_Spell and C_Spell.GetSpellName then
        local ok, name = pcall(C_Spell.GetSpellName, id)
        name = ok and plain(name) or nil
        if isString(name) then return name end
    end
    if GetSpellInfo then
        local ok, name = pcall(GetSpellInfo, id)
        name = ok and plain(name) or nil
        if isString(name) then return name end
    end
    return nil
end

local function spellIcon(id)
    if C_Spell and C_Spell.GetSpellTexture then
        local ok, tex = pcall(C_Spell.GetSpellTexture, id)
        if ok then return plain(tex) end
    end
    if GetSpellTexture then
        local ok, tex = pcall(GetSpellTexture, id)
        if ok then return plain(tex) end
    end
    return nil
end

local function spellKnown(id)
    local fn = (C_SpellBook and C_SpellBook.IsSpellKnown) or IsSpellKnown
    if not fn then return true end
    local ok, known = pcall(fn, id)
    if not ok then return true end
    known = plain(known)
    return known == nil or known == true
end

-- name, spellID, icon, isCollected (nil when the journal does not know the mount)
local function mountInfo(id)
    if not (C_MountJournal and C_MountJournal.GetMountInfoByID) then return nil end
    local ok, name, spell, icon, _, _, _, _, _, _, _, collected = pcall(C_MountJournal.GetMountInfoByID, id)
    if not ok then return nil end
    name, spell, icon = plain(name), plain(spell), plain(icon)
    if not isString(name) then return nil end
    return name, spell, icon, plain(collected) == true
end

local function itemCount(id)
    local fn = (C_Item and C_Item.GetItemCount) or GetItemCount
    if not fn then return 0 end
    local ok, n = pcall(fn, id)
    n = ok and plain(n) or nil
    return type(n) == "number" and n or 0
end

local function itemNameIcon(id)
    local name, icon
    if C_Item and C_Item.GetItemInfo then
        local ok, n, _, _, _, _, _, _, _, _, ic = pcall(C_Item.GetItemInfo, id)
        if ok then name, icon = plain(n), plain(ic) end
    end
    if not icon and C_Item and C_Item.GetItemInfoInstant then
        local ok, _, _, _, _, ic = pcall(C_Item.GetItemInfoInstant, id)
        if ok then icon = plain(ic) end
    end
    return isString(name) and name or nil, icon
end

local function macroIndex(name)
    if GetMacroIndexByName then
        local idx = plain(GetMacroIndexByName(name))
        if type(idx) == "number" and idx > 0 then return idx end
    end
    return nil
end

-- Marker textures: 4x4 grid, raid target n sits at index n (1..8), like in GroupFrames/LeaderTools.lua.
local function markerCoords(n)
    local i = n - 1
    local col, row = i % MARKER_COLUMNS, floor(i / MARKER_COLUMNS)
    return col / MARKER_COLUMNS, (col + 1) / MARKER_COLUMNS, row / MARKER_ROWS, (row + 1) / MARKER_ROWS
end

local function markerLabel(kind, n)
    if kind == "raidtarget" then
        if n == 0 then return L("Zielmarker entfernen", "Clear target markers") end
        return L("Zielmarker ", "Target marker ") .. n
    end
    if n == 0 then return L("Bodenmarker entfernen", "Clear ground markers") end
    return L("Bodenmarker ", "Ground marker ") .. n
end

-- Attributes -----------------------------------------------------------------------------------------------------------

function RA.Attributes(entry)
    if type(entry) ~= "table" then return nil end
    local kind = entry.kind
    if kind == "spell" then
        local name = spellName(entry.id)
        if name then return "spell", "spell", name end
    elseif kind == "item" then
        if type(entry.id) == "number" then return "item", "item", "item:" .. entry.id end
    elseif kind == "mount" then
        local name, spell, _, collected = mountInfo(entry.id)
        -- The mount's own spell is what gets cast; its name can differ from the journal name.
        if name and collected then return "spell", "spell", (type(spell) == "number" and spellName(spell)) or name end
    elseif kind == "macro" then
        if isString(entry.name) then return "macro", "macro", entry.name end
    elseif kind == "raidtarget" then
        local n = entry.marker
        if n == 0 then return "raidtarget", "action", "clear-all" end
        if type(n) == "number" and n >= 1 and n <= 8 then return "raidtarget", "marker", n end
    elseif kind == "worldmarker" then
        local n = entry.marker
        if n == 0 then return "macro", "macrotext", "/cwm all" end
        if type(n) == "number" and n >= 1 and n <= 8 then return "worldmarker", "marker", WORLD[n] end
    end
    return nil
end

-- Info -----------------------------------------------------------------------------------------------------------------

-- { icon, label, count|nil, usable, missing, coords = { l, r, t, b }|nil }
function RA.Info(entry)
    local info = { icon = nil, label = "", count = nil, usable = false, missing = true }
    if type(entry) ~= "table" then return info end
    local kind = entry.kind
    if kind == "spell" then
        local name = spellName(entry.id)
        info.label = name or ("#" .. tostring(entry.id))
        info.icon = spellIcon(entry.id)
        info.missing = name == nil or not spellKnown(entry.id)
        info.usable = not info.missing
    elseif kind == "item" then
        local name, icon = itemNameIcon(entry.id)
        info.label = name or ("#" .. tostring(entry.id))
        info.icon = icon
        info.count = itemCount(entry.id)
        info.missing = info.count == 0
        info.usable = not info.missing
    elseif kind == "mount" then
        local name, _, icon, collected = mountInfo(entry.id)
        info.label = name or ("#" .. tostring(entry.id))
        info.icon = icon
        info.missing = not (name and collected)
        info.usable = not info.missing
    elseif kind == "macro" then
        info.label = tostring(entry.name or "")
        local idx = isString(entry.name) and macroIndex(entry.name) or nil
        if idx and GetMacroInfo then
            local ok, _, icon = pcall(GetMacroInfo, idx)
            if ok then info.icon = plain(icon) end
        end
        info.missing = not idx
        info.usable = not info.missing
    elseif kind == "raidtarget" or kind == "worldmarker" then
        local n = entry.marker
        info.label = markerLabel(kind, n)
        info.missing, info.usable = false, true
        if type(n) == "number" and n >= 1 and n <= 8 then
            info.icon = MARKER_TEXTURE
            info.coords = { markerCoords(n) }
        else
            info.icon = CLEAR_ICON
        end
    end
    return info
end

-- Cursor ---------------------------------------------------------------------------------------------------------------

-- Returns an entry, or nil (plus "secret" when the client handed out protected values).
function RA.FromCursor()
    if not GetCursorInfo then return nil end
    local ok, cType, a, _, c = pcall(GetCursorInfo)
    if not ok or cType == nil then return nil end
    if C.secret(cType) then return nil, "secret" end
    local store = ns.RadialStore
    if cType == "spell" then
        -- The spell ID is the 4th return value (after the type); the 2nd one is a spellbook slot and never used.
        if C.secret(c) then return nil, "secret" end
        return type(c) == "number" and store.Clean({ kind = "spell", id = c }) or nil
    elseif cType == "item" or cType == "mount" then
        if C.secret(a) then return nil, "secret" end
        return type(a) == "number" and store.Clean({ kind = cType, id = a }) or nil
    elseif cType == "macro" then
        if C.secret(a) then return nil, "secret" end
        if type(a) ~= "number" or not GetMacroInfo then return nil end
        local okM, name = pcall(GetMacroInfo, a)
        if okM and C.secret(name) then return nil, "secret" end
        if okM and isString(name) then return store.Clean({ kind = "macro", name = name }) end
    end
    return nil
end

-- Picker lists ---------------------------------------------------------------------------------------------------------

local function addUnique(list, seen, key, entry)
    if key == nil or entry == nil or seen[key] then return end
    seen[key] = true
    list[#list + 1] = entry
end

-- Spellbook as { id, passive } rows, through the modern or the classic API.
local function spellbookRows()
    local rows = {}
    if C_SpellBook and C_SpellBook.GetNumSpellBookSkillLines and C_SpellBook.GetSpellBookSkillLineInfo
        and C_SpellBook.GetSpellBookItemInfo then
        local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player or 0
        for line = 1, C_SpellBook.GetNumSpellBookSkillLines() do
            local li = C_SpellBook.GetSpellBookSkillLineInfo(line)
            if li and li.numSpellBookItems then
                local first = li.itemIndexOffset or 0
                for slot = first + 1, first + li.numSpellBookItems do
                    local si = C_SpellBook.GetSpellBookItemInfo(slot, bank)
                    local id = si and plain(si.spellID)
                    if type(id) == "number" and not si.isOffSpec then
                        local passive = si.isPassive
                        if passive == nil and C_SpellBook.IsSpellBookItemPassive then
                            passive = C_SpellBook.IsSpellBookItemPassive(slot, bank)
                        end
                        rows[#rows + 1] = { id = id, passive = plain(passive) == true }
                    end
                end
            end
        end
    elseif GetNumSpellTabs and GetSpellTabInfo and GetSpellBookItemInfo then
        for tab = 1, GetNumSpellTabs() do
            local _, _, offset, count = GetSpellTabInfo(tab)
            for slot = (offset or 0) + 1, (offset or 0) + (count or 0) do
                local itemType, id = GetSpellBookItemInfo(slot, "spell")
                id = plain(id)
                if itemType == "SPELL" and type(id) == "number" then
                    local passive = IsPassiveSpell and plain(IsPassiveSpell(slot, "spell")) == true
                    rows[#rows + 1] = { id = id, passive = passive }
                end
            end
        end
    end
    return rows
end

local function bagItemIds()
    local ids = {}
    if not (C_Container and C_Container.GetContainerNumSlots and C_Container.GetContainerItemID) then return ids end
    for bag = 0, 4 do
        for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
            local id = plain(C_Container.GetContainerItemID(bag, slot))
            if type(id) == "number" then ids[#ids + 1] = id end
        end
    end
    return ids
end

local function groupSpells(book)
    local list, seen = {}, {}
    for _, row in ipairs(book) do
        if not row.passive then
            local name = spellName(row.id)
            addUnique(list, seen, name, name and { kind = "spell", id = row.id } or nil)
        end
    end
    return list
end

local function groupMounts(book)
    local list, seen = {}, {}
    local collected = false
    if C_MountJournal and C_MountJournal.GetMountIDs then
        local ok, ids = pcall(C_MountJournal.GetMountIDs)
        if ok and type(ids) == "table" then
            for _, id in ipairs(ids) do
                local name, _, _, have = mountInfo(id)
                if name and have then
                    collected = true
                    addUnique(list, seen, "m" .. id, { kind = "mount", id = id })
                end
            end
        end
    end
    if not collected then
        -- Without a collection: mount items in the bags (class 15, subclass 5).
        for _, id in ipairs(bagItemIds()) do
            if C_Item and C_Item.GetItemInfoInstant then
                local ok, _, _, _, _, _, classId, subId = pcall(C_Item.GetItemInfoInstant, id)
                if ok and classId == 15 and subId == 5 then
                    addUnique(list, seen, "i" .. id, { kind = "item", id = id })
                end
            end
        end
    end
    -- Mount spells in the spellbook, stored as spells.
    if C_MountJournal and C_MountJournal.GetMountFromSpell then
        for _, row in ipairs(book) do
            local ok, mountId = pcall(C_MountJournal.GetMountFromSpell, row.id)
            if ok and plain(mountId) and spellName(row.id) then
                addUnique(list, seen, "s" .. row.id, { kind = "spell", id = row.id })
            end
        end
    end
    return list
end

local function groupItems()
    local list, seen = {}, {}
    for _, id in ipairs(bagItemIds()) do
        if C_Item and C_Item.GetItemSpell then
            local ok, spell = pcall(C_Item.GetItemSpell, id)
            if ok and spell ~= nil then addUnique(list, seen, id, { kind = "item", id = id }) end
        end
    end
    return list
end

local function groupMacros()
    local list = {}
    if not (GetNumMacros and GetMacroInfo) then return list end
    local general, character = GetNumMacros()
    general, character = plain(general) or 0, plain(character) or 0
    local indexes = {}
    for i = 1, general do indexes[#indexes + 1] = i end
    for i = 1, character do indexes[#indexes + 1] = 120 + i end
    for _, idx in ipairs(indexes) do
        local ok, name = pcall(GetMacroInfo, idx)
        name = ok and plain(name) or nil
        if isString(name) then list[#list + 1] = { kind = "macro", name = name } end
    end
    return list
end

local function groupMarkers()
    local list = {}
    for n = 1, 8 do list[#list + 1] = { kind = "raidtarget", marker = n } end
    list[#list + 1] = { kind = "raidtarget", marker = 0 }
    for n = 1, 8 do list[#list + 1] = { kind = "worldmarker", marker = n } end
    list[#list + 1] = { kind = "worldmarker", marker = 0 }
    return list
end

function RA.Groups()
    local book = spellbookRows()
    return {
        { id = "spells", label = L("Zauber", "Spells"), entries = groupSpells(book) },
        { id = "mounts", label = L("Reittiere", "Mounts"), entries = groupMounts(book) },
        { id = "items", label = L("Gegenstände", "Items"), entries = groupItems() },
        { id = "macros", label = L("Makros", "Macros"), entries = groupMacros() },
        { id = "markers", label = L("Marker", "Markers"), entries = groupMarkers() },
    }
end
