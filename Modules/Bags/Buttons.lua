local ADDON, ns = ...

local C, D, DB = ns.C, ns.D, ns.DB

-- Modules/Bags: the item buttons. Every button is Blizzard's ContainerFrameItemButtonTemplate and keeps one bag and one slot
-- for its whole life: SetBagID (Blizzard's own setter, which goes through the attribute "bagid" so the bag id does not taint
-- the use of an item) and SetID, both once, out of combat. Use, drag, split, tooltip and the "new" glow run through the
-- template's own scripts; this file sets no script, writes no field on a button and hooks exactly one thing: the OnEnter of
-- the template (a post-hook, made once per button out of combat, one shared function), which takes the "new" glow off the item
-- under the mouse. The "new" glow is the template's own (NewItemTexture with the quality atlas and its flash), as in the
-- client's bag window. Its own state (which button belongs to which slot) lives in the window's tables; the extras of a button
-- (item level text, "new" mark, the two dimmings) live in the side table `state`, keyed by the button, never on the button.
-- The extras are drawn on a plain child frame of the button (made out of combat with the button).
-- The state marks (issue #62) tell the states of a slot apart without colour and without motion, each in its own place: the
-- quality in the top right corner (one to four squares for uncommon to legendary, a bar for junk, nothing for common), a lock in
-- the middle for a locked item (besides the client's grey), a star in the bottom left corner for a new item (besides the
-- template's glow) and a frame around a search hit (besides the dimming of the others). The textures of a mark are made the
-- first time a slot needs it (plain textures on the child frame, also in combat) and only painted when the state changes.
-- In combat a button only gets texture, count, quality border, the locked grey, its cooldown, an alpha and the text and alpha
-- of its extras; no button is created, moved, re-parented, shown or hidden then.
ns.Bags = ns.Bags or {}
local Bags = ns.Bags
local Buttons = {}
ns.Bags.Buttons = Buttons

local C_Container = _G.C_Container
local C_Item = _G.C_Item
local C_NewItems = _G.C_NewItems
local plain = C.plain
local find, lower = string.find, string.lower
local max, min, floor = math.max, math.min, math.floor

Buttons.SIZE = 37      -- the template's own size (the default of the slot size)
Buttons.DIM = 0.3      -- alpha of a button the search does not match
Buttons.JUNK = 0.6     -- alpha of an item of poor quality (the stronger dimming of search and junk wins)
Buttons.FLAG = 0.45    -- alpha of the mark other ZENIAL addons set on an item (ZenialUI.RegisterItemMark)
Buttons.TEMPLATE = "ContainerFrameItemButtonTemplate"
Buttons.PREFIX = "ZenialUIBagsItem"
Buttons.showLevel = true
Buttons.markNew = true

local made = 0
local state = {}       -- button -> { ilvl = text, flag = texture, glow = bool, dim, junk, isNew, flagged, overlay, marks }
Buttons.state = state
local paintNew -- the star of a new item (State marks below; the mouse-over takes it)

-- Marks of other addons (ZENIAL Utility marks quest items no quest needs any more): id -> fn(bag, slot, itemID) -> true when
-- the item is marked. A failing function counts as "not marked".
local marks = {}
Buttons.marks = marks

local function flagged(bag, slot, itemID)
    if itemID == nil then
        return false
    end
    for _, fn in pairs(marks) do
        local ok, on = pcall(fn, bag, slot, itemID)
        if ok and on == true then
            return true
        end
    end
    return false
end

-- The size of an item button from the settings (out of combat only: Acquire and the layout).
function Buttons.Size()
    local limits = Bags.SLOT or { min = 30, max = 48 }
    local size = tonumber(DB.Get("modules.bags.slotSize")) or Buttons.SIZE
    return max(limits.min, min(limits.max, floor(size + 0.5)))
end

-- The two switches of the extras are read once per change, never in the update itself.
function Buttons.ReadSettings()
    Buttons.showLevel = DB.Get("modules.bags.showItemLevel") ~= false
    Buttons.markNew = DB.Get("modules.bags.markNew") ~= false
end

-- The template's own "new" glow: the glow of the item's quality and its flash, as the client's bag window shows it (on) or
-- hides it (off). Textures and animations only (combat-safe). The animation level "Aus" (ns.Perf.k.animLevel 0) keeps the glow
-- still: the glow shows the new item, the flash is motion only (issue #62, as #52 for the combat texts).
local function moving()
    local k = ns.Perf and ns.Perf.k
    return not k or k.animLevel == nil or k.animLevel > 0
end

local function newGlow(button, on, quality)
    local tex = button.NewItemTexture
    if not tex then
        return
    end
    local flash, glow = button.flashAnim, button.newitemglowAnim
    if on then
        local atlases = _G.NEW_ITEM_ATLAS_BY_QUALITY
        tex:SetAtlas(type(atlases) == "table" and quality ~= nil and atlases[quality] or "bags-glow-white")
        tex:Show()
        if flash and glow and not moving() then
            flash:Stop()
            glow:Stop()
        elseif flash and glow and not flash:IsPlaying() and not glow:IsPlaying() then
            flash:Play()
            glow:Play()
        end
    else
        tex:Hide()
        if flash then
            flash:Stop()
        end
        if glow then
            glow:Stop()
        end
    end
    if button.BattlepayItemTexture then
        button.BattlepayItemTexture:Hide()
    end
end

-- Where the mouse stood when the window last arranged its buttons: an OnEnter the client fires only because a button slid
-- under the resting mouse is no mouse-over (Buttons.Settled, called at the end of a layout).
local settledX, settledY

function Buttons.Settled()
    local get = _G.GetCursorPosition
    if type(get) == "function" then
        settledX, settledY = get()
    else
        settledX, settledY = nil, nil
    end
end

local function resting()
    local get = _G.GetCursorPosition
    if settledX == nil or type(get) ~= "function" then
        return false
    end
    local x, y = get()
    return x == settledX and y == settledY
end

-- Post-hook of the template's OnEnter: the item under the mouse is seen. It loses its glow at once; the window's "Neu" group
-- keeps it until the bags open the next time.
local function entered(self)
    local s = state[self]
    if s and s.isNew and not resting() then
        s.isNew, s.glow = false, false
        newGlow(self, false)
        paintNew(s, false)
        if C_NewItems and C_NewItems.RemoveNewItem then
            C_NewItems.RemoveNewItem(self:GetBagID(), self:GetID())
        end
    end
end

-- State marks ------------------------------------------------------------------------------------------------------------
-- Sizes in interface units: a square of the quality mark, the step between two squares, the gap to the corner of the slot.
Buttons.MARK = { pip = 5, step = 6, inset = 2, lock = 14, lockLift = 3, star = 12, ring = 2 }

-- The client's colours of the qualities (ITEM_QUALITY_COLORS), these where it has none.
local QUALITY_RGB = { [0] = { 0.62, 0.62, 0.62 }, [2] = { 0.12, 1, 0 }, [3] = { 0, 0.44, 0.87 }, [4] = { 0.64, 0.21, 0.93 },
    [5] = { 1, 0.5, 0 }, [6] = { 0.9, 0.8, 0.5 }, [7] = { 0, 0.8, 1 } }

local function qualityRGB(quality)
    local colors = _G.ITEM_QUALITY_COLORS
    local c = type(colors) == "table" and colors[quality] or nil
    if type(c) == "table" and type(c.r) == "number" then
        return c.r, c.g, c.b
    end
    c = QUALITY_RGB[quality] or QUALITY_RGB[5]
    return c[1], c[2], c[3]
end

-- How many squares the quality mark has: 1 uncommon, 2 rare, 3 epic, 4 legendary and above; 0 is the bar of junk; nil: no mark.
function Buttons.Pips(quality)
    if type(quality) ~= "number" or quality == 1 then
        return nil
    end
    local poor = _G.Enum and _G.Enum.ItemQuality and _G.Enum.ItemQuality.Poor or 0
    if quality <= poor then
        return 0
    end
    return min(4, quality - 1)
end

local function marksOf(s)
    local m = s.marks
    if not m then
        m = {}
        s.marks = m
    end
    return m
end

-- The quality mark: a dark tile in the top right corner with the squares (pip 1 top right, 2 top left, 3 bottom right, 4 bottom
-- left), so one to four read as different shapes; junk a bar across the top row.
local PIP_AT = { { 0, 0 }, { 1, 0 }, { 0, 1 }, { 1, 1 } }

local function qualityMark(s)
    local m = marksOf(s)
    if m.tile then
        return m
    end
    local K, overlay = Buttons.MARK, s.overlay
    m.tile = overlay:CreateTexture(nil, "OVERLAY")
    m.tile:SetColorTexture(0, 0, 0, 0.85)
    m.tile:SetPoint("TOPRIGHT", overlay, "TOPRIGHT", -K.inset, -K.inset)
    m.pips = {}
    for i = 1, 4 do
        local pip = overlay:CreateTexture(nil, "OVERLAY", nil, 1)
        pip:SetSize(K.pip, K.pip)
        pip:SetPoint("TOPRIGHT", m.tile, "TOPRIGHT", -1 - PIP_AT[i][1] * K.step, -1 - PIP_AT[i][2] * K.step)
        m.pips[i] = pip
    end
    m.bar = overlay:CreateTexture(nil, "OVERLAY", nil, 1)
    m.bar:SetSize(K.step + K.pip, K.pip)
    m.bar:SetPoint("TOPRIGHT", m.tile, "TOPRIGHT", -1, -1)
    return m
end

local function paintQuality(s, quality)
    local n = Buttons.Pips(quality)
    local m = s.marks
    if n == nil then
        if m and m.tile and m.quality ~= nil then
            m.quality = nil
            m.tile:Hide()
            m.bar:Hide()
            for i = 1, 4 do
                m.pips[i]:Hide()
            end
        end
        return
    end
    m = qualityMark(s)
    if m.quality == quality then
        return
    end
    m.quality = quality
    local K = Buttons.MARK
    local r, g, b = qualityRGB(quality)
    local wide = n == 0 or n >= 2
    m.tile:SetSize(wide and K.step + K.pip + 2 or K.pip + 2, n >= 3 and K.step + K.pip + 2 or K.pip + 2)
    m.tile:Show()
    m.bar:SetColorTexture(r, g, b, 1)
    m.bar:SetShown(n == 0)
    for i = 1, 4 do
        local pip = m.pips[i]
        pip:SetColorTexture(r, g, b, 1)
        pip:SetShown(i <= n)
    end
end

-- A locked item (picked up, in a trade): a lock on a dark field in the middle of the slot, a little above the count.
local function paintLock(s, locked)
    local m = s.marks
    if not locked and not (m and m.lock) then
        return
    end
    m = marksOf(s)
    if not m.lock then
        local K, overlay = Buttons.MARK, s.overlay
        m.lockBack = overlay:CreateTexture(nil, "OVERLAY", nil, 2)
        m.lockBack:SetColorTexture(0, 0, 0, 0.6)
        m.lockBack:SetSize(K.lock + 4, K.lock + 4)
        m.lockBack:SetPoint("CENTER", overlay, "CENTER", 0, K.lockLift) -- a little up: the count of a stack stays free
        m.lock = overlay:CreateTexture(nil, "OVERLAY", nil, 3)
        D.setIcon(m.lock, "lock")
        m.lock:SetSize(K.lock, K.lock)
        m.lock:SetPoint("CENTER", m.lockBack, "CENTER", 0, 0)
        m.lock:SetVertexColor(D.color("text"))
    end
    if m.locked ~= locked then
        m.locked = locked
        m.lock:SetShown(locked)
        m.lockBack:SetShown(locked)
    end
end

-- A new item: a star in the bottom left corner (with a dark copy under it for any icon), besides the template's glow.
function paintNew(s, on)
    local m = s.marks
    if not on and not (m and m.star) then
        return
    end
    m = marksOf(s)
    if not m.star then
        local K, overlay = Buttons.MARK, s.overlay
        m.starBack = overlay:CreateTexture(nil, "OVERLAY", nil, 2)
        D.setMicroIcon(m.starBack, "star")
        m.starBack:SetSize(K.star + 4, K.star + 4)
        m.starBack:SetPoint("CENTER", overlay, "BOTTOMLEFT", K.inset + K.star / 2, K.inset + K.star / 2)
        m.starBack:SetVertexColor(0, 0, 0, 0.9)
        m.star = overlay:CreateTexture(nil, "OVERLAY", nil, 3)
        D.setMicroIcon(m.star, "star")
        m.star:SetSize(K.star, K.star)
        m.star:SetPoint("CENTER", m.starBack, "CENTER", 0, 0)
        m.star:SetVertexColor(D.color("accent"))
    end
    if m.new ~= on then
        m.new = on
        m.star:SetShown(on)
        m.starBack:SetShown(on)
    end
end

-- A search hit: a frame in the accent colour around the slot (outside the quality edge of the client).
local RING = { { "TOPLEFT", "TOPRIGHT", -1, 1, 1, 1 }, { "BOTTOMLEFT", "BOTTOMRIGHT", -1, -1, 1, -1 },
    { "TOPLEFT", "BOTTOMLEFT", -1, 1, -1, -1 }, { "TOPRIGHT", "BOTTOMRIGHT", 1, 1, 1, -1 } }

local function paintHit(s, hit)
    local m = s.marks
    if not hit and not (m and m.ring) then
        return
    end
    m = marksOf(s)
    if not m.ring then
        local w, overlay = Buttons.MARK.ring, s.overlay
        m.ring = {}
        for i = 1, 4 do
            local e, t = RING[i], overlay:CreateTexture(nil, "OVERLAY", nil, 4)
            t:SetColorTexture(D.color("accent"))
            t:SetPoint(e[1], overlay, e[1], e[3] * w, e[4] * w)
            t:SetPoint(e[2], overlay, e[2], e[5] * w, e[6] * w)
            if i <= 2 then
                t:SetHeight(w)
            else
                t:SetWidth(w)
            end
            m.ring[i] = t
        end
    end
    if m.hit ~= hit then
        m.hit = hit
        for i = 1, 4 do
            m.ring[i]:SetShown(hit)
        end
    end
end

-- The colours of the marks that follow the palette (accent, text), after a palette change.
local function repaintMarks(s)
    local m = s.marks
    if not m then
        return
    end
    if m.lock then
        m.lock:SetVertexColor(D.color("text"))
    end
    if m.star then
        m.star:SetVertexColor(D.color("accent"))
    end
    if m.ring then
        for i = 1, 4 do
            m.ring[i]:SetColorTexture(D.color("accent"))
        end
    end
end

-- The plain frame over a button with the item level text and the mark of other addons (out of combat, with the button).
local function extras(button)
    local overlay, ilvl = D.itemLevel(button)
    -- the mark of another addon: a red fill over the icon, under the item level and the "new" mark
    local flag = overlay:CreateTexture(nil, "ARTWORK")
    flag:SetAllPoints(overlay)
    flag:SetColorTexture(D.color("danger"))
    flag:SetAlpha(0)
    local s = { ilvl = ilvl, flag = flag, glow = false, dim = false, junk = false, isNew = false, flagged = false,
        overlay = overlay }
    D.register(overlay, function()
        flag:SetColorTexture(D.color("danger"))
        repaintMarks(s)
    end)
    state[button] = s
    button:HookScript("OnEnter", entered)
end

-- The button of a slot in a window's pool; made out of combat when it is missing, nil in combat in that case (the pool grows
-- after the fight). A new button is hidden until the layout places it.
function Buttons.Acquire(win, bag, slot)
    local byBag = win.pool[bag]
    local button = byBag and byBag[slot]
    if button or C.inCombat() then
        return button
    end
    if not byBag then
        byBag = {}
        win.pool[bag] = byBag
    end
    made = made + 1
    -- a name: the template names some of its regions after the button ($parent...)
    button = CreateFrame("ItemButton", Buttons.PREFIX .. made, win.content, Buttons.TEMPLATE)
    button:SetBagID(bag)
    button:SetID(slot)
    local size = Buttons.Size()
    button:SetSize(size, size)
    button:Hide()
    extras(button)
    byBag[slot] = button
    win.buttons[#win.buttons + 1] = button
    return button
end

local function paintAlpha(button, s)
    local alpha = s.dim and Buttons.DIM or 1
    if s.junk and Buttons.JUNK < alpha then
        alpha = Buttons.JUNK
    end
    button:SetAlpha(alpha)
end

-- The extras of one slot: item level text, "new" mark, junk dimming, the marks of quality, lock and "new". Text, alpha and
-- plain textures of the child frame only (combat-safe).
function Buttons.Extras(button, bag, slot, itemID, link, quality, locked)
    local s = state[button]
    if not s then
        return
    end
    local level = Buttons.showLevel and C.ItemLevelOf(itemID, link) or nil
    s.ilvl:SetText(level and tostring(level) or "")
    s.isNew = itemID ~= nil and C_NewItems ~= nil and C_NewItems.IsNewItem ~= nil and C_NewItems.IsNewItem(bag, slot) == true
    s.glow = s.isNew and Buttons.markNew
    newGlow(button, s.glow, quality)
    paintNew(s, s.glow)
    paintQuality(s, itemID ~= nil and quality or nil)
    paintLock(s, itemID ~= nil and locked == true)
    s.flagged = flagged(bag, slot, itemID)
    s.flag:SetAlpha(s.flagged and Buttons.FLAG or 0)
    local poor = _G.Enum and _G.Enum.ItemQuality and _G.Enum.ItemQuality.Poor
    s.junk = itemID ~= nil and poor ~= nil and quality == poor
    paintAlpha(button, s)
end

-- What the client's own bag window does for one slot (ContainerFrameMixin:UpdateItems), limited to what the window shows:
-- texture, quality border, count, locked grey, cooldown, plus the extras. Combat-safe: visual calls only, no table of its own.
function Buttons.Update(button)
    local bag, slot = button:GetBagID(), button:GetID()
    local info = C_Container.GetContainerItemInfo(bag, slot)
    local texture, count, locked, quality, link, bound, readable, itemID
    if info then
        texture = plain(info.iconFileID)
        count = plain(info.stackCount)
        locked = plain(info.isLocked)
        quality = plain(info.quality)
        link = plain(info.hyperlink)
        bound = plain(info.isBound)
        readable = plain(info.isReadable)
        itemID = plain(info.itemID)
    end
    local clear = _G.ClearItemButtonOverlay
    if clear then
        clear(button)
    end
    button:SetHasItem(texture)
    if button.SetItemButtonTexture then
        button:SetItemButtonTexture(texture)
    else
        _G.SetItemButtonTexture(button, texture)
    end
    _G.SetItemButtonQuality(button, quality, link, false, bound)
    _G.SetItemButtonCount(button, count)
    _G.SetItemButtonDesaturated(button, locked)
    Buttons.Extras(button, bag, slot, itemID, link, quality, locked)
    -- the template's cheap updates, where this client has them: context match (grey-out for an open trade window and so
    -- on), readable (the cursor over a letter), the tooltip of the hovered slot follows its new contents
    if button.UpdateItemContextMatching then
        button:UpdateItemContextMatching()
    end
    button:UpdateCooldown(texture)
    if button.SetReadable then
        button:SetReadable(readable)
    end
    local tip = _G.GameTooltip
    if button.CheckUpdateTooltip and tip and tip.GetOwner then
        button:CheckUpdateTooltip(tip:GetOwner())
    end
end

-- The marks of other addons changed: the shown windows draw their buttons again (a hidden window does it when it opens).
function Buttons.RefreshMarks()
    local wins = { Bags.win, Bags.bank }
    for i = 1, 2 do
        local win = wins[i]
        if win and win:IsShown() then
            win:UpdateItems()
        end
    end
end

-- Public: other ZENIAL addons mark items in the bag and bank windows. fn(bag, slot, itemID) returns true for a marked item; nil
-- removes the mark of that id.
local api = _G.ZenialUI
if type(api) == "table" then
    function api.RegisterItemMark(id, fn)
        if type(id) ~= "string" or (fn ~= nil and type(fn) ~= "function") then
            return false
        end
        marks[id] = fn
        Buttons.RefreshMarks()
        return true
    end

    function api.RefreshItemMarks()
        Buttons.RefreshMarks()
    end
end

-- Only the cooldown (BAG_UPDATE_COOLDOWN).
function Buttons.Cooldown(button)
    button:UpdateCooldown(button:HasItem())
end

-- Lower case without umlauts (ns.Names.Fold, also used by the settings search), so "öl" finds "Ölfläschchen".
function Buttons.Fold(text)
    if ns.Names and ns.Names.Fold then
        return ns.Names.Fold(text)
    end
    return string.lower(text)
end

-- Whether the item of the slot has a name that contains needle (folded by Buttons.Fold, not empty). Compares the client's
-- item name only; an empty slot or an item whose name is not known yet does not match.
function Buttons.Matches(button, needle)
    local getID = C_Container.GetContainerItemID
    local id = getID and plain(getID(button:GetBagID(), button:GetID()))
    if id == nil or not (C_Item and C_Item.GetItemNameByID) then
        return false
    end
    local name = plain(C_Item.GetItemNameByID(id))
    if type(name) ~= "string" then
        return false
    end
    return find(Buttons.Fold(name), needle, 1, true) ~= nil
end

-- Dims a button the search does not match (alpha only, combat-safe); an item of poor quality stays a little dimmed, the
-- stronger of the two wins. hit: the item matches a search (the frame around the slot).
function Buttons.Dim(button, dim, hit)
    local s = state[button]
    if not s then
        button:SetAlpha(dim and Buttons.DIM or 1)
        return
    end
    s.dim = dim == true
    paintAlpha(button, s)
    paintHit(s, hit == true)
end

-- The search on one button: dimmed when a search does not match it, framed when it does; no search: neither. One name
-- comparison per button, as before the frame.
function Buttons.Search(button, needle)
    local hit = needle ~= nil and Buttons.Matches(button, needle)
    Buttons.Dim(button, needle ~= nil and not hit, hit)
end

