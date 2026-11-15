local ADDON, ns = ...

local C, L, CD = ns.C, ns.L, ns.CD

local type = type

-- Spell facts the module needs, each behind its own guard. Names and signatures, checked in
-- Blizzard_APIDocumentationGenerated: C_SpellBook.IsSpellKnown(spellID, spellBank = Player) -> bool,
-- C_Spell.GetSpellTexture(spellIdentifier) -> iconID, C_Spell.GetSpellName(spellIdentifier) -> name,
-- C_SpellBook.GetNumSpellBookSkillLines() / GetSpellBookSkillLineInfo(index) (itemIndexOffset, numSpellBookItems,
-- shouldHide, isGuild, offSpecID) and GetSpellBookItemInfo(slot, bank) (itemType, spellID, isPassive, isOffSpec, name,
-- iconID). GetSpellBaseCooldown (global, milliseconds in Classic) is listed in forever_api.json but has no
-- documentation: it is optional and only narrows the add list.

CD.UNKNOWN_ICON = "Interface\\Icons\\INV_Misc_QuestionMark"

-- The cooldown a spell needs before the add list offers it (milliseconds).
CD.MIN_BASE_COOLDOWN = 10000

local function isKnown(id)
    local book = C_SpellBook
    if type(book) == "table" and type(book.IsSpellKnown) == "function" then
        return book.IsSpellKnown(id) == true
    end
    if type(IsSpellKnown) == "function" then
        return IsSpellKnown(id) == true
    end
    return false
end

-- True when the character knows the spell. False as well when no known-API exists or it keeps failing.
function CD.Known(id)
    return C.guard(CD.KEY_KNOWN, isKnown, id) == true
end

local function textureOf(id)
    local texture = C_Spell.GetSpellTexture(id)
    return texture
end

-- The icon of a spell, or the question mark.
function CD.Texture(id)
    if type(id) ~= "number" then
        return CD.UNKNOWN_ICON
    end
    -- one pcall per call, no breaker: a spell that fails must not blank the icons and lists of the others
    local ok, texture = pcall(textureOf, id)
    if not ok or texture == nil or C.secret(texture) then
        return CD.UNKNOWN_ICON
    end
    return texture
end

local function nameOf(id)
    return C_Spell.GetSpellName(id)
end

-- The name of a spell; a placeholder text when the client does not know the id.
function CD.Name(id)
    local ok, name = pcall(nameOf, id)
    if ok and type(name) == "string" and not C.secret(name) and name ~= "" then
        return name
    end
    return string.format(L("Zauber %d", "Spell %d"), id)
end

-- Spell book ------------------------------------------------------------------------------------------------------------

local function baseCooldown(id)
    if type(GetSpellBaseCooldown) ~= "function" then
        return nil
    end
    local ms = GetSpellBaseCooldown(id)
    if type(ms) == "number" and not C.secret(ms) then
        return ms
    end
    return nil
end

local function bank()
    local enum = Enum and Enum.SpellBookSpellBank
    return type(enum) == "table" and enum.Player or 0
end

local function spellType()
    local enum = Enum and Enum.SpellBookItemType
    return type(enum) == "table" and enum.Spell or 1
end

-- Calls fn(spellID, name, texture) for each active (not passive, not off-spec, not lower rank) spell of the player's
-- own spell book, once per spell. Returns the number of spells passed on; nil when the spell book cannot be read.
local function walkBook(fn)
    local book = C_SpellBook
    if type(book) ~= "table" or type(book.GetNumSpellBookSkillLines) ~= "function"
        or type(book.GetSpellBookSkillLineInfo) ~= "function" or type(book.GetSpellBookItemInfo) ~= "function" then
        return nil
    end
    local lines = book.GetNumSpellBookSkillLines()
    if type(lines) ~= "number" or C.secret(lines) then
        return nil
    end
    local player, SPELL, seen, count = bank(), spellType(), {}, 0
    for line = 1, lines do
        local info = book.GetSpellBookSkillLineInfo(line)
        if type(info) == "table" and not info.shouldHide and not info.isGuild and not info.offSpecID then
            local first, num = info.itemIndexOffset, info.numSpellBookItems
            if type(first) == "number" and type(num) == "number" then
                for slot = first + 1, first + num do
                    local item = book.GetSpellBookItemInfo(slot, player)
                    local id = type(item) == "table" and item.spellID or nil
                    if type(id) == "number" and not C.secret(id) and item.itemType == SPELL and not item.isPassive
                        and not item.isOffSpec and not seen[id] then
                        local low = type(book.IsSpellBookItemLowRank) == "function"
                            and book.IsSpellBookItemLowRank(slot, player) == true
                        if not low then
                            seen[id] = true
                            count = count + 1
                            fn(id, item.name, item.iconID)
                        end
                    end
                end
            end
        end
    end
    return count
end

-- True once the spell book has content; the template initialisation waits for it.
function CD.BookReady()
    local ready = false
    local count = C.guard(CD.KEY_BOOK, function()
        return walkBook(function()
            ready = true
        end)
    end)
    return count ~= nil and ready
end

-- The add list: { { id, name, texture }, ... } in spell book order. Without a search text only spells whose base
-- cooldown is long enough (when the client tells it); a search text matches every active spell by name.
function CD.BookList(search)
    local out = {}
    local needle = type(search) == "string" and string.lower(search) or ""
    local filtered = needle == ""
    local ok = C.guard(CD.KEY_BOOK, function()
        return walkBook(function(id, name, texture)
            if type(name) ~= "string" or C.secret(name) then
                name = CD.Name(id)
            end
            if not filtered then
                if not string.find(string.lower(name), needle, 1, true) then
                    return
                end
            else
                local ms = baseCooldown(id)
                if ms ~= nil and ms < CD.MIN_BASE_COOLDOWN then
                    return
                end
            end
            out[#out + 1] = { id = id, name = name, texture = texture or CD.UNKNOWN_ICON }
        end)
    end)
    return out, ok ~= nil
end
