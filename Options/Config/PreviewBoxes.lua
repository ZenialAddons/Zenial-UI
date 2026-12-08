local ADDON, ns = ...

local D = ns.D
local Config = ns.Config

-- A pool of drawn boxes for the preview strips of elements that cannot be shown for real (the buttons of the action bars are
-- protected). A box is a border colour with a fill one pixel inside it and, if wanted, a small mark in a corner. The textures
-- are created when a drawing first needs them and re-pointed by :Box; nothing runs per frame.
-- The client draws the textures of one layer and sublevel in no defined order, so border, fill and mark sit on sublevels of
-- their own.

local Boxes = {}
Boxes.__index = Boxes

function Config.NewBoxes(parent)
    return setmetatable({ parent = parent, pool = {}, used = 0 }, Boxes)
end

function Boxes:Begin()
    self.used = 0
end

local function texture(self, entry, name, sublevel)
    local t = entry[name]
    if not t then
        t = self.parent:CreateTexture(nil, "ARTWORK", nil, sublevel)
        entry[name] = t
    end
    return t
end

-- x, y from the top left of the parent; border, fill and mark are colour keys of the design (Design/Tokens.lua).
-- content (optional): { icon = texture id or path | nil, key = text | nil }. The icon fills the box inside its border; the key
-- text stands in the corner in place of the mark.
function Boxes:Box(x, y, w, h, border, fill, mark, content)
    local n = self.used + 1
    self.used = n
    local entry = self.pool[n]
    if not entry then
        entry = {}
        self.pool[n] = entry
    end
    local outer, inner = texture(self, entry, "outer", 1), texture(self, entry, "inner", 2)
    outer:ClearAllPoints()
    outer:SetPoint("TOPLEFT", self.parent, "TOPLEFT", x, -y)
    outer:SetSize(w, h)
    outer:SetColorTexture(D.color(border))
    outer:Show()
    inner:ClearAllPoints()
    inner:SetPoint("TOPLEFT", self.parent, "TOPLEFT", x + 1, -(y + 1))
    inner:SetSize(math.max(1, w - 2), math.max(1, h - 2))
    inner:SetColorTexture(D.color(fill))
    inner:Show()
    local icon = content and content.icon
    if icon then
        local t = texture(self, entry, "icon", 3)
        t:ClearAllPoints()
        t:SetPoint("TOPLEFT", self.parent, "TOPLEFT", x + 1, -(y + 1))
        t:SetSize(math.max(1, w - 2), math.max(1, h - 2))
        t:SetTexture(icon)
        t:Show()
    elseif entry.icon then
        entry.icon:Hide()
    end
    local text = content and content.key
    if text and text ~= "" then
        local fs = entry.text
        if not fs then
            fs = self.parent:CreateFontString(nil, "OVERLAY")
            D.font(fs, "strong", "tiny", "thin")
            entry.text = fs
        end
        fs:ClearAllPoints()
        fs:SetPoint("TOPRIGHT", self.parent, "TOPLEFT", x + w - 2, -(y + 2))
        fs:SetText(text)
        fs:Show()
        mark = nil
    elseif entry.text then
        entry.text:Hide()
    end
    if icon then
        mark = nil
    end
    if mark then
        local m = texture(self, entry, "mark", 3)
        local size = math.max(2, math.floor(math.min(w, h) / 6))
        m:ClearAllPoints()
        m:SetPoint("TOPLEFT", self.parent, "TOPLEFT", x + 3, -(y + 3))
        m:SetSize(size * 2, size)
        m:SetColorTexture(D.color(mark))
        m:Show()
    elseif entry.mark then
        entry.mark:Hide()
    end
end

-- Hides the boxes of an earlier drawing that are not used any more.
function Boxes:Finish()
    for i = self.used + 1, #self.pool do
        local entry = self.pool[i]
        entry.outer:Hide()
        entry.inner:Hide()
        if entry.mark then
            entry.mark:Hide()
        end
        if entry.icon then
            entry.icon:Hide()
        end
        if entry.text then
            entry.text:Hide()
        end
    end
end
