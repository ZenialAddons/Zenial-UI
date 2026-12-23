local ADDON, ns = ...

local C, D, Pixel, AB = ns.C, ns.D, ns.Pixel, ns.AB

local px = Pixel.px

-- One button: a secure CheckButton (never ActionBarButtonTemplate, which would join the Blizzard paging code) with
-- own regions and child frames for everything that is drawn. The secure parts never change in combat; every
-- visual change goes to non-protected children and regions only.

AB.slotMap = {}   -- slot -> array of linked buttons
AB.spellMap = {}  -- spell id -> array of linked buttons
AB.rangeRefs = {} -- slot -> number of linked buttons that asked for the range check

local slotMap, spellMap, rangeRefs = AB.slotMap, AB.spellMap, AB.rangeRefs

local function removeFrom(list, item)
    for i = 1, #list do
        if list[i] == item then
            table.remove(list, i)
            return
        end
    end
end

local function addTo(map, key, item)
    local list = map[key]
    if not list then
        list = {}
        map[key] = list
    end
    list[#list + 1] = item
end

local function dropFrom(map, key, item)
    local list = map[key]
    if list then
        removeFrom(list, item)
        if #list == 0 then
            map[key] = nil
        end
    end
end

AB.addTo, AB.dropFrom = addTo, dropFrom

-- Slots and links ---------------------------------------------------------------------------------------------------

-- Range events only come for slots that asked for them (C_ActionBar.EnableActionRangeCheck, payload of
-- ACTION_RANGE_CHECK_UPDATE). Several buttons may share a slot, so the request is reference counted.
local function wantsRange()
    local shared = AB.Shared()
    return shared ~= nil and shared.rangeTint == true
end

function AB.AcquireRange(b)
    local slot = b.slot
    if not slot or b.zuiRangeSlot or not wantsRange() then
        return
    end
    b.zuiRangeSlot = slot
    local n = (rangeRefs[slot] or 0) + 1
    rangeRefs[slot] = n
    if n == 1 then
        C.guard("actionbars.range.enable", C_ActionBar.EnableActionRangeCheck, slot, true)
    end
end

function AB.ReleaseRange(b)
    local slot = b.zuiRangeSlot
    if not slot then
        return
    end
    b.zuiRangeSlot = nil
    local n = (rangeRefs[slot] or 1) - 1
    if n <= 0 then
        rangeRefs[slot] = nil
        C.guard("actionbars.range.enable", C_ActionBar.EnableActionRangeCheck, slot, false)
    else
        rangeRefs[slot] = n
    end
end

function AB.Unlink(b)
    if not b.zuiLinked then
        return
    end
    b.zuiLinked = false
    if b.slot then
        dropFrom(slotMap, b.slot, b)
    end
    if b.zuiSpell then
        dropFrom(spellMap, b.zuiSpell, b)
        b.zuiSpell = nil
    end
    AB.ReleaseRange(b)
    AB.UnregisterCooldownUI(b)
end

function AB.Link(b)
    if b.zuiLinked or not b.slot or not b.zuiActive then
        return
    end
    b.zuiLinked = true
    addTo(slotMap, b.slot, b)
    AB.AcquireRange(b)
    AB.RegisterCooldownUI(b)
    AB.RefreshButton(b)
end

-- The slot follows the page attribute: (page - 1) * 12 + button id, the same arithmetic as
-- SecureActionButtonMixin:CalculateAction.
function AB.SetSlot(b, slot)
    if b.slot == slot then
        return
    end
    AB.Unlink(b)
    b.slot = slot
    AB.Link(b)
end

function AB.SlotOf(b, page)
    return (page - 1) * AB.PER_BAR + b.zuiIndex
end

local function onAttribute(self, name, value)
    if name == "actionpage" and type(value) == "number" then
        self.zuiPage = value
        AB.SetSlot(self, AB.SlotOf(self, value))
    end
end

-- Active means: the bar is enabled, the index is within the button count, and the module is not passive.
function AB.SetActive(b, active)
    active = active == true
    if b.zuiActive == active then
        return
    end
    if not active then
        AB.Unlink(b)
        AB.ListRemove(b)
    end
    b.zuiActive = active
    if active then
        AB.ListAdd(b)
        AB.Link(b)
    end
end

-- Creation ---------------------------------------------------------------------------------------------------------

local function line(frame)
    local t = frame:CreateTexture(nil, "OVERLAY")
    t:Hide()
    return t
end

local function onEnter(self)
    self.zuiOv.hl:Show()
    AB.OnButtonEnter(self)
end

local function onLeave(self)
    self.zuiOv.hl:Hide()
    self.zuiOv.press:Hide()
    AB.OnButtonLeave(self)
end

local function onDown(self)
    -- only a real mouse press shows the press layer; key bindings may never deliver the matching release
    if self:IsMouseOver() then
        self.zuiOv.press:Show()
    end
end

local function onUp(self)
    self.zuiOv.press:Hide()
end

-- The drawn parts of a button: background and icon, cooldown, text and hover layer, state border, glow host. Shared
-- with the pet and stance buttons (Special.lua). Out of combat only.
function AB.BuildLook(b)
    local base = b:GetFrameLevel()

    -- background, hairline border and icon: one child frame that can be made invisible for an empty slot
    local bg = CreateFrame("Frame", nil, b)
    bg:SetAllPoints(b)
    bg:SetFrameLevel(base + 1)
    D.panel(bg, { surface = "bg", shadow = false })
    local tex = bg:CreateTexture(nil, "ARTWORK")
    tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    b.zuiBg, b.zuiTex = bg, tex

    local cd = CreateFrame("Cooldown", nil, b, "CooldownFrameTemplate")
    cd:SetFrameLevel(base + 2)
    cd:SetAllPoints(tex)
    if cd.SetDrawEdge then
        cd:SetDrawEdge(false)
    end
    if cd.SetDrawBling then
        cd:SetDrawBling(false)
    end
    if cd.SetDrawSwipe then
        cd:SetDrawSwipe(true)
    end
    b.zuiCd = cd

    -- text and hover feedback
    local ov = CreateFrame("Frame", nil, b)
    ov:SetAllPoints(b)
    ov:SetFrameLevel(base + 3)
    ov.hl = ov:CreateTexture(nil, "ARTWORK")
    ov.hl:SetAllPoints(tex)
    ov.hl:SetColorTexture(1, 1, 1, 0.16)
    ov.hl:Hide()
    ov.press = ov:CreateTexture(nil, "ARTWORK")
    ov.press:SetAllPoints(tex)
    ov.press:SetColorTexture(0, 0, 0, 0.3)
    ov.press:Hide()
    ov.hot = D.text(ov, "number", "tiny", "theme")
    ov.hot:SetJustifyH("RIGHT")
    ov.name = D.text(ov, "body", "tiny", "theme")
    ov.name:SetJustifyH("CENTER")
    ov.count = D.text(ov, "number", "small", "theme")
    ov.count:SetJustifyH("RIGHT")
    b.zuiOv = ov

    -- the state border (equipped, current action, proc without glow) pulses as a whole
    local bf = CreateFrame("Frame", nil, b)
    bf:SetAllPoints(b)
    bf:SetFrameLevel(base + 4)
    bf.top, bf.bottom, bf.left, bf.right = line(bf), line(bf), line(bf), line(bf)
    b.zuiBf = bf

    -- the glow is built lazily (only with the glow knob); its host frame exists from the start, because frames
    -- anchored to a protected button are not created in combat
    local gf = CreateFrame("Frame", nil, b)
    gf:SetAllPoints(b)
    gf:SetFrameLevel(base + 5)
    b.zuiGlowHost = gf

    -- the mark of "renewing the dot pays off" (DotForecast/Refresh.lua): below the state border and the glow, so it covers neither;
    -- its texture is made on first use
    local rf = CreateFrame("Frame", nil, b)
    rf:SetAllPoints(b)
    rf:SetFrameLevel(base + 3)
    rf:Hide()
    b.zuiRefreshHost = rf
end

-- Out of combat only. `bar` is the bar record (header, n).
function AB.NewButton(bar, index)
    local name = "ZenialUIBar" .. bar.n .. "Button" .. index
    local b = CreateFrame("CheckButton", name, bar.header, "SecureActionButtonTemplate")
    b.zuiBar, b.zuiIndex = bar, index
    b.zuiPage = AB.BARS[bar.n].page
    if bar.n == 1 then
        -- a button added while another page is active (form, vehicle, bar:2) starts on that page: the page snippet
        -- only hands the page over on a state change (the header attribute zuipage)
        local current = bar.header:GetAttribute("zuipage")
        if type(current) == "number" and current >= 1 then
            b.zuiPage = current
        end
    end
    AB.SecureButton(b, index, b.zuiPage)
    b.slot = AB.SlotOf(b, b.zuiPage)

    AB.BuildLook(b)

    b:HookScript("OnAttributeChanged", onAttribute)
    b:HookScript("OnEnter", onEnter)
    b:HookScript("OnLeave", onLeave)
    b:HookScript("OnMouseDown", onDown)
    b:HookScript("OnMouseUp", onUp)
    AB.WrapDrag(bar.header, b)
    b.zuiClickGuard = AB.WrapClick(bar.header, b)
    AB.StyleButton(b)
    return b
end

-- Geometry and colours: sizes of the child regions follow the button; fonts follow the button size.
local function layoutBorder(bf, thickness)
    bf.top:ClearAllPoints()
    bf.top:SetPoint("TOPLEFT", bf, "TOPLEFT", 0, 0)
    bf.top:SetPoint("TOPRIGHT", bf, "TOPRIGHT", 0, 0)
    bf.top:SetHeight(thickness)
    bf.bottom:ClearAllPoints()
    bf.bottom:SetPoint("BOTTOMLEFT", bf, "BOTTOMLEFT", 0, 0)
    bf.bottom:SetPoint("BOTTOMRIGHT", bf, "BOTTOMRIGHT", 0, 0)
    bf.bottom:SetHeight(thickness)
    bf.left:ClearAllPoints()
    bf.left:SetPoint("TOPLEFT", bf, "TOPLEFT", 0, -thickness)
    bf.left:SetPoint("BOTTOMLEFT", bf, "BOTTOMLEFT", 0, thickness)
    bf.left:SetWidth(thickness)
    bf.right:ClearAllPoints()
    bf.right:SetPoint("TOPRIGHT", bf, "TOPRIGHT", 0, -thickness)
    bf.right:SetPoint("BOTTOMRIGHT", bf, "BOTTOMRIGHT", 0, thickness)
    bf.right:SetWidth(thickness)
end

-- Design families (Design/VisualDesigns.lua): the setting of a button is the family edge of its background panel (the
-- panel edge, drawn by Design/Widgets.lua); no frame is created and the secure button, its icon, texts, cooldown and state
-- border stay as they are. A slot that shows nothing (empty, "hide empty" on) has no setting either. Legacy, raid and modern
-- take the edge back. Only regions of an existing panel change, so this is safe in combat.
function AB.SlotShown(b)
    local bar = b.zuiBar
    local cfg = bar and AB.Cfg(bar.n)
    return (b.zuiHas or AB.grid or AB.preview or (cfg ~= nil and cfg.showEmpty == true)) and true or false
end

-- The frame of a button: the compact plate of the family (Panel:SetFamilyPlate on the background panel: edge and inner line in
-- the material, visible also on a small button); the icon lies inside it. A family without a plate keeps the material edge of
-- the icon frame. Returns the inset of the icon in pixels (0: no frame).
-- The spec with the plate art of the family variant `name` (Design/VisualDesigns.lua params.variants), when the family has one: its
-- plate, and the geometry of its inner line with the colour of the style. Otherwise the spec as it is.
function AB.PlateVariant(spec, view, name)
    local v = view and view.params and view.params.variants and view.params.variants[name]
    if not (v and spec) then
        return spec
    end
    local out = {}
    for k, x in pairs(spec) do
        out[k] = x
    end
    out.plate = v.plate
    if v.line and spec.line then
        local line = {}
        for k, x in pairs(spec.line) do
            line[k] = x
        end
        for k, x in pairs(v.line) do
            line[k] = x
        end
        out.line = line
    end
    return out
end

local function buttonFrame(view)
    local VD = ns.VisualDesigns
    local spec = AB.PlateVariant(view and VD.Style(view, "borderCompact", "normal"), view, "tile")
    if spec and type(spec.plate) == "table" then
        return spec, px(math.max(1, (spec.edgeWidth or 1) + 1))
    end
    return nil, 0
end

-- The form of the family over the icon (params.button, Design/VisualDesigns.lua): one frame image above the icon and the cooldown and
-- below the key text, the count and the state border, so none of them changes; transparent inside. `view` is the design to draw: the
-- caller hands it in (the bars the design in force, a preview its own), nothing here reads the saved choice. A family without a form,
-- the previous look and a hidden slot show none. No mask in any profile; one texture per key, made on the first family with a form
-- and then only shown, hidden or given another file.
function AB.ShapeSpec(view)
    local spec = view and view.params and view.params.button
    if type(spec) == "table" and type(spec.texture) == "string" then
        return spec
    end
    return nil
end

-- Lays the form `spec` (or none) on `tex` over the key `anchor` of `size` px. Repeated calls with the same values change nothing; hiding
-- keeps the anchors, so a form that comes back on the same key is only shown again.
function AB.PaintShape(tex, anchor, spec, size)
    if not spec then
        if tex.zuiShapeOn ~= false then
            tex.zuiShapeOn = false
            tex:Hide()
        end
        return
    end
    size = type(size) == "number" and size > 0 and size or 0
    local alpha = D.surfaceAlpha(ns.Theme.borderAlpha)
    if tex.zuiShapeSpec ~= spec or tex.zuiShapeSize ~= size or tex.zuiShapeAnchor ~= anchor or tex.zuiShapeAlpha ~= alpha then
        tex.zuiShapeSpec, tex.zuiShapeSize, tex.zuiShapeAnchor, tex.zuiShapeAlpha = spec, size, anchor, alpha
        local grow = spec.grow
        tex:SetTexture(spec.texture)
        tex:SetTexCoord(0, 1, 0, 1)
        tex:SetVertexColor(1, 1, 1, alpha)
        tex:ClearAllPoints()
        tex:SetPoint("TOPLEFT", anchor, "TOPLEFT", 0, 0)
        tex:SetPoint("BOTTOMRIGHT", anchor, "BOTTOMRIGHT", px(size * (grow and grow.right or 0)), -px(size * (grow and grow.bottom or 0)))
    end
    if tex.zuiShapeOn ~= true then
        tex.zuiShapeOn = true
        tex:Show()
    end
end

-- The form on a button of the module (its text frame holds the texture: above icon and cooldown, below the texts).
local function shapeButton(b, view)
    local spec = AB.ShapeSpec(view)
    local tex = b.zuiShape
    if not spec and not tex then
        return
    end
    if not tex then
        tex = b.zuiOv:CreateTexture(nil, "ARTWORK", nil, 7)
        b.zuiShape = tex
    end
    AB.PaintShape(tex, b.zuiOv, spec, b.zuiSize or b:GetWidth())
end

-- The form over a button of the client (bag and totem buttons): one texture on the own frame `host`, kept in `store[button]`; nothing is
-- written on the button. Shown only while the button is. The texture is laid out out of combat only (also for a hidden button, so a
-- button the client shows in combat only shows its form); in combat a form that would need new anchors waits for the caller's next
-- pass after combat.
function AB.ShapeOn(store, button, host, view)
    local spec = AB.ShapeSpec(view)
    local tex = store[button]
    if not spec and not tex then
        return
    end
    if not tex then
        tex = host:CreateTexture(nil, "ARTWORK", nil, 7)
        tex:Hide()
        tex.zuiShapeOn = false
        store[button] = tex
    end
    local w = button:GetWidth()
    w = type(w) == "number" and not C.secret(w) and w or 0
    if spec and (tex.zuiShapeSpec ~= spec or tex.zuiShapeAnchor ~= button or tex.zuiShapeSize ~= w
        or tex.zuiShapeAlpha ~= D.surfaceAlpha(ns.Theme.borderAlpha)) then
        if C.inCombat() then
            return
        end
        AB.PaintShape(tex, button, spec, w)
    end
    local shown = button.IsVisible and button:IsVisible() == true
    AB.PaintShape(tex, button, shown and spec or nil, w)
end

local function familyButton(b)
    local bg = b.zuiBg
    local panel = bg and bg.zuiPanel
    if not panel then
        return
    end
    local VD = ns.VisualDesigns
    local shown = AB.SlotShown(b)
    local view = VD and shown and VD.ViewFor() or nil
    shapeButton(b, view) -- (unchanged values change nothing; the size may change without a new view)
    -- Unchanged view (the cached table of the design, new after a change of design or setting), slot visibility and colour
    -- revision: style and plate stay as drawn, so a plain slot or page change builds nothing.
    if b.zuiFamDone and b.zuiFamView == view and b.zuiFamShown == shown and b.zuiFamRev == AB.colorRev then
        return
    end
    b.zuiFamDone, b.zuiFamView, b.zuiFamShown, b.zuiFamRev = true, view, shown, AB.colorRev
    local spec = buttonFrame(view)
    if spec then
        panel:SetFamilyEdge(nil)
        panel:SetFamilyPlate(spec, {})
    else
        panel:SetFamilyPlate(nil)
        if view then
            D.FamilyIconFrame(bg)
        else
            panel:SetFamilyEdge(nil) -- hidden slot or legacy: no setting
        end
    end
end
AB.FamilyButton = familyButton

-- Safe in combat: only regions and non-protected children change.
function AB.StyleButton(b)
    local VD = ns.VisualDesigns
    local _, inset = buttonFrame(VD and VD.ViewFor() or nil) -- also for a hidden slot, so the icon never jumps
    local size = b.zuiSize or b:GetWidth()
    local t = px(1)
    if inset > t and type(size) == "number" then
        t = math.min(inset, math.max(t, size * 0.2)) -- a small button keeps most of its icon
    end
    local tex = b.zuiTex
    tex:ClearAllPoints()
    tex:SetPoint("TOPLEFT", b.zuiBg, "TOPLEFT", t, -t)
    tex:SetPoint("BOTTOMRIGHT", b.zuiBg, "BOTTOMRIGHT", -t, t)
    layoutBorder(b.zuiBf, px(2))
    local ov = b.zuiOv
    local big = type(size) == "number" and size >= 44
    local key = big and "small" or "tiny"
    D.font(ov.hot, "number", key, "theme")
    D.font(ov.name, "body", key, "theme")
    D.font(ov.count, "number", big and "body" or "small", "theme")
    local pad = px(3)
    ov.hot:ClearAllPoints()
    ov.hot:SetPoint("TOPRIGHT", ov, "TOPRIGHT", -pad, -pad)
    ov.count:ClearAllPoints()
    ov.count:SetPoint("BOTTOMRIGHT", ov, "BOTTOMRIGHT", -pad, pad)
    ov.name:ClearAllPoints()
    ov.name:SetPoint("BOTTOM", ov, "BOTTOM", 0, pad)
    if type(size) == "number" and size > 0 then
        ov.name:SetWidth(size - pad * 2)
        ov.hot:SetWidth(size - pad * 2)
    end
    ov.name:SetWordWrap(false)
    ov.hot:SetWordWrap(false)
    local r, g, bl = D.color("text")
    ov.hot:SetTextColor(r, g, bl, 0.9)
    ov.name:SetTextColor(r, g, bl, 0.85)
    ov.count:SetTextColor(r, g, bl, 1)
    if b.zuiCd.SetHideCountdownNumbers then
        local show = C.guard("actionbars.cvar", GetCVarBool, "countdownForCooldowns")
        b.zuiCd:SetHideCountdownNumbers(show ~= true)
    end
    familyButton(b)
    AB.PaintState(b)
end
