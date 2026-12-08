local ADDON, ns = ...

local C, E, D, L, Config, Controls, NP = ns.C, ns.E, ns.D, ns.L, ns.Config, ns.Controls, ns.NP
local Kit = Config.Kit
local Designer = NP.Designer

-- The list of the parts of the design being edited, left of the canvas: the parts by place with a switch for "visible", a click
-- selects, the selected row has two buttons that move it inside its row (they write the order, see DesignDraft Shift). Under the
-- list: add a part (a menu of the kinds in six groups), remove the selected part, undo, redo. Every action goes through
-- Designer.Apply, so every one is written at once.

local LIST_W = 200
local ROW_H, HEAD_H = 28, 24
Designer.LIST_W = LIST_W

local HEADINGS = {
    bar = L("Auf dem Balken", "On the bar"),
    above = L("Über dem Balken", "Above the bar"),
    below = L("Unter dem Balken", "Below the bar"),
    left = L("Links", "Left"),
    right = L("Rechts", "Right"),
    free = L("Frei", "Free"),
}

local function paintRow(row)
    local r, g, b = D.color("raised")
    row.bg:SetColorTexture(r, g, b, row.selected and 0.95 or (row.hot and 0.55 or 0))
    local ar, ag, ab = D.color("accent")
    row.mark:SetColorTexture(ar, ag, ab, 1)
    row.mark:SetShown(row.selected == true)
    Kit.SetColor(row.text, row.dim and "muted" or "text")
end

local function iconButton(parent, icon)
    local button = Config.IconButton(parent, icon, 22)
    button:RegisterForClicks("LeftButtonUp")
    return button
end

local function newRow(parent)
    local frame = CreateFrame("Button", nil, parent)
    frame:SetHeight(ROW_H)
    frame:RegisterForClicks("LeftButtonUp")
    local row = { frame = frame }
    row.bg = frame:CreateTexture(nil, "BACKGROUND")
    row.bg:SetAllPoints(frame)
    row.mark = frame:CreateTexture(nil, "ARTWORK")
    row.mark:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    row.mark:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
    row.mark:SetWidth(2)
    row.switch = Kit.Switch(frame)
    row.switch.frame:SetPoint("LEFT", frame, "LEFT", 8, 0)
    row.text = Kit.Text(frame, "body", "body", "text")
    row.text:SetPoint("LEFT", row.switch.frame, "RIGHT", 8, 0)
    row.text:SetWordWrap(false)
    row.down = iconButton(frame, "down")
    row.down:SetPoint("RIGHT", frame, "RIGHT", -4, 0)
    row.up = iconButton(frame, "up")
    row.up:SetPoint("RIGHT", row.down, "LEFT", -2, 0)
    frame:SetScript("OnEnter", function()
        row.hot = true
        paintRow(row)
    end)
    frame:SetScript("OnLeave", function()
        row.hot = false
        paintRow(row)
    end)
    frame:SetScript("OnClick", function()
        if row.id then
            Designer.SelectPart(row.id)
        end
    end)
    D.register(frame, function()
        paintRow(row)
    end)
    return row
end

local function newHead(parent)
    local frame = CreateFrame("Frame", nil, parent)
    frame:SetHeight(HEAD_H)
    local head = { frame = frame }
    head.text = Kit.Text(frame, "strong", "tiny", "muted")
    head.text:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 8, 4)
    head.text:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -4, 4)
    head.text:SetWordWrap(false)
    return head
end

-- The menu "+ Part" -------------------------------------------------------------------------------------------------------------
-- A panel over the page with the kinds in the groups of DesignWords (heading, then the kinds), the groups in as many columns as
-- keep it low; a kind the design already holds as often as it may is dimmed and does nothing.

local MENU_COL_W, MENU_ROW_H, MENU_HEAD_H, MENU_PAD = 176, 24, 26, 8
local menu = {}

local function kindName(kind)
    return NP.DesignWords.Kind(kind) or kind
end

local function kindsOfGroup(key)
    local out = {}
    for _, kind in ipairs(NP.Widgets.Kinds()) do
        if NP.DesignWords.Group(kind) == key then
            out[#out + 1] = kind
        end
    end
    table.sort(out, function(a, b)
        local na, nb = kindName(a), kindName(b)
        if na ~= nb then
            return na < nb
        end
        return a < b
    end)
    return out
end

local function closeMenu()
    if menu.frame and menu.frame:IsShown() then
        menu.frame:Hide()
    end
end
Designer.CloseAddMenu = closeMenu

-- The sentence of a refused "Add" for the list: shown under the button until the draft changes.
local function refuse(parts, key)
    local draft = Designer.Draft()
    parts.problem = { key = key, draft = draft, design = draft and draft.design }
    Designer.Refresh()
end

local function addKind(parts, kind)
    parts.problem = nil
    local added
    local ok, problem = Designer.Apply(function(draft)
        local id, why = draft:Add(kind)
        if not id then
            return false, why
        end
        added = id
        return true
    end)
    if ok and added then
        Designer.SelectPart(added)
    elseif not ok then
        refuse(parts, problem)
    end
end

local function buildMenu()
    if menu.frame then
        return menu
    end
    local catcher = CreateFrame("Button", nil, ns.Root)
    catcher:SetAllPoints(ns.Root)
    catcher:SetFrameStrata("FULLSCREEN_DIALOG")
    catcher:SetFrameLevel(1)
    catcher:EnableMouse(true)
    catcher:Hide()
    catcher:SetScript("OnMouseDown", closeMenu)
    local frame = CreateFrame("Frame", nil, ns.Root)
    frame:SetFrameStrata("FULLSCREEN_DIALOG")
    frame:SetFrameLevel(20)
    frame:EnableMouse(true)
    frame:Hide()
    D.panel(frame, { surface = "raised" }):SetBackgroundAlpha(1) -- opaque: the list under the menu must not show through
    -- the keyboard of the menu follows the rules of the canvas keys (Canvas.SyncKeys): resting state "let keys through", the
    -- keyboard only while the menu is open outside a fight, no propagate call in a fight (protected), and the menu closes when a
    -- fight begins. A frame that has the keyboard and never was told to let keys through swallows every key.
    local function keys(open)
        if not C.inCombat() and frame.SetPropagateKeyboardInput then
            C.call(frame.SetPropagateKeyboardInput, frame, true)
        end
        frame:EnableKeyboard(open == true and not C.inCombat() and not C.fighting())
    end
    keys(false)
    frame:SetScript("OnShow", function()
        keys(true)
    end)
    frame:SetScript("OnHide", function()
        catcher:Hide()
        -- only the keyboard goes: the propagate state is not touched here, because the menu also hides inside its own key
        -- handler (Escape), where a change would let that Escape go on to the window
        frame:EnableKeyboard(false)
    end)
    frame:SetScript("OnKeyDown", function(self, key)
        if C.inCombat() then
            if key == "ESCAPE" then
                closeMenu()
            end
            return
        end
        if key == "ESCAPE" then
            closeMenu()
        end
        if self.SetPropagateKeyboardInput then
            C.call(self.SetPropagateKeyboardInput, self, key ~= "ESCAPE")
        end
    end)
    E.On("PLAYER_REGEN_DISABLED", function()
        closeMenu()
        keys(false)
    end, "plates.designer.menu")
    menu.frame, menu.catcher, menu.heads, menu.items = frame, catcher, {}, {}

    -- the groups in columns, in the order of the groups; a column takes the next group while it stays near a third of the lines
    local groups, total = {}, 0
    for _, key in ipairs(NP.DesignWords.Groups()) do
        local kinds = kindsOfGroup(key)
        groups[#groups + 1] = { key = key, kinds = kinds, lines = #kinds + 1 }
        total = total + #kinds + 1
    end
    local limit = math.ceil(total / 3) + 1
    local columns, column, used = {}, nil, 0
    for _, group in ipairs(groups) do
        if not column or (used > 0 and used + group.lines > limit) then
            column, used = {}, 0
            columns[#columns + 1] = column
        end
        column[#column + 1] = group
        used = used + group.lines
    end
    local tallest = 0
    for c, inColumn in ipairs(columns) do
        local y = MENU_PAD
        for _, group in ipairs(inColumn) do
            local head = Kit.Text(frame, "strong", "tiny", "muted")
            head:SetPoint("TOPLEFT", frame, "TOPLEFT", MENU_PAD + (c - 1) * MENU_COL_W + 8, -y - 8)
            head:SetWordWrap(false)
            menu.heads[#menu.heads + 1] = { text = head, key = group.key }
            y = y + MENU_HEAD_H
            for _, kind in ipairs(group.kinds) do
                local button = CreateFrame("Button", nil, frame)
                button:SetSize(MENU_COL_W - 4, MENU_ROW_H)
                button:SetPoint("TOPLEFT", frame, "TOPLEFT", MENU_PAD + (c - 1) * MENU_COL_W, -y)
                button:RegisterForClicks("LeftButtonUp")
                local hot = button:CreateTexture(nil, "BACKGROUND")
                hot:SetAllPoints(button)
                hot:Hide()
                local label = Kit.Text(button, "body", "body", "text")
                label:SetPoint("LEFT", button, "LEFT", 8, 0)
                label:SetPoint("RIGHT", button, "RIGHT", -8, 0)
                label:SetWordWrap(false)
                local item = { kind = kind, frame = button, label = label, hot = hot }
                button:SetScript("OnEnter", function()
                    if item.enabled then
                        hot:SetColorTexture(D.color("lineStrong"))
                        hot:SetAlpha(0.5)
                        hot:Show()
                    end
                end)
                button:SetScript("OnLeave", function()
                    hot:Hide()
                end)
                button:SetScript("OnClick", function()
                    if item.enabled then
                        closeMenu()
                        addKind(menu.parts, kind)
                    end
                end)
                menu.items[#menu.items + 1] = item
                y = y + MENU_ROW_H
            end
            y = y + 4
        end
        tallest = math.max(tallest, y)
    end
    menu.height = tallest + MENU_PAD
    frame:SetSize(#columns * MENU_COL_W + 2 * MENU_PAD, menu.height)
    return menu
end

-- Opens the menu below `anchor` (above it when there is no room below). `parts` is the list that asked for it.
function Designer.OpenAddMenu(parts, anchor)
    -- not in a fight: the menu would be built or shown with the keyboard while no key can be passed on (see buildMenu)
    if C.inCombat() or C.fighting() then
        return
    end
    Controls.CloseAll()
    local m = buildMenu()
    m.parts = parts
    local draft = Designer.Draft()
    local held = {}
    for _, inst in ipairs(draft and draft.design.widgets or {}) do
        if type(inst) == "table" then
            held[inst.kind] = (held[inst.kind] or 0) + 1
        end
    end
    local locked = NP.BookNewer(NP.Book())
    for _, head in ipairs(m.heads) do
        head.text:SetText(NP.DesignWords.GroupName(head.key) or head.key)
    end
    for _, item in ipairs(m.items) do
        local spec = NP.Widgets.Get(item.kind)
        item.enabled = draft ~= nil and not locked and (held[item.kind] or 0) < (spec and spec.max or 1)
        item.label:SetText(kindName(item.kind))
        Kit.SetColor(item.label, item.enabled and "text" or "muted")
        item.frame:SetAlpha(item.enabled and 1 or 0.5)
        item.hot:Hide()
    end
    m.frame:ClearAllPoints()
    local bottom = anchor:GetBottom()
    if bottom and bottom - m.height - 8 < 0 then
        m.frame:SetPoint("BOTTOMLEFT", anchor, "TOPLEFT", 0, 2)
    else
        m.frame:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -2)
    end
    m.catcher:Show()
    m.frame:Show()
end

-- Exposed for the tests: the menu's frame and its entries (kind, frame, enabled).
function Designer.AddMenu()
    return menu.frame and menu or nil
end

-- The raw part of the draft's design (also for a design that does not compile).
local function instOf(draft, id)
    for _, inst in ipairs(draft.design.widgets) do
        if type(inst) == "table" and inst.id == id then
            return inst
        end
    end
end

-- The names of the parts: the name of the kind, a number after it for a second part of the same kind.
local function names(draft)
    local out, seen = {}, {}
    for _, inst in ipairs(draft.design.widgets) do
        if type(inst) == "table" and type(inst.id) == "string" then
            local base = NP.DesignWords.Kind(inst.kind) or L("Unbekannt", "Unknown")
            seen[base] = (seen[base] or 0) + 1
            out[inst.id] = seen[base] == 1 and base or (base .. " " .. seen[base])
        end
    end
    return out
end

-- The parts as the player sees them: { { key, heading, ids } ... } without the empty groups.
function Designer.PartGroups(draft)
    local out = {}
    for _, group in ipairs(draft:Groups()) do
        if #group.ids > 0 then
            out[#out + 1] = { key = group.key, heading = HEADINGS[group.key] or group.key, ids = group.ids }
        end
    end
    return out
end

-- The list: builds its frames once; Set lays the rows out again and returns the height.
function Designer.NewParts(parent)
    local parts = { frame = CreateFrame("Frame", nil, parent) }
    parts.frame:SetWidth(LIST_W)
    parts.rows = Kit.Pool(function()
        return newRow(parts.frame)
    end)
    parts.heads = Kit.Pool(function()
        return newHead(parts.frame)
    end)
    parts.bar = Kit.Bar(parts.frame)
    parts.removeBar = Kit.Bar(parts.frame)
    parts.addBar = Kit.Bar(parts.frame)
    parts.note = Kit.Note(parts.frame)

    -- draft: the draft or nil, selected: the part id, locked: no action possible (a profile of a newer version)
    function parts:Set(draft, selected, locked)
        self.rows:Reset()
        self.heads:Reset()
        local y = 0
        if draft then
            local named = names(draft)
            for _, group in ipairs(Designer.PartGroups(draft)) do
                local head = self.heads:Next()
                head.text:SetText(group.heading)
                head.frame:ClearAllPoints()
                head.frame:SetPoint("TOPLEFT", self.frame, "TOPLEFT", 0, -y)
                head.frame:SetPoint("TOPRIGHT", self.frame, "TOPRIGHT", 0, -y)
                y = y + HEAD_H
                local movable = group.key ~= "bar" and group.key ~= "free"
                for index, id in ipairs(group.ids) do
                    local inst = instOf(draft, id)
                    local row = self.rows:Next()
                    row.id = id
                    row.selected = id == selected
                    local visible = inst and inst.visible ~= false
                    row.dim = not visible or (inst and inst.enabled == false)
                    row.text:SetText(named[id] or id)
                    row.frame:ClearAllPoints()
                    row.frame:SetPoint("TOPLEFT", self.frame, "TOPLEFT", 0, -y)
                    row.frame:SetPoint("TOPRIGHT", self.frame, "TOPRIGHT", 0, -y)
                    row.switch:Configure({ on = visible == true, enabled = not locked and not (inst and inst.kind == "health"),
                        onChange = function(value)
                            Designer.Apply(function(d)
                                return d:SetVisible(id, value)
                            end)
                        end })
                    row.text:SetPoint("RIGHT", row.frame, "RIGHT", (row.selected and movable) and -56 or -8, 0)
                    local shift = row.selected and movable
                    row.up:SetShown(shift)
                    row.down:SetShown(shift)
                    if shift then
                        local canUp, canDown = not locked and index > 1, not locked and index < #group.ids
                        row.up:SetEnabled(canUp)
                        row.up:SetAlpha(canUp and 1 or 0.35)
                        row.up:SetScript("OnClick", function()
                            Designer.Apply(function(d)
                                return d:Shift(id, -1)
                            end)
                        end)
                        row.down:SetEnabled(canDown)
                        row.down:SetAlpha(canDown and 1 or 0.35)
                        row.down:SetScript("OnClick", function()
                            Designer.Apply(function(d)
                                return d:Shift(id, 1)
                            end)
                        end)
                    end
                    paintRow(row)
                    y = y + ROW_H
                end
            end
        end
        y = y + 10
        self.addBar:Set({
            { label = L("+ Baustein", "+ Part"), width = LIST_W, enabled = not locked and draft ~= nil, run = function()
                Designer.OpenAddMenu(self, self.addBar.frame)
            end },
        })
        self.addBar.frame:ClearAllPoints()
        self.addBar.frame:SetPoint("TOPLEFT", self.frame, "TOPLEFT", 0, -y)
        self.addBar.frame:SetSize(LIST_W, Kit.BUTTON_H)
        y = y + Kit.BUTTON_H + 8
        -- a refused "Add" says why under the button, until the design or the draft changes
        local problem = self.problem
        if problem and draft and problem.draft == draft and problem.design == draft.design then
            local height = self.note:Set(NP.DesignWords.Problem(problem.key) or "", "danger", LIST_W)
            self.note.frame:ClearAllPoints()
            self.note.frame:SetPoint("TOPLEFT", self.frame, "TOPLEFT", 0, -y)
            self.note.frame:SetWidth(LIST_W)
            self.note.frame:Show()
            y = y + height + 8
        else
            self.problem = nil
            self.note.frame:Hide()
        end
        local canUndo = not locked and draft ~= nil and draft:CanUndo()
        local canRedo = not locked and draft ~= nil and draft:CanRedo()
        local inst = draft and selected and instOf(draft, selected)
        local canRemove = not locked and inst ~= nil and inst.kind ~= "health"
        self.bar:Set({
            { label = L("Rückgängig", "Undo"), width = 96, enabled = canUndo, run = Designer.Undo },
            { label = L("Wiederholen", "Redo"), width = 96, enabled = canRedo, run = Designer.Redo },
        })
        self.bar.frame:ClearAllPoints()
        self.bar.frame:SetPoint("TOPLEFT", self.frame, "TOPLEFT", 0, -y)
        self.bar.frame:SetSize(LIST_W, Kit.BUTTON_H)
        y = y + Kit.BUTTON_H + 8
        self.removeBar:Set({
            { label = L("Entfernen", "Remove"), width = 96, enabled = canRemove, run = function()
                local id = Designer.Selected()
                if id then
                    Designer.Apply(function(d)
                        return d:Remove(id)
                    end)
                end
            end },
        })
        self.removeBar.frame:ClearAllPoints()
        self.removeBar.frame:SetPoint("TOPLEFT", self.frame, "TOPLEFT", 0, -y)
        self.removeBar.frame:SetSize(LIST_W, Kit.BUTTON_H)
        y = y + Kit.BUTTON_H
        self.frame:SetHeight(y)
        return y
    end

    return parts
end
