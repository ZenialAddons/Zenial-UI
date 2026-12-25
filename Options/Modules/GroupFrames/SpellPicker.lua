local ADDON, ns = ...

local C, D, L, Config = ns.C, ns.D, ns.L, ns.Config
local GF = ns.GroupFrames
local Kit = Config.Kit

local max = math.max

-- The building blocks of the spell choice, shared by the click binding page and the quick spells view (ClicksPage.lua):
-- the label of a spell (name and rank), its icon, the list of the spell book with a search, the row of a list and the
-- class name. Fill() writes the search field and the matches into the flow of a page and calls `onPick(id)` for the spell
-- the player chooses. Nothing here stores anything.

local SP = {}
GF.SpellPicker = SP

local ROW_H = 44
local ICON = 28
local MAX_ROWS = 30
SP.ROW_H, SP.ICON, SP.MAX_ROWS = ROW_H, ICON, MAX_ROWS

function SP.ClassName(class)
    local names = {
        WARRIOR = L("Krieger", "Warrior"), PALADIN = L("Paladin", "Paladin"), PRIEST = L("Priester", "Priest"),
        SHAMAN = L("Schamane", "Shaman"), DRUID = L("Druide", "Druid"), ROGUE = L("Schurke", "Rogue"),
        MAGE = L("Magier", "Mage"), WARLOCK = L("Hexenmeister", "Warlock"), HUNTER = L("Jäger", "Hunter"),
    }
    return names[class] or class
end

-- Spells: names and icons come from the cooldowns module when it is loaded, from the client otherwise. -------------------

local UNKNOWN_ICON = "Interface\\Icons\\INV_Misc_QuestionMark"
SP.UNKNOWN_ICON = UNKNOWN_ICON

local function spellName(id)
    if ns.CD and ns.CD.Name then
        return ns.CD.Name(id)
    end
    local name = C.guard("groupframes.spellname", function()
        return C_Spell.GetSpellName(id)
    end)
    if type(name) == "string" and name ~= "" and not C.secret(name) then
        return name
    end
    return string.format(L("Zauber %d", "Spell %d"), id)
end

-- The rank text of a spell ("Rank 3"), when the client has one; empty otherwise.
local function spellRank(id)
    if type(C_Spell) ~= "table" or type(C_Spell.GetSpellSubtext) ~= "function" then
        return ""
    end
    local rank = C.guard("groupframes.spellrank", C_Spell.GetSpellSubtext, id)
    if type(rank) == "string" and not C.secret(rank) then
        return rank
    end
    return ""
end

-- The name, followed by the rank in parentheses when there is one.
local function withRank(name, rank)
    if type(rank) == "string" and rank ~= "" and not C.secret(rank) then
        return name .. " (" .. rank .. ")"
    end
    return name
end

local function spellLabel(id)
    return withRank(spellName(id), spellRank(id))
end

local function spellIcon(id)
    if ns.CD and ns.CD.Texture then
        return ns.CD.Texture(id)
    end
    local texture = C.guard("groupframes.spellicon", function()
        return C_Spell.GetSpellTexture(id)
    end)
    if texture == nil or C.secret(texture) then
        return UNKNOWN_ICON
    end
    return texture
end

SP.Name, SP.WithRank, SP.Label, SP.Icon = spellName, withRank, spellLabel, spellIcon

-- Every active spell of the spell book whose name contains `search` (all when it is empty): { { id, name, texture } }.
-- The cooldowns module's list serves a search text; without one it would hold back spells with short cooldowns, so
-- the whole book is walked here (a minimal copy of that walk).
local function walkBook(search)
    local out = {}
    local book = C_SpellBook
    if type(book) ~= "table" or type(book.GetNumSpellBookSkillLines) ~= "function"
        or type(book.GetSpellBookSkillLineInfo) ~= "function" or type(book.GetSpellBookItemInfo) ~= "function" then
        return out, false
    end
    local lines = book.GetNumSpellBookSkillLines()
    if type(lines) ~= "number" or C.secret(lines) then
        return out, false
    end
    local enum = Enum
    local player = type(enum) == "table" and type(enum.SpellBookSpellBank) == "table" and enum.SpellBookSpellBank.Player or 0
    local SPELL = type(enum) == "table" and type(enum.SpellBookItemType) == "table" and enum.SpellBookItemType.Spell or 1
    local needle = string.lower(search or "")
    local seen = {}
    for line = 1, lines do
        local info = book.GetSpellBookSkillLineInfo(line)
        if type(info) == "table" and not info.shouldHide and not info.isGuild and not info.offSpecID then
            local first, num = info.itemIndexOffset, info.numSpellBookItems
            if type(first) == "number" and type(num) == "number" then
                for slot = first + 1, first + num do
                    local item = book.GetSpellBookItemInfo(slot, player)
                    local id = type(item) == "table" and item.spellID or nil
                    if type(id) == "number" and not C.secret(id) and item.itemType == SPELL and not item.isPassive
                        and not item.isOffSpec and not seen[id]
                        and not (type(book.IsSpellBookItemLowRank) == "function"
                            and book.IsSpellBookItemLowRank(slot, player) == true) then
                        seen[id] = true
                        local name = item.name
                        if type(name) ~= "string" or C.secret(name) then
                            name = spellName(id)
                        end
                        if needle == "" or string.find(string.lower(name), needle, 1, true) then
                            out[#out + 1] = { id = id, name = name, rank = item.subName, texture = item.iconID or UNKNOWN_ICON }
                        end
                    end
                end
            end
        end
    end
    return out, true
end

function SP.List(search)
    if search ~= "" and ns.CD and ns.CD.BookList then
        return ns.CD.BookList(search)
    end
    return walkBook(search)
end

function SP.Copy(list)
    local out = {}
    for i = 1, #list do
        out[i] = list[i]
    end
    return out
end

-- A row: icon, title, a status line and right-aligned buttons. -------------------------------------------------------------

local Row = {}
Row.__index = Row

-- def: texture (false: no icon), title, status, statusColor, buttons, tip (a spell id: the game's tooltip of it on the row)
function Row:Set(def)
    local f = self.frame
    self.icon:SetTexture(def.texture or UNKNOWN_ICON)
    self.icon:SetShown(def.texture ~= false)
    self.name:SetText(def.title or "")
    self.status:SetText(def.status or "")
    Kit.SetColor(self.status, def.statusColor or "muted")
    self.tip = def.tip
    if def.tip ~= nil or self.tipped then
        f:EnableMouse(def.tip ~= nil)
        self.tipped = def.tip ~= nil
    end
    local list = def.buttons or {}
    for i = 1, max(#list, #self.buttons) do
        local b = self.buttons[i]
        if i <= #list then
            if not b then
                b = Kit.Button(f)
                self.buttons[i] = b
            end
            b:Configure(list[i])
            b.frame:Show()
        elseif b then
            b.frame:Hide()
        end
    end
    local x = 10
    for i = #list, 1, -1 do
        local b = self.buttons[i]
        b.frame:ClearAllPoints()
        b.frame:SetPoint("RIGHT", f, "RIGHT", -x, 0)
        x = x + (b.frame:GetWidth() or 80) + 6
    end
    local left = def.texture ~= false and ICON + 20 or 12
    self.name:ClearAllPoints()
    if (def.status or "") == "" then
        -- one line only: in the middle of the row, level with the icon and the buttons
        self.name:SetPoint("LEFT", f, "LEFT", left, 0)
        self.name:SetPoint("RIGHT", f, "RIGHT", -(x + 6), 0)
    else
        self.name:SetPoint("TOPLEFT", f, "TOPLEFT", left, -7)
        self.name:SetPoint("TOPRIGHT", f, "TOPRIGHT", -(x + 6), -7)
    end
    self.status:ClearAllPoints()
    self.status:SetPoint("TOPLEFT", f, "TOPLEFT", left, -24)
    self.status:SetPoint("TOPRIGHT", f, "TOPRIGHT", -(x + 6), -24)
end

-- The tooltip of the spell of the row; a refusal or a secret answer shows none.
local function showTip(r)
    if r.tip == nil or type(GameTooltip) ~= "table" then
        return
    end
    GameTooltip:SetOwner(r.frame, "ANCHOR_RIGHT")
    C.guard("groupframes.spelltip", function()
        GameTooltip:SetSpellByID(r.tip)
    end)
    GameTooltip:Show()
end

local function hideTip(r)
    if type(GameTooltip) == "table" and GameTooltip:GetOwner() == r.frame then
        GameTooltip:Hide()
    end
end

function SP.NewRow(parent)
    local r = setmetatable({ buttons = {} }, Row)
    local f = CreateFrame("Frame", nil, parent)
    D.panel(f, { surface = "panel", shadow = false })
    r.frame = f
    r.icon = f:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(ICON, ICON)
    r.icon:SetPoint("LEFT", f, "LEFT", 10, 0)
    r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    r.name = Kit.Text(f, "strong", "label", "text")
    r.name:SetWordWrap(false)
    r.status = Kit.Text(f, "body", "small", "muted")
    r.status:SetWordWrap(false)
    f:SetScript("OnEnter", function() showTip(r) end)
    f:SetScript("OnLeave", function() hideTip(r) end)
    return r
end

-- The choice ----------------------------------------------------------------------------------------------------------------

-- Writes the search field and the matching spells of the spell book into the flow of a page.
--   ctx.flow              the flow of the page
--   ctx.search            the search field (Kit.Edit), ctx.text its text
--   ctx.bar               a button bar right of the search field (optional)
--   ctx.rows              a pool of rows (SP.NewRow), reset by the caller
--   ctx.note(text, key)   adds a note to the flow
--   ctx.chosen            the spell id that is chosen at the moment (shown as "chosen"), or nil
--   ctx.onPick(id)        called when a spell is chosen
function SP.Fill(ctx)
    local flow, search = ctx.flow, ctx.search
    search.placed = true -- the caller shows the field again only when it was placed
    search.frame:Show()
    flow:Field(search, ctx.bar)
    local found, ok = SP.List(ctx.text)
    if not ok then
        ctx.note(L("Das Zauberbuch lässt sich im Moment nicht lesen.", "The spell book cannot be read right now."), "danger")
    elseif #found == 0 then
        ctx.note(L("Kein passender Zauber gefunden.", "No matching spell found."), "muted")
    end
    for i = 1, math.min(#found, MAX_ROWS) do
        local spell = found[i]
        local row = ctx.rows:Next()
        row:Set({ texture = spell.texture, title = withRank(spell.name, spell.rank),
            status = spell.id == ctx.chosen and L("gewählt", "chosen") or "", statusColor = "accent",
            buttons = { { label = L("Wählen", "Choose"), enabled = spell.id ~= ctx.chosen, run = function()
                ctx.onPick(spell.id)
            end } } })
        flow:Row(row.frame, ROW_H)
        flow:Gap(4)
    end
    if #found > MAX_ROWS then
        ctx.note(string.format(L("Es gibt %d Treffer. Gezeigt werden die ersten %d.",
            "There are %d matches. The first %d are shown."), #found, MAX_ROWS), "muted")
    end
end
