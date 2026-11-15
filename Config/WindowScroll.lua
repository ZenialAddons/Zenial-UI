local ADDON, ns = ...

local D = ns.D

-- Shared building blocks of the settings window: the namespace table, an icon button and a scroll area with
-- a slim own-drawn bar. Nothing here creates a frame before the window is opened.
local Config = { custom = {}, stats = { setting = 0, profile = 0, combat = 0 } }
ns.Config = Config

local max, min = math.max, math.min

local WHEEL_STEP = 56
local BAR_W = 4

function Config.IconButton(parent, iconName, size)
    local btn = CreateFrame("Button", nil, parent)
    btn:SetSize(size, size)
    btn.bg = btn:CreateTexture(nil, "BACKGROUND")
    btn.bg:SetAllPoints(btn)
    btn.bg:Hide()
    btn.icon = btn:CreateTexture(nil, "OVERLAY")
    D.setIcon(btn.icon, iconName)
    btn.icon:SetSize(size - 12, size - 12)
    btn.icon:SetPoint("CENTER", btn, "CENTER", 0, 0)
    local function paint(hot)
        btn.icon:SetVertexColor(D.color(hot and "text" or "muted"))
        btn.bg:SetColorTexture(D.color("raised"))
        btn.bg:SetShown(hot)
    end
    btn:SetScript("OnEnter", function()
        paint(true)
    end)
    btn:SetScript("OnLeave", function()
        paint(false)
    end)
    btn.paint = paint
    paint(false)
    D.register(btn, function()
        paint(false)
    end)
    return btn
end

-- Scroll area ---------------------------------------------------------------------------------------------------

local Scroll = {}
Scroll.__index = Scroll

-- Returns an object with `frame` (the clipping scroll frame), `child` (put the rows here) and the bar.
function Config.NewScroll(parent)
    local s = setmetatable({ content = 0, offset = 0 }, Scroll)
    local frame = CreateFrame("ScrollFrame", nil, parent)
    frame:SetClipsChildren(true)
    frame:EnableMouseWheel(true)
    local child = CreateFrame("Frame", nil, frame)
    child:SetSize(1, 1)
    frame:SetScrollChild(child)
    s.frame, s.child = frame, child
    local bar = CreateFrame("Frame", nil, frame)
    bar:SetWidth(BAR_W + 6)
    bar:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, -4)
    bar:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 4)
    bar:SetFrameLevel(frame:GetFrameLevel() + 5)
    bar:Hide()
    local thumb = CreateFrame("Button", nil, bar)
    thumb:SetWidth(BAR_W + 6)
    thumb.tex = thumb:CreateTexture(nil, "OVERLAY")
    thumb.tex:SetPoint("TOP", thumb, "TOP", 0, 0)
    thumb.tex:SetPoint("BOTTOM", thumb, "BOTTOM", 0, 0)
    thumb.tex:SetWidth(BAR_W)
    s.bar, s.thumb = bar, thumb
    frame:SetScript("OnSizeChanged", function(_, width)
        child:SetWidth(max(1, width))
        s:Update()
    end)
    frame:SetScript("OnMouseWheel", function(_, delta)
        s:SetScroll(s.offset - delta * WHEEL_STEP)
    end)
    thumb:SetScript("OnMouseDown", function()
        local _, y = GetCursorPosition()
        s.dragY, s.dragFrom = y / thumb:GetEffectiveScale(), s.offset
        s.dragging = true
        s:Paint()
        thumb:SetScript("OnUpdate", function()
            if IsMouseButtonDown and not IsMouseButtonDown("LeftButton") then
                s:EndDrag()
                return
            end
            local _, cy = GetCursorPosition()
            local travel = s:Travel()
            if travel > 0 then
                local dy = s.dragY - cy / thumb:GetEffectiveScale()
                s:SetScroll(s.dragFrom + dy / travel * s:Range())
            end
        end)
    end)
    thumb:SetScript("OnMouseUp", function()
        s:EndDrag()
    end)
    thumb:SetScript("OnEnter", function()
        s.hot = true
        s:Paint()
    end)
    thumb:SetScript("OnLeave", function()
        s.hot = false
        s:Paint()
    end)
    D.register(s, function()
        s:Paint()
    end)
    s:Paint()
    return s
end

function Scroll:EndDrag()
    if self.dragging then
        self.dragging = false
        self.thumb:SetScript("OnUpdate", nil)
        self:Paint()
    end
end

function Scroll:Paint()
    local key = (self.dragging or self.hot) and "accent" or "lineStrong"
    self.thumb.tex:SetColorTexture(D.color(key))
end

function Scroll:Range()
    return max(0, self.content - self.frame:GetHeight())
end

-- Free thumb travel in root units.
function Scroll:Travel()
    return max(0, self.bar:GetHeight() - self.thumb:GetHeight())
end

-- The child is as wide as the scroll frame whenever its height changes (before OnSizeChanged has run, rows
-- anchored to the child would be 1 wide), and the client is told about the new child rectangle.
function Scroll:SetContentHeight(h)
    self.content = h
    local frame = self.frame
    self.child:SetHeight(max(1, h))
    local width = frame:GetWidth()
    if type(width) == "number" and width > 1 then
        self.child:SetWidth(width)
    end
    if frame.UpdateScrollChildRect then
        frame:UpdateScrollChildRect()
    end
    frame:SetVerticalScroll(self.offset)
    self:Update()
end

function Scroll:SetScroll(y)
    y = max(0, min(self:Range(), y))
    self.offset = y
    self.frame:SetVerticalScroll(y)
    self:Update()
end

function Scroll:GetScroll()
    return self.offset
end

-- The bar shows only when there is something to scroll.
function Scroll:Update()
    local range = self:Range()
    if self.offset > range then
        self.offset = range
        self.frame:SetVerticalScroll(range)
    end
    if range <= 0 then
        self.bar:Hide()
        return
    end
    local view = self.frame:GetHeight()
    local track = self.bar:GetHeight()
    local size = max(28, track * view / self.content)
    self.thumb:SetHeight(size)
    self.thumb:ClearAllPoints()
    self.thumb:SetPoint("TOPRIGHT", self.bar, "TOPRIGHT", 0, -(track - size) * self.offset / range)
    self.bar:Show()
end

-- Measurement ---------------------------------------------------------------------------------------------------------
-- TEMPORARY: until the cause of the pages that open empty is confirmed in the game. A page takes one snapshot when
-- it is shown and one on the next frame; when they differ, or the first row is still not at the top, both are kept
-- in ZenialUIDB.probe.ui (20 records at most).

local MEASURE_KEYS = { "fw", "fh", "cw", "ch", "vs", "vr", "top" }
local MAX_RECORDS = 20

local function call(object, name)
    local fn = object and object[name]
    if type(fn) ~= "function" then
        return nil
    end
    local value = fn(object)
    return type(value) == "number" and value or nil
end

-- Scroll frame size, child size, scroll position and range, and the distance from the top of the scroll frame to
-- the top of `firstFrame` (the first shown row). Never raises.
function Config.MeasureScroll(scroll, pageId, firstFrame)
    local ok, snap = pcall(function()
        local frame, child = scroll.frame, scroll.child
        local snap = { id = pageId, fw = call(frame, "GetWidth"), fh = call(frame, "GetHeight"),
            cw = call(child, "GetWidth"), ch = call(child, "GetHeight"), vs = call(frame, "GetVerticalScroll"),
            vr = call(frame, "GetVerticalScrollRange") }
        local top, rowTop = call(frame, "GetTop"), call(firstFrame, "GetTop")
        snap.top = top and rowTop and top - rowTop or nil
        return snap
    end)
    return ok and snap or nil
end

local function differs(a, b)
    for i = 1, #MEASURE_KEYS do
        local key = MEASURE_KEYS[i]
        local x, y = a[key], b[key]
        if (x == nil) ~= (y == nil) or (x and math.abs(x - y) > 0.5) then
            return true
        end
    end
    return false
end

-- An unscrolled page whose first row does not sit at the top of the scroll area (rows start 6 below it).
local function displaced(snap)
    return (snap.vs or 0) == 0 and snap.top ~= nil and (snap.top > 40 or snap.top < -1)
end

function Config.RecordScrollPasses(first, second)
    pcall(function()
        local db = ZenialUIDB
        if type(db) ~= "table" or not first or not second or not (differs(first, second) or displaced(second)) then
            return
        end
        if type(db.probe) ~= "table" then
            db.probe = {}
        end
        local list = db.probe.ui
        if type(list) ~= "table" then
            list = {}
            db.probe.ui = list
        end
        list[#list + 1] = { first = first, second = second }
        while #list > MAX_RECORDS do
            table.remove(list, 1)
        end
    end)
end
