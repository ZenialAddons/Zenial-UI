local ADDON, ns = ...

local L, D = ns.L, ns.D
local DM = ns.DM

-- Two small popups of the damage meter in the ZENIAL UI design: the list picker under or over a window head button (type and
-- fight choice) and the ask box (the instance reset question). One shared frame each. The design restyles both through
-- D.panel / FamilyTrack and the row paint below; the real Options controls are not used here (that addon loads on demand).
local Popups = {}
DM.Popups = Popups

local ROW_H, SEP_H, MIN_W, PAD = 18, 8, 160, 4
local ASK_W = 320

local function paintRow(row)
    local active = row.active == true
    row.label:SetTextColor(D.color(active and "accent" or "text"))
    row.right:SetTextColor(D.color(active and "accent" or "muted"))
end

local function paintSeparator(sep)
    local r, g, b = D.color("muted")
    sep.line:SetColorTexture(r, g, b, 0.35)
end

local function makeRow(list)
    local row = CreateFrame("Button", nil, list)
    row:SetHeight(ROW_H)
    row:RegisterForClicks("LeftButtonUp")
    row.hover = row:CreateTexture(nil, "HIGHLIGHT")
    row.hover:SetAllPoints(row)
    row.hover:SetColorTexture(1, 1, 1, 0.08)
    row.label = D.text(row, "body", "small")
    row.label:SetPoint("LEFT", row, "LEFT", 6, 0)
    row.label:SetJustifyH("LEFT")
    row.label:SetWordWrap(false)
    row.right = D.text(row, "body", "small")
    row.right:SetPoint("RIGHT", row, "RIGHT", -6, 0)
    row.right:SetJustifyH("RIGHT")
    row.right:SetWordWrap(false)
    row.label:SetPoint("RIGHT", row.right, "LEFT", -6, 0)
    row:SetScript("OnClick", function(self)
        local pick = Popups.onPick
        local value = self.value
        Popups.Close()
        if pick then pick(value) end
    end)
    D.register(row, paintRow)
    return row
end

local function makeSeparator(list)
    local sep = CreateFrame("Frame", nil, list)
    sep:SetHeight(SEP_H)
    sep:EnableMouse(false)
    sep.line = sep:CreateTexture(nil, "ARTWORK")
    sep.line:SetHeight(1)
    sep.line:SetPoint("LEFT", sep, "LEFT", 4, 0)
    sep.line:SetPoint("RIGHT", sep, "RIGHT", -4, 0)
    D.register(sep, paintSeparator)
    return sep
end

local function build()
    if Popups.list then return end
    local catcher = CreateFrame("Button", nil, _G.UIParent)
    catcher:SetAllPoints(_G.UIParent)
    catcher:SetFrameStrata("DIALOG")
    catcher:SetFrameLevel(1)
    catcher:RegisterForClicks("AnyUp")
    catcher:Hide()
    catcher:SetScript("OnClick", function() Popups.Close() end)
    Popups.catcher = catcher

    local list = CreateFrame("Frame", "ZenialUIDMPickList", _G.UIParent)
    list:SetFrameStrata("DIALOG")
    list:SetFrameLevel(10)
    list:SetToplevel(true)
    list:EnableMouse(true)
    list:Hide()
    D.panel(list, { surface = "raised" })
    ns.Kit.FamilyTrack(list, { compact = true })
    list.rows, list.seps = {}, {}
    list:SetScript("OnHide", function()
        catcher:Hide()
        Popups.onPick = nil
    end)
    -- ESC closes the list like the game's own windows.
    if type(_G.UISpecialFrames) == "table" then _G.UISpecialFrames[#_G.UISpecialFrames + 1] = "ZenialUIDMPickList" end
    Popups.list = list
end

-- items: { value, label, right, active } or "-" for a separator. The list opens below the anchor, above it when the anchor
-- sits in the lower 40 % of the screen.
function Popups.Pick(anchor, items, onPick)
    build()
    local list = Popups.list
    Popups.onPick = onPick
    local y, usedRows, usedSeps = PAD, 0, 0
    for _, item in ipairs(items or {}) do
        local frame
        if item == "-" then
            usedSeps = usedSeps + 1
            frame = list.seps[usedSeps] or makeSeparator(list)
            list.seps[usedSeps] = frame
            frame:SetHeight(SEP_H)
        else
            usedRows = usedRows + 1
            frame = list.rows[usedRows] or makeRow(list)
            list.rows[usedRows] = frame
            frame.value, frame.active = item.value, item.active == true
            frame.label:SetText(item.label or "")
            frame.right:SetText(item.right or "")
            paintRow(frame)
        end
        frame:ClearAllPoints()
        frame:SetPoint("TOPLEFT", list, "TOPLEFT", PAD, -y)
        frame:SetPoint("TOPRIGHT", list, "TOPRIGHT", -PAD, -y)
        frame:Show()
        y = y + (item == "-" and SEP_H or ROW_H)
    end
    for i = usedRows + 1, #list.rows do list.rows[i]:Hide() end
    for i = usedSeps + 1, #list.seps do list.seps[i]:Hide() end
    -- the anchor sits in a holder whose scale can differ from UIParent: everything is converted to UIParent units
    local ratio = 1
    if anchor and anchor.GetEffectiveScale and _G.UIParent.GetEffectiveScale then
        local own, root = anchor:GetEffectiveScale(), _G.UIParent:GetEffectiveScale()
        if own and root and root > 0 then ratio = own / root end
    end
    local width = MIN_W
    if anchor and anchor.GetWidth then width = math.max(MIN_W, (anchor:GetWidth() or 0) * ratio) end
    list:SetSize(width, y + PAD)
    list:ClearAllPoints()
    local bottom, screen = anchor and anchor.GetBottom and anchor:GetBottom(), _G.UIParent:GetHeight()
    if bottom then bottom = bottom * ratio end
    if bottom and screen and bottom < screen * 0.4 then
        list:SetPoint("BOTTOMLEFT", anchor, "TOPLEFT", 0, 2)
    else
        list:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -2)
    end
    Popups.catcher:Show()
    list:Show()
end

function Popups.IsOpen()
    return Popups.list ~= nil and Popups.list:IsShown() == true
end

function Popups.Close()
    if Popups.list then Popups.list:Hide() end
    if Popups.catcher then Popups.catcher:Hide() end
end

-- Ask box ----------------------------------------------------------------------------------------------------------------

local function buildAsk()
    if Popups.ask then return end
    local f = CreateFrame("Frame", "ZenialUIDMAsk", _G.UIParent)
    f:SetSize(ASK_W, 100)
    f:SetFrameStrata("DIALOG")
    f:SetFrameLevel(20)
    f:SetToplevel(true)
    f:EnableMouse(true)
    f:SetPoint("CENTER", _G.UIParent, "CENTER", 0, 0)
    f:Hide()
    D.panel(f)
    ns.Kit.FamilyTrack(f, {})
    f.text = D.text(f, "body", "normal")
    f.text:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -16)
    f.text:SetPoint("TOPRIGHT", f, "TOPRIGHT", -16, -16)
    f.text:SetJustifyH("LEFT")
    f.text:SetWordWrap(true)
    local Kit = ns.Config.Kit
    f.yes = Kit.Button(f)
    f.yes.frame:SetPoint("BOTTOMRIGHT", f, "BOTTOM", -4, 14)
    f.no = Kit.Button(f)
    f.no.frame:SetPoint("BOTTOMLEFT", f, "BOTTOM", 4, 14)
    if type(_G.UISpecialFrames) == "table" then _G.UISpecialFrames[#_G.UISpecialFrames + 1] = "ZenialUIDMAsk" end
    Popups.ask = f
end

function Popups.Ask(text, yesLabel, noLabel, onYes)
    buildAsk()
    local f = Popups.ask
    f.text:SetText(text or "")
    local lines = f.text:GetStringHeight() or 0
    f:SetHeight(math.max(100, 16 + lines + 16 + 28 + 14))
    f.yes:Configure({ label = yesLabel or L("Ja", "Yes"), primary = true, width = 120, run = function()
        f:Hide()
        if onYes then onYes() end
    end })
    f.no:Configure({ label = noLabel or L("Nein", "No"), width = 120, run = function() f:Hide() end })
    f:Show()
end
