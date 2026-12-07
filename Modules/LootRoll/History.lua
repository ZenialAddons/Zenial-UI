local ADDON, ns = ...

local H = {filter = "all", rows = {}}
ns.LootRollHistory = H
local D, M, N, tr = ns.D, ns.LootRollModel, ns.LootRollNative, ns.L

-- Modules/LootRoll: the finished rolls of this character, newest first, in a window of the ZENIAL UI design. The window only
-- reads the history and sends nothing: no roll choice, no chat line. A shift click puts the item link into the chat input.
-- Clearing asks for a second click on the button (the button's own confirmation).

local WIDTH, HEIGHT, ROW_HEIGHT, PAD = 560, 440, 22, 12
local LIST_WIDTH = WIDTH - 2 * PAD - 10
local FILTERS = {
    {"all", tr("Alle", "All")}, {"won", tr("Gewonnen", "Won")}, {"need", tr("Bedarf", "Need")},
    {"greed", tr("Gier", "Greed")},
}

local function kindLabel(kind)
    local cards = ns.LootRollCards
    return cards and cards.KindLabel(kind) or tostring(kind or "?")
end

-- The window position is saved per character: { point, x, y } relative to the centre of the screen.
local function savedPosition()
    local char = ns.DB.Char()
    local data = type(char.lootRoll) == "table" and char.lootRoll.window
    if type(data) == "table" and type(data.x) == "number" and type(data.y) == "number" then
        return data
    end
end

local function savePosition(x, y)
    local char = ns.DB.Char()
    if type(char.lootRoll) ~= "table" then char.lootRoll = {} end
    char.lootRoll.window = {x = x, y = y}
end

local function itemText(entry)
    local name, prefix = M.LinkParts(entry.link)
    local text = (prefix or "") .. "[" .. (name or "?") .. "]" .. (prefix and "|r" or "")
    if (entry.count or 1) > 1 then text = text .. " x" .. entry.count end
    return text
end

local function resultText(entry)
    if entry.result == "won" and entry.winner then
        local winner = entry.winner
        local text = tr("Gewinner: ", "Winner: ") .. (winner.name or "?") .. " (" .. kindLabel(winner.kind)
        if winner.roll then text = text .. " " .. winner.roll end
        return text .. ")", entry.selfWon and "success" or "text"
    elseif entry.result == "allPassed" then
        return tr("Alle haben gepasst", "Everyone passed"), "muted"
    end
    return tr("Ergebnis unbekannt", "Result unknown"), "muted"
end

local function timeText(entry)
    local text = entry.t and entry.t > 0 and N.Call(_G.date, tr("%d.%m. %H:%M", "%m/%d %H:%M"), entry.t)
    return type(text) == "string" and text or ""
end

local function showTip(row)
    local entry, tip = row.entry, _G.GameTooltip
    if not entry or not tip or not tip.SetOwner then return end
    tip:SetOwner(row, "ANCHOR_RIGHT")
    if not (tip.SetHyperlink and pcall(tip.SetHyperlink, tip, entry.link)) then tip:SetText(itemText(entry)) end
    if #entry.players > 0 then
        tip:AddLine(" ")
        for _, player in ipairs(entry.players) do
            local line = (player.name or "?") .. "  " .. kindLabel(player.kind) .. (player.roll and (" " .. player.roll) or "")
            if player.win then tip:AddLine(line, 1, .82, 0) else tip:AddLine(line, 1, 1, 1) end
        end
    end
    tip:Show()
end

local function cell(row, role, key)
    local fs = D.text(row, role, "small")
    fs:SetTextColor(D.color(key))
    return fs
end

local function createRow(f, index)
    local content = f.scroll.child
    local row = CreateFrame("Button", nil, content)
    row:SetSize(LIST_WIDTH, ROW_HEIGHT)
    row:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -(index - 1) * ROW_HEIGHT)
    row.when = cell(row, "body", "muted")
    row.when:SetPoint("LEFT", 4, 0); row.when:SetWidth(70)
    row.item = cell(row, "body", "text")
    row.item:SetPoint("LEFT", 78, 0); row.item:SetWidth(170); row.item:SetWordWrap(false)
    row.own = cell(row, "body", "muted")
    row.own:SetPoint("LEFT", 252, 0); row.own:SetWidth(64); row.own:SetWordWrap(false)
    row.result = cell(row, "body", "text")
    row.result:SetPoint("LEFT", 320, 0); row.result:SetWidth(LIST_WIDTH - 320 - 4); row.result:SetWordWrap(false)
    row:SetScript("OnEnter", showTip)
    row:SetScript("OnLeave", function()
        local tip = _G.GameTooltip
        if tip and tip.Hide then tip:Hide() end
    end)
    row:SetScript("OnClick", function(self)
        if self.entry and N.Call(_G.IsShiftKeyDown) == true then N.Call(_G.HandleModifiedItemClick, self.entry.link) end
    end)
    f.rows[index] = row
    return row
end

local function windowTitle()
    local name = N.Call(_G.UnitName, "player")
    return tr("Loot-Würfe: Verlauf", "Loot rolls: history") .. (type(name) == "string" and (" - " .. name) or "")
end

local function create()
    local Kit = ns.Config.Kit
    local f = CreateFrame("Frame", "ZenialUILootRollHistory", ns.Root)
    f:SetSize(WIDTH, HEIGHT)
    f:SetFrameStrata("HIGH")
    f:SetToplevel(true)
    f:EnableMouse(true)
    f:SetMovable(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", function(self) self:StartMoving() end)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        if type(self.GetCenter) == "function" and ns.Root and type(ns.Root.GetCenter) == "function" then
            local x, y = self:GetCenter()
            local rx, ry = ns.Root:GetCenter()
            if x and rx then savePosition(x - rx, y - ry) end
        end
    end)
    local saved = savedPosition()
    f:SetPoint("CENTER", ns.Root, "CENTER", saved and saved.x or 0, saved and saved.y or 0)
    f:Hide()
    D.panel(f)
    ns.Kit.FamilyTrack(f, {}) -- visual design family: plate, inner line and body
    f.rows = H.rows
    -- the head material of the family behind the title (the title hangs on the head frame: a frame draws above its parent's regions)
    local head = CreateFrame("Frame", nil, f)
    head:EnableMouse(false)
    head:SetPoint("TOPLEFT", f, "TOPLEFT", 4, -4)
    head:SetPoint("TOPRIGHT", f, "TOPRIGHT", -4, -4)
    head:SetHeight(32)
    f.title = D.text(head, "strong", "label")
    f.title:SetPoint("LEFT", head, "LEFT", PAD - 4, 0)
    head.Text = f.title
    ns.Kit.FamilyHeadTrack(head, { text = f.title, lift = 0, clearRight = 28,
        reset = function(text) text:SetTextColor(D.color("text")) end,
        after = function(_, ink)
            f.headInk = ink
            if f.closeButton then
                f.closeButton.ink = ink
                f.closeButton.paint(false)
            end
        end })
    local close = ns.Config.IconButton(f, "close", 22)
    f.closeButton, close.ink = close, f.headInk
    close.paint(false)
    close:SetPoint("TOPRIGHT", f, "TOPRIGHT", -6, -6)
    close:SetScript("OnClick", function() f:Hide() end)
    -- ESC closes the window like the game's own windows.
    if type(_G.UISpecialFrames) == "table" then _G.UISpecialFrames[#_G.UISpecialFrames + 1] = "ZenialUILootRollHistory" end

    f.filters = {}
    for index, spec in ipairs(FILTERS) do
        local button = Kit.Button(f)
        button.frame:SetPoint("TOPLEFT", f, "TOPLEFT", PAD + (index - 1) * 106, -(PAD + 28))
        button.filter = spec[1]
        button.text_ = spec[2]
        f.filters[index] = button
    end

    f.scroll = ns.Config.NewScroll(f)
    f.scroll.frame:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -(PAD + 66))
    f.scroll.frame:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -PAD, PAD + 36)
    f.empty = D.text(f.scroll.child, "body", "small")
    f.empty:SetTextColor(D.color("muted"))
    f.empty:SetPoint("TOPLEFT", 4, -4)
    f.empty:SetWidth(LIST_WIDTH - 10)

    f.clear = Kit.Button(f)
    f.clear.frame:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", PAD, PAD)
    f.clear:Configure({label = tr("Verlauf löschen", "Clear history"), confirm = tr("Wirklich löschen?", "Really clear?"),
        danger = true, width = 170, run = function() ns.LootRoll.ClearHistory() end})
    f.count = D.text(f, "body", "small")
    f.count:SetTextColor(D.color("muted"))
    f.count:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -PAD - 6, PAD + 6)
    f.count:SetJustifyH("RIGHT")
    f.count:SetWidth(240)
    -- Closing takes a pending confirmation back.
    f:SetScript("OnHide", function() f.clear:Configure(f.clear.def) end)
    H.frame = f
end

function H.Refresh()
    local f = H.frame
    if not f or not f:IsShown() then return end
    f.title:SetText(windowTitle())
    for _, button in ipairs(f.filters) do
        button:Configure({label = button.text_, primary = button.filter == H.filter, width = 100,
            run = function() H.filter = button.filter; H.Refresh() end})
    end
    local all = ns.LootRoll.History()
    local list = M.Filter(all, H.filter)
    f.empty:SetText(#all == 0 and tr("Noch keine Würfe im Verlauf.", "No rolls in the history yet.")
        or tr("Keine Einträge für diesen Filter.", "No entries for this filter."))
    f.empty:SetShown(#list == 0)
    for index, entry in ipairs(list) do
        local row = f.rows[index] or createRow(f, index)
        row.entry = entry
        row.when:SetText(timeText(entry))
        row.item:SetText(itemText(entry))
        row.own:SetText(entry.own and (tr("Du: ", "You: ") .. kindLabel(entry.own)) or "")
        local text, key = resultText(entry)
        row.result:SetText(text)
        row.result:SetTextColor(D.color(key))
        row:Show()
    end
    for index = #list + 1, #f.rows do f.rows[index].entry = nil; f.rows[index]:Hide() end
    f.count:SetText(string.format("%d / %d", #list, #all))
    f.scroll:SetContentHeight(math.max(1, #list) * ROW_HEIGHT)
end

function H.Show()
    if not H.frame then create() end
    H.frame:Show()
    H.Refresh()
end

function H.Toggle()
    if H.frame and H.frame:IsShown() then H.frame:Hide() else H.Show() end
end

function H.Hide()
    if H.frame then H.frame:Hide() end
end
