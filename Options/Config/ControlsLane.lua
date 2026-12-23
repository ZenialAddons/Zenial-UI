local ADDON, ns = ...

local D, DB, L = ns.D, ns.DB, ns.L
local Controls = ns.Controls
local Control = Controls.Control
local PAD = Controls.PAD

-- What a settings row shows about adjustments (single settings that differ per role or situation, Core/Adjust.lua):
--   a lane chosen in the window: a row with an adjustment has a gold frame, a diamond at the left and "Default: ..."
--   at the right; a setting that cannot differ is locked with a tooltip;
--   no lane: a row that some lane adjusts has a diamond (dimmed, strong while that lane is in force) whose tooltip
--   lists the lanes and their values.
-- The chosen lane itself is Controls.lane = { kind, key } (Config/WindowLane.lua), nil for the default.

local STD_W = 130 -- the room "Default: ..." takes at the right of the description
Controls.STD_W = STD_W
local MIN_LABEL = 100 -- the room the label keeps in a row with a link; "Default: ..." gives way first
Controls.MIN_LABEL = MIN_LABEL
Controls.MIN_CELL_LABEL = 80 -- the room the label keeps at least in a grid cell; a row with less takes the whole width
local RESET_W = 18
local MARK = 8

-- Which settings --------------------------------------------------------------------------------------------------------

-- True for a plain setting of the profile with a path: no own get or set (values that live elsewhere), no reset of its
-- own, no reload, no action, no module switch, and a path the adjustments accept.
function Controls.CanAdjust(def)
    local memo = def.zuiAdjust
    if memo == nil then
        memo = def.path ~= nil and not def.get and not def.set and not def.reset and not def.isDefault and not def.reload
            and not def.module and def.type ~= "action" and def.type ~= "header" and def.type ~= "text" and def.type ~= "links"
            and DB.Adjust.Allowed(def.path)
        def.zuiAdjust = memo
    end
    return memo
end

-- A value as the control of the definition shows it, nil where text makes no sense (colours).
function Controls.FormatValue(def, value)
    local cls = Controls.classes[def.type]
    if cls and cls.format then
        return cls.format({ def = def }, value)
    end
end

-- Names ----------------------------------------------------------------------------------------------------------------------

local function kit()
    return ns.Config and ns.Config.Kit
end

-- "Heiler", "Raid"
function Controls.LaneName(kind, key)
    local K = kit()
    if kind == "roles" then
        return K and K.RoleName(key) or key
    end
    return K and K.SituationName(key) or key
end

-- "Rolle Heiler", "Im Raid": for lists of lanes
function Controls.LanePhrase(kind, key)
    if kind == "roles" then
        return string.format(L("Rolle %s", "Role %s"), Controls.LaneName(kind, key))
    elseif key == "party" then
        return L("In der Gruppe", "In party")
    elseif key == "dungeon" then
        return L("Im Dungeon", "In dungeons")
    elseif key == "raid" then
        return L("Im Raid", "In raids")
    elseif key == "pvp" then
        return L("Im PvP", "In PvP")
    end
    return L("Solo", "Solo")
end

-- Tooltips ----------------------------------------------------------------------------------------------------------------------

function Controls.TipOn(owner, text)
    local tip = _G.GameTooltip
    if tip and tip.SetOwner and tip.SetText then
        tip:SetOwner(owner, "ANCHOR_RIGHT")
        tip:SetText(text, 1, 1, 1, 1, true)
        tip:Show()
        Controls.tipShown = true
    end
end

function Controls.TipOff()
    if Controls.tipShown then
        Controls.tipShown = false
        local tip = _G.GameTooltip
        if tip and tip.Hide then
            tip:Hide()
        end
    end
end

-- True when the label of the row does not fit its room and is cut.
local function labelCut(c)
    local label = c.label
    if label.IsTruncated then
        local ok, cut = pcall(label.IsTruncated, label)
        if ok and cut ~= nil then
            return cut == true
        end
    end
    if c.labelWrap then
        return false -- Config.Layout wraps a label only when both lines fit
    end
    local room, need = label:GetWidth(), label:GetStringWidth()
    return type(room) == "number" and type(need) == "number" and room > 0 and need > room + 0.5
end

-- The tooltip of a row: the label with its description (the description is not drawn under the label; a label that is cut
-- is whole here), then the note of a locked row while a lane is chosen.
function Controls.RowTip(c)
    if c.class.bare or not c.def then
        return
    end
    local lines = {}
    local desc = c.compact and Controls.Resolve(c.def.desc) or ""
    if desc ~= "" or labelCut(c) then
        lines[1] = Controls.Resolve(c.def.label)
        if desc ~= "" then
            lines[2] = desc
        end
    end
    if c.laneStdTip and not c.laneStd:IsShown() then
        lines[#lines + 1] = c.laneStdTip
    end
    if c.laneLocked then
        if c.layoutBound then
            lines[#lines + 1] = L("Die Größe gehört zum Layout. Jede Rolle und Situation hat ihr eigenes Layout.",
                "The size belongs to the layout. Every role and situation has its own layout.")
        else
            lines[#lines + 1] = L("Gilt für alle Rollen und Situationen.", "Applies to all roles and situations.")
        end
    end
    if #lines > 0 then
        Controls.TipOn(c.frame, table.concat(lines, "\n"))
    end
end

local function markTip(c)
    local path = c.def and c.def.path
    local list = path and DB.Adjust.Where(path)
    if not list then
        return
    end
    local lines = {}
    for i = 1, #list do
        local text = c.class.format and c.class.format(c, list[i].value)
        local phrase = Controls.LanePhrase(list[i].kind, list[i].key)
        lines[i] = text and (phrase .. ": " .. text) or phrase
    end
    Controls.TipOn(c.laneMark, table.concat(lines, "\n"))
end

-- Row -----------------------------------------------------------------------------------------------------------------------------

-- The parts of the marking, hidden until the row has something to say.
function Controls.BuildLane(c)
    local frame = c.frame
    local edge = {}
    for i = 1, 4 do
        local t = frame:CreateTexture(nil, "OVERLAY")
        t:Hide()
        edge[i] = t
    end
    edge[1]:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    edge[1]:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
    edge[2]:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
    edge[2]:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
    edge[3]:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    edge[3]:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
    edge[4]:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
    edge[4]:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
    c.laneEdge = edge
    local mark = CreateFrame("Frame", nil, frame)
    mark:SetSize(MARK + 2, MARK + 2)
    mark:SetPoint("LEFT", frame, "LEFT", 1, 0)
    mark:Hide()
    c.laneMark = mark
    c.laneMarkTex = mark:CreateTexture(nil, "OVERLAY")
    c.laneMarkTex:SetSize(MARK - 3, MARK - 3)
    c.laneMarkTex:SetPoint("CENTER", mark, "CENTER", 0, 0)
    if c.laneMarkTex.SetRotation then
        c.laneMarkTex:SetRotation(math.rad(45)) -- a square standing on its corner: the diamond
    end
    mark:SetScript("OnEnter", function()
        c.hl:Show()
        markTip(c)
    end)
    mark:SetScript("OnLeave", function()
        c.hl:Hide()
        Controls.TipOff()
    end)
    c.laneStd = Controls.Text(c, frame, "body", "tiny", "muted")
    c.laneStd:SetJustifyH("RIGHT")
    c.laneStd:SetWordWrap(false)
    c.laneStd:SetWidth(STD_W - 8)
    c.laneStd:SetPoint("RIGHT", frame, "RIGHT", -((c.class.inputWidth or 0) + RESET_W + 3 * PAD), 0)
    c.laneStd:Hide()
end

function Controls.PaintLane(c)
    local r, g, b = D.color("accent")
    local edge = c.laneEdge
    for i = 1, #edge do
        edge[i]:SetColorTexture(r, g, b, 0.9)
    end
    c.laneMarkTex:SetColorTexture(r, g, b, c.laneState == "std" and 0.5 or 1)
end

-- Whether "Default: ..." has room next to the link: the label keeps MIN_LABEL after the link, the note and the control zone with
-- the room of "Default: ...". Rows without a link, and a width that is not known yet, always have it. At the default window
-- width (a row 719 wide) a choice row has it, at the minimum width (559) it does not and the text is left out: the link
-- stays, the zone does not widen.
-- The answer is one for the whole page (Controls.linkRoom, set by Config.Layout from the row that has the least room), so the
-- links of a page stay in line.
-- The room the label of a row has in a cell of `width`: after the left margin, the control zone (with the parts around the row)
-- and the gap.
function Controls.LabelRoom(c, width)
    local left = PAD + (c.class.inputLeft and Controls.CHECK + Controls.CHECK_GAP or 0)
    return width - (left + Controls.RowZone(c) + 8)
end

-- Long labels ------------------------------------------------------------------------------------------------------------------
-- A label that does not fit its cell on one line wraps to a second line (the row keeps its height and its place in the grid);
-- when two lines are not enough or one word alone is too wide, the row takes the full width (Config.Layout). Measured with
-- the font and the text of the row itself, so the language and the font size of the theme count.

local LINE_GAP = D.space.xs -- the least room above and below a label of two lines in its row

local function textWidth(fs)
    local w = fs.GetUnboundedStringWidth and fs:GetUnboundedStringWidth() or fs:GetStringWidth()
    return type(w) == "number" and w or 0
end

-- The widths of the label of a row: the whole text, and for a break after word k the first line (first[k]) and the second
-- line (second[k]); the height of one line. Kept on the row until text or font change: a layout (also while the window is
-- dragged wider) measures nothing again. Measured on one line; the label shows its text and its wrap again afterwards.
local function measureLabel(c)
    local label = c.label
    local text = label:GetText() or ""
    local file, size = label:GetFont()
    local m = c.labelMeasure
    if m and m.text == text and m.size == size and m.file == file then
        return m
    end
    m = { text = text, size = size, file = file, first = {}, second = {} }
    local words = {}
    for word in string.gmatch(text, "%S+") do
        words[#words + 1] = word
    end
    if c.labelWrap then
        label:SetWordWrap(false)
    end
    m.words = #words
    m.full = textWidth(label)
    for k = 1, #words - 1 do
        label:SetText(table.concat(words, " ", 1, k))
        m.first[k] = textWidth(label)
        label:SetText(table.concat(words, " ", k + 1))
        m.second[k] = textWidth(label)
    end
    label:SetText(words[1] or text)
    local h = label:GetStringHeight()
    m.lineH = type(h) == "number" and h or 0
    label:SetText(text)
    if c.labelWrap then
        label:SetWordWrap(true)
    end
    c.labelMeasure = m
    return m
end

-- The room the label of a row has in a cell of `width`: as LabelRoom, less a note ("Needs a /reload"), the hint of a
-- layout item and "Default: ..." while a lane is chosen (ControlsLane: the zone widens by STD_W when it has room).
function Controls.LabelSpace(c, width)
    local room = Controls.LabelRoom(c, width)
    if not c.note then
        return room -- a kind without the parts of a setting row (Controls.LabelLines counts one line)
    end
    if Controls.lane and c.adjustable and room - STD_W >= MIN_LABEL then
        room = room - STD_W
    end
    local note = c.note:GetText()
    if note and note ~= "" then
        room = room - textWidth(c.note)
    end
    if c.hintOn then
        room = room - (8 + textWidth(c.hintText) + 4 + (c.hintLink.frame:GetWidth() or 0))
    end
    return room
end

-- The lines the label of a row needs in `room`: 1, 2 (the client fills the first line with as many words as fit, the rest
-- goes to the second), or nil when two lines are not enough, the first word alone is too wide, or two lines of this font do
-- not fit the height of the row with LINE_GAP above and below. Rows the grid does not size this way (no label, a description
-- line, a cell of a grid, a row with a link) count as one line.
function Controls.LabelLines(c, room)
    if c.class.bare or not c.label or not c.compact or c.cell or c.linkOn then
        return 1
    end
    local m = measureLabel(c)
    if m.full <= room then
        return 1
    end
    local k = 0
    for i = 1, m.words - 1 do
        if m.first[i] > room then
            break
        end
        k = i
    end
    if k > 0 and m.second[k] <= room and 2 * m.lineH + 2 * LINE_GAP <= (c.height or Controls.ROW_H) then
        return 2
    end
    return nil
end

-- Lets the label of a row wrap to a second line (Config.Layout) or keeps it on one line. Release turns it off again.
function Controls.SetLabelWrap(c, on)
    on = on == true
    if not c.label or (c.labelWrap == true) == on then
        return
    end
    c.labelWrap = on
    c.label:SetWordWrap(on)
end

function Controls.StdFits(c)
    if not c.linkOn then
        -- a row of a grid cell: the label keeps MIN_LABEL after the control zone and the room of "Default: ..."
        local width = c.width
        if type(width) ~= "number" or width < 200 then
            return true
        end
        return Controls.LabelRoom(c, width) - STD_W >= MIN_LABEL
    end
    if Controls.linkRoom ~= nil then
        return Controls.linkRoom
    end
    return Controls.RowFits(c)
end

function Controls.RowFits(c)
    local width = Controls.rowWidth
    if not c.linkOn or type(width) ~= "number" or width < 200 then
        return true
    end
    local left = PAD + (c.class.inputLeft and Controls.CHECK + Controls.CHECK_GAP or 0)
    local note = (c.note:GetText() or "") ~= "" and c.note:GetStringWidth() or 0
    local used = left + (Controls.linkZone or Controls.RowZone(c)) + STD_W + note + Controls.LINK_GAP
        + c.link.frame:GetWidth() + 8
    return width - used >= MIN_LABEL
end

-- Reads the state of the row again: lane chosen (a row with an adjustment is marked) or not (a row that some lane
-- adjusts carries the diamond).
function Control:UpdateLane()
    if not self.laneMark then
        return
    end
    local def, lane = self.def, Controls.lane
    local path = def and def.path
    local state, text
    if lane and self.adjustable then
        if DB.Adjust.Get(lane.kind, lane.key, path) ~= nil then
            state = "lane"
            local format = self.class.format
            text = format and format(self, DB.Base(path))
        end
    elseif not lane and path and DB.Adjust.Has(path) then
        state = DB.Adjust.IsActive(path) and "active" or "std"
    end
    local room = Controls.StdFits(self)
    -- "Default: ..." that has no room beside the control is a line of the tooltip of the row instead
    self.laneStdTip = not room and text and string.format(L("Standard: %s", "Default: %s"), text) or nil
    if not room then
        text = nil
    end
    if self.linkOn and (self.stdRoom ~= false) ~= room then
        self.stdRoom = room
        Controls.PlaceLabel(self) -- the link stands left of the room of "Default: ..."
    end
    self.laneState = state
    local edge = self.laneEdge
    local thick = ns.Pixel.px(1)
    for i = 1, 4 do
        if i <= 2 then
            edge[i]:SetHeight(thick)
        else
            edge[i]:SetWidth(thick)
        end
        edge[i]:SetShown(state == "lane")
    end
    self.laneMark:SetShown(state ~= nil)
    self.laneMark:EnableMouse(state == "std" or state == "active")
    if text then
        self.laneStd:SetText(string.format(L("Standard: %s", "Default: %s"), text))
        self.laneStd:Show()
    else
        self.laneStd:SetText("")
        self.laneStd:Hide()
    end
    if self.zone then
        local wide = lane ~= nil and self.adjustable and room
        if self.extraW ~= self.laneStdExtra then
            self.laneStdExtra = self.extraW -- the parts around the row (RowExtras.lua) push "Default: ..." to the left
            self.laneStd:SetPoint("RIGHT", self.frame, "RIGHT", -Controls.RowZone(self), 0)
        end
        self.zone:SetWidth(Controls.RowZone(self) + (wide and STD_W or 0))
    end
    Controls.PaintLane(self)
end

-- Text link ------------------------------------------------------------------------------------------------------------------------

-- A plain text button in dimmed gold with an underline while the mouse is over it or it has the focus:
-- link.frame, link:Set(text). `onClick(link)` runs on a left click.
function Controls.Link(parent, onClick)
    local f = CreateFrame("Button", nil, parent)
    f:SetHeight(22)
    f:RegisterForClicks("LeftButtonUp")
    local link = { frame = f }
    link.text = D.text(f, "strong", "small")
    link.text:SetJustifyH("LEFT")
    link.text:SetPoint("LEFT", f, "LEFT", 0, 0)
    link.text:SetWordWrap(false)
    link.mark = f:CreateTexture(nil, "OVERLAY")
    link.mark:SetHeight(1)
    link.mark:SetPoint("TOPLEFT", link.text, "BOTTOMLEFT", 0, -1)
    link.mark:SetPoint("TOPRIGHT", link.text, "BOTTOMRIGHT", 0, -1)
    local function paint()
        local r, g, b = D.color("accent")
        local lit = link.hot == true or link.focused == true
        link.text:SetTextColor(r, g, b, lit and 1 or 0.72)
        link.mark:SetColorTexture(r, g, b, 0.9)
        link.mark:SetShown(lit)
    end
    f:SetScript("OnEnter", function()
        link.hot = true
        paint()
    end)
    f:SetScript("OnLeave", function()
        link.hot = false
        paint()
    end)
    f:SetScript("OnClick", function()
        if onClick then
            onClick(link)
        end
    end)
    D.register(link, Controls.Deferred(link, function()
        paint()
    end))
    link.Paint = paint
    function link:Set(text)
        link.text:SetText(text or "")
        f:SetWidth(math.max(24, (link.text:GetStringWidth() or 0) + 4))
    end
    paint()
    return link
end

-- Opens what a link names, `{ page, path }`: the page and, with a path, that row (its card opens, the row is marked). A link row
-- (c.def.link) and a chip of a `links` row use it.
function Controls.OpenTarget(link)
    local Config = ns.Config
    if not (link and Config) then
        return
    end
    if link.path then
        local _, target = ns.Schema.Find(link.path)
        if target and target.page == link.page then
            Config.HighlightControl(link.page, target)
            return
        end
    end
    Config.Select(link.page)
end

-- The link of a row with `link = { page, path }`.
function Controls.OpenLink(c)
    Controls.OpenTarget(c.def and c.def.link)
end
