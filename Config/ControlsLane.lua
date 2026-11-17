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
local RESET_W = 18
local MARK = 8

-- Which settings --------------------------------------------------------------------------------------------------------

-- True for a plain setting of the profile with a path: no own get or set (values that live elsewhere), no reset of its
-- own, no reload, no action, no module switch, and a path the adjustments accept.
function Controls.CanAdjust(def)
    local memo = def.zuiAdjust
    if memo == nil then
        memo = def.path ~= nil and not def.get and not def.set and not def.reset and not def.isDefault and not def.reload
            and not def.module and def.type ~= "action" and def.type ~= "header" and def.type ~= "text"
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
    if tip and tip.SetOwner then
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

-- The tooltip of a locked row while a lane is chosen.
function Controls.RowTip(c)
    if c.laneLocked and not c.class.bare then
        if c.layoutBound then
            Controls.TipOn(c.frame, L("Die Größe gehört zum Layout. Jede Rolle und Situation hat ihr eigenes Layout.",
                "The size belongs to the layout. Every role and situation has its own layout."))
        else
            Controls.TipOn(c.frame, L("Gilt für alle Rollen und Situationen.", "Applies to all roles and situations."))
        end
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
        local wide = lane ~= nil and self.adjustable
        self.zone:SetWidth((self.class.inputWidth or 0) + RESET_W + 3 * PAD + (wide and STD_W or 0))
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
        local lit = link.hot == true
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
    D.register(link, function()
        if not Controls.suspended then
            paint()
        end
    end)
    function link:Set(text)
        link.text:SetText(text or "")
        f:SetWidth(math.max(24, (link.text:GetStringWidth() or 0) + 4))
    end
    paint()
    return link
end
