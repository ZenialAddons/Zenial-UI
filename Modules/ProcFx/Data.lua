local ADDON, ns = ...

local C, DB, CD, L = ns.C, ns.DB, ns.CD, ns.L

local type, pcall, ipairs, pairs = type, pcall, ipairs, pairs

-- Storage and proc list of the proc effects. The list comes straight from the client's cooldown viewer (tracked boosts and
-- bars, known and visible), so it does not depend on the cooldown module running and it is there while the proc effects
-- module is off. It is read out of combat only; in combat the last result stands. Everything goes by spell ids.
local PF = ns.ProcFx or {}
ns.ProcFx = PF

local VIEWER_FALLBACK = { TrackedBuff = 2, TrackedBar = 3 }
local CATEGORIES = { "TrackedBuff", "TrackedBar" }

local cache = {}               -- the last list read
local maxStacks = {}           -- spell id -> maximum of stacks (above 1), or false: it does not stack

local function restricted()
    local A = ns.Auras
    if type(A) == "table" and type(A.Restricted) == "function" then
        local ok, value = pcall(A.Restricted)
        if ok then
            return value == true
        end
    end
    return C.inCombat()
end

local function plainId(v)
    v = C.plain(v)
    return type(v) == "number" and v > 0 and v == math.floor(v) and v or nil
end

local function categoryValue(name)
    local enum = Enum and Enum.CooldownViewerCategory
    local v = type(enum) == "table" and enum[name] or nil
    if type(v) == "number" then
        return v
    end
    return VIEWER_FALLBACK[name]
end

local function nameOf(id)
    local ok, name = pcall(C_Spell.GetSpellName, id)
    if ok and type(name) == "string" and not C.secret(name) and name ~= "" then
        return name
    end
    return string.format(L("Zauber %d", "Spell %d"), id)
end

local function iconOf(id)
    local ok, texture = pcall(C_Spell.GetSpellTexture, id)
    if ok and texture ~= nil and not C.secret(texture) then
        return texture
    end
    return CD and CD.UNKNOWN_ICON or 134400
end

-- The maximum of stacks of an aura (nil: it does not stack or it cannot be told yet). Spell data does not change, so a
-- plain answer is kept.
local function stacksOf(id)
    local known = maxStacks[id]
    if known ~= nil then
        return known or nil
    end
    local api = type(C_Spell) == "table" and C_Spell.GetSpellMaxCumulativeAuraApplications
    if type(api) ~= "function" then
        return nil
    end
    local ok, value = pcall(api, id)
    value = ok and C.plain(value) or nil
    if type(value) ~= "number" then
        return nil
    end
    maxStacks[id] = value > 1 and value or false
    return value > 1 and value or nil
end

-- A long lasting boost (seen by the cooldown module) is no proc. Without the cooldown module's data everything counts.
local function isLong(id)
    local watch = CD and CD.Watch
    if type(watch) == "table" and type(watch.TrackedKind) == "function" then
        local ok, kind = pcall(watch.TrackedKind, id)
        return ok and kind == "long"
    end
    return false
end

-- The order of the client's viewer (category, then position), never the names: the list must not depend on the game language.
local function byOrder(a, b)
    if a.order ~= b.order then
        return a.order < b.order
    end
    return a.id < b.id
end

local function read()
    local out, seen = {}, {}
    local viewer = C_CooldownViewer
    if type(viewer) ~= "table" or type(viewer.GetCooldownViewerCategorySet) ~= "function"
        or type(viewer.GetCooldownViewerCooldownInfo) ~= "function" then
        return nil
    end
    if type(viewer.IsCooldownViewerAvailable) == "function" then
        local ok, available = pcall(viewer.IsCooldownViewerAvailable)
        if not ok or available == false then
            return nil
        end
    end
    local order = 0
    for _, name in ipairs(CATEGORIES) do
        local okSet, list = pcall(viewer.GetCooldownViewerCategorySet, categoryValue(name), false)
        if okSet and type(list) == "table" then
            for i = 1, #list do
                local okInfo, info = pcall(viewer.GetCooldownViewerCooldownInfo, list[i])
                if okInfo and type(info) == "table" and info.isKnown == true and info.isInvisible ~= true then
                    local id = plainId(info.spellID) or plainId(info.overrideSpellID)
                    if id and not seen[id] and not isLong(id) then
                        seen[id] = true
                        order = order + 1
                        -- every id the entry answers to (own, override, linked): the aura may carry any of them
                        local ids, have, stacks = {}, {}, nil
                        local function take(value)
                            value = plainId(value)
                            if value and not have[value] then
                                have[value] = true
                                ids[#ids + 1] = value
                                local max = stacksOf(value)
                                if max and (not stacks or max > stacks) then
                                    stacks = max
                                end
                            end
                        end
                        take(id)
                        take(info.spellID)
                        take(info.overrideSpellID)
                        local linked = info.linkedSpellIDs
                        if type(linked) == "table" and not C.secret(linked) then
                            for j = 1, #linked do
                                take(linked[j])
                            end
                        end
                        table.sort(ids)
                        out[#out + 1] = { id = id, ids = ids, name = nameOf(id), icon = iconOf(id), stacks = stacks, order = order }
                    end
                end
            end
        end
    end
    table.sort(out, byOrder)
    return out
end

-- True while the list cannot be renewed (combat or restricted auras).
function PF.Locked()
    return C.inCombat() or restricted()
end

-- The procs the client tracks for the player: { { id, name, icon, stacks }, ... } in the viewer's order (stacks: the maximum when
-- the aura stacks, otherwise nil). Renewed on every call out of combat, the last result in combat
-- (and when the viewer is missing or not ready).
function PF.Candidates()
    if not C.inCombat() and not restricted() then
        local ok, list = pcall(read)
        if ok and list == nil then
            -- the viewer is missing or not ready: the last good list stands instead of an empty one
        elseif ok then
            cache = list
        else
            C.LogFailure("procfx.candidates", list)
        end
    end
    return cache
end

-- Storage ---------------------------------------------------------------------------------------------------------------

local PATH = "modules.procfx.procs"

local function classKey()
    local class = CD and type(CD.Class) == "function" and CD.Class()
    if type(class) == "string" then
        return class
    end
    local situation = ns.Situation and ns.Situation.class
    if type(situation) == "string" and not C.secret(situation) and situation:match("^%u+$") then
        return situation
    end
    local ok, _, token = pcall(UnitClass, "player")
    token = ok and C.plain(token) or nil
    if type(token) == "string" and token:match("^%u+$") then
        return token
    end
    return nil
end

local function procsRoot()
    local cfg = DB.Get(PATH)
    return type(cfg) == "table" and cfg or {}
end

-- The assignment of a spell id: { theme, place, full } (theme and place nil when not set). full is on unless it was switched
-- off explicitly; it only counts for auras that stack.
function PF.Get(id)
    local class = classKey()
    local list = class and procsRoot()[class]
    local entry = type(list) == "table" and list[tostring(id)]
    if type(entry) ~= "table" then
        return { full = true }
    end
    return { theme = entry.theme, place = entry.place, full = entry.full ~= false }
end

local function copyProcs(map)
    local out = {}
    for class, list in pairs(map) do
        out[class] = {}
        for key, entry in pairs(list) do
            out[class][key] = { theme = entry.theme, place = entry.place, full = entry.full }
        end
    end
    return out
end

-- Sets one field (theme, place or full) of a spell id; nil or an invalid value clears theme and place.
function PF.Set(id, field, value)
    if field ~= "theme" and field ~= "place" and field ~= "full" then
        return false
    end
    local number = plainId(id)
    local class = classKey()
    if not number or not class then
        return false
    end
    local key = tostring(number)
    local map = copyProcs(procsRoot())
    map[class] = map[class] or {}
    local entry = map[class][key] or {}
    if field == "full" then
        if value == nil then
            entry.full = nil
        else
            entry.full = value == true
        end
    elseif field == "theme" then
        entry.theme = PF.isTheme[value] and value or nil
    else
        entry.place = PF.isPlace[value] and value or nil
    end
    map[class][key] = entry
    local done = DB.Set(PATH, map)
    if type(PF.Invalidate) == "function" then
        PF.Invalidate()
    end
    return done
end

-- The procs with a theme and a place, in the order of the list: { { id, theme, place, full, stacks }, ... }.
function PF.Assigned()
    local out = {}
    local class = classKey()
    local list = class and procsRoot()[class]
    if type(list) ~= "table" then
        return out
    end
    for _, cand in ipairs(PF.Candidates()) do
        local entry = list[tostring(cand.id)]
        if type(entry) == "table" and entry.theme and entry.place then
            out[#out + 1] = { id = cand.id, ids = cand.ids, theme = entry.theme, place = entry.place, full = entry.full ~= false,
                stacks = cand.stacks }
        end
    end
    return out
end
