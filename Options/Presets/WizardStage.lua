local ADDON, ns = ...

local C, D, L = ns.C, ns.D, ns.L

-- The large preview of the setup assistant and the layout gallery: the screen of a plan (Presets.Geometry) with the frames that
-- matter most drawn by the real drawing functions of the Appearance page, at the planned places and sizes: player, target
-- (with a long name), target of the target, the player cast bar, the class bar (combo points, for a class that has them) and
-- the party or the raid of the viewed situation. Everything else of the plan is a calm block of the schematic preview
-- (WizardPreview.lua, Object:SetGeometry). The real frames are plain library frames of the preview owners
-- ("unitframes.preview", stage keys of the group frames, "castbars.preview"); they read the design given to :Set through
-- the pending choice of the design system for the moment of the drawing, and put the pending choice back at once.
--
-- The first action bar is drawn as buttons of the design: the background panel of a button with the plate or the edge of the
-- design family (the styling of Modules/ActionBars/Button.lua), the icons of the own bar when it runs, else sample icons. They are
-- pictures only: no secure button, no click, no binding.
--
--   local stage = ns.SetupStage.New(parent, w, h)
--   stage:Set(geo, o)      geo: Presets.Geometry(...); o: { design = id, smart, modules, labels, focus }; with `focus` the
--                          stage shows the middle of the screen (the own frames, the target, the cast bar, the class bar, the
--                          first action bar and the group) at up to the size of the game (never larger), the box filled
--   stage:Resize(w, h)     the largest drawing size; the screen keeps its aspect ratio inside it
--   stage:Release()        ends the previews of the group frames and hides the real frames (they are kept for the next :Set)
--   stage:Placed()         { [id] = { x, y, w, h } } in pixels of the drawing (for tests); stage.real = the real frames
--   stage.crop             with `focus`: { l, b, w, h } the part of the screen that is drawn (root units), else nil
--
--   local sample = ns.SetupStage.NewFrameSample(parent)   one real player frame (the design tiles of the setup)
--   sample:Set(design, it, maxW, maxH)   it = { w, h, scale } (the player of Presets.Geometry); at the size of the game, smaller
--                                        only when it does not fit maxW x maxH; returns true when the real frame is drawn
--   sample:Release()
--
-- Frames are made only when first needed and only out of combat (like the preview strip of the settings); in combat a
-- stage that has no real frames yet draws blocks for them. Nothing here writes a setting, registers an event or runs a script
-- per frame.

local Stage = {}
ns.SetupStage = Stage

local Object = {}
Object.__index = Object

local UNIT_ELEMENTS = { "health", "power", "classification", "name", "status", "portrait", "highlight" }
local UNITS = { "player", "target", "targettarget" }
local PARTY_KEYS = { "player", "party1", "party2", "party3", "party4" }
local MEMBER_HEALTH = { 0.86, 0.72, 0.42, 0.95, 0.58, 0.8, 0.66, 0.9, 0.5, 0.77 }
local MEMBER_DEBUFF = 3 -- the injured member with a debuff that can be dispelled: the same in every view
local MAX_RAID = 40
local floor, max, min, ceil = math.floor, math.max, math.min, math.ceil
local px = ns.Pixel and ns.Pixel.px or function(v) return v end
-- the sample icons and keys of the first action bar when the own bar does not run yet (a first setup)
local BAR_ICONS = { "Spell_Fire_FlameBolt", "Ability_BackStab", "Spell_Nature_Lightning", "Ability_Rogue_SliceDice",
    "Spell_Holy_FlashHeal", "Ability_Warrior_Charge", "INV_Sword_04", "Spell_Shadow_ShadowWordPain", "Spell_Frost_FrostBolt02",
    "Ability_Stealth", "Spell_Nature_Rejuvenation", "INV_Potion_54" }
local BAR_KEYS = { "1", "2", "3", "4", "5", "6", "7", "8", "9", "0", "-", "=" }
local BAR_COOLDOWN = 4 -- the button that shows a running cooldown (dimmed), the same in every view

-- Sample data -------------------------------------------------------------------------------------------------------------

local samples -- the fake units, made once: every view (situation, layout, design) shows the same people

local function copy(source)
    local out = {}
    for k, v in pairs(source or {}) do
        out[k] = v
    end
    return out
end

local function real(fn, ...)
    if type(fn) ~= "function" then
        return nil
    end
    local ok, a, b = pcall(fn, ...)
    if ok and not C.secret(a) and not C.secret(b) then
        return a, b
    end
    return nil
end

local function buildSamples()
    samples = {}
    local Preview = ns.Preview
    local player = copy(Preview.Unit("player"))
    -- the own character: name, class and level of the player when the game gives them
    local name = real(UnitName, "player")
    local _, class = real(UnitClass, "player")
    local level = real(UnitLevel, "player")
    if type(name) == "string" and name ~= "" then
        player.name = name
    end
    if type(class) == "string" then
        player.class = class
    end
    if type(level) == "number" and level > 0 then
        player.level = level
    end
    player.health, player.threat = 0.62, 0
    samples.player = player
    local target = copy(Preview.Unit("target"))
    target.name = L("Gorvath der Unerschütterliche", "Gorvath the Unyielding")
    target.classification, target.threat = "elite", 0
    samples.target = target
    local tot = copy(Preview.Unit("targettarget"))
    tot.threat = 0
    samples.targettarget = tot
    samples.spell = { name = L("Feuerball", "Fireball"), icon = "Interface\\Icons\\Spell_Fire_FlameBolt", duration = 3,
        progress = 0.55, interruptible = true }
    samples.members = {}
end

-- The fake of a unit key ("player", "target", "targettarget"): the same table every time.
function Stage.Sample(key)
    if not samples then
        buildSamples()
    end
    return samples[key]
end

-- The fake of group member `index` (unit key `key`): health from a fixed list, the member MEMBER_DEBUFF injured with a magic
-- debuff that can be dispelled; the first member of a party is the player.
function Stage.Member(key, index)
    if not samples then
        buildSamples()
    end
    local id = key .. ":" .. index
    local fake = samples.members[id]
    if fake then
        return fake
    end
    fake = copy(ns.Preview.Unit(key))
    if key == "player" then
        fake.name, fake.class, fake.level = samples.player.name, samples.player.class, samples.player.level
    end
    fake.health = MEMBER_HEALTH[(index - 1) % #MEMBER_HEALTH + 1]
    fake.incomingHeal, fake.threat, fake.dead, fake.offline, fake.inRange = 0, 0, false, false, true
    local auras = {}
    for _, a in ipairs(fake.auras or {}) do
        if not a.harmful then
            auras[#auras + 1] = a
        end
    end
    fake.dispel = nil
    if index == MEMBER_DEBUFF then
        fake.dispel = "Magic"
        auras[#auras + 1] = { icon = "Interface\\Icons\\Spell_Shadow_ShadowWordPain", duration = 18, count = 1,
            dispel = "Magic", harmful = true, own = false }
    end
    fake.auras = auras
    samples.members[id] = fake
    return fake
end
Stage.MEMBER_DEBUFF = MEMBER_DEBUFF

-- The design of a drawing ----------------------------------------------------------------------------------------------------

-- Runs fn while the preview frames read design `id` (nil: the saved one). The pending choice of the design system is set
-- for this moment only and put back before returning; nothing is written and no message goes out.
function Stage.WithDesign(id, fn, ...)
    local VD = ns.VisualDesigns
    if not VD or id == nil then
        return fn(...)
    end
    local before = VD.pending
    VD.pending = id
    local ok, err = pcall(fn, ...)
    VD.pending = before
    if not ok then
        error(err, 0)
    end
end

-- Stage ------------------------------------------------------------------------------------------------------------------------

function Stage.New(parent, w, h)
    local self = setmetatable({ w = w, h = h, real = { units = {}, party = {}, raid = {}, bar = {} }, placed = {} }, Object)
    local box = CreateFrame("Frame", nil, parent)
    box:SetSize(w, h)
    self.frame = box
    self.blocks = ns.SetupPreview.New(box, w, h)
    self.blocks.frame:SetPoint("CENTER", box, "CENTER", 0, 0)
    -- the real frames stand on a sheet of the size of the root, scaled down to the drawing
    local hud = CreateFrame("Frame", nil, self.blocks.screen)
    hud:SetPoint("TOPLEFT", self.blocks.screen, "TOPLEFT", 0, 0)
    hud:SetFrameLevel(self.blocks.screen:GetFrameLevel() + 2)
    self.hud = hud
    self.groupHolder = { party = CreateFrame("Frame", nil, hud), raid = CreateFrame("Frame", nil, hud) }
    self.barHolder = CreateFrame("Frame", nil, hud)
    self.note = ns.Config.Kit.Text(box, "body", "small", "muted", "CENTER")
    self.note:SetPoint("BOTTOM", box, "BOTTOM", 0, 6)
    self.note:SetText("")
    return self
end

function Object:Resize(w, h)
    if self.w == w and self.h == h then
        return
    end
    self.w, self.h = w, h
    self.frame:SetSize(w, h)
    self.blocks.w, self.blocks.h = w, h
    self.blocks.frame:SetSize(w, h)
end

local function unitCfg(unit)
    local module = ns.UnitFrames
    return ns.UF and module and module.db and module.db[unit]
end

local function castCfg()
    local module = ns.Castbars
    return ns.Cast and module and module.db and module.db.player
end

local function comboOn()
    local CBar = ns.CBar
    return CBar ~= nil and ns.ComboStyle ~= nil and type(CBar.Applies) == "function" and CBar.Applies("combo") == true
end

-- The real frames need what the modules need from the client (status bars with their fill texture, as UnitFrames checks
-- it); a client without it gets the blocks only.
local clientReady
local function canDrawReal()
    if clientReady == nil then
        local probe = CreateFrame("StatusBar")
        probe:Hide()
        clientReady = type(probe.GetStatusBarTexture) == "function"
    end
    return clientReady
end

-- The ids drawn as real frames in this view (the rest stays a block).
local function realIds(self, geo, canBuild, anyClass)
    local out = self.realIds or {}
    self.realIds = out
    for k in pairs(out) do
        out[k] = nil
    end
    local function want(id, ok)
        local it = geo.items[id]
        if ok and it and it.state == "shown" then
            out[id] = true
        end
    end
    for _, unit in ipairs(UNITS) do
        want(unit, unitCfg(unit) ~= nil and (canBuild or self.real.units[unit] ~= nil))
    end
    want("castbar_player", castCfg() ~= nil and (canBuild or self.real.cast ~= nil))
    -- the design comparison shows the combo points for every class: the class bar in the shape of the design
    want("classbar", (comboOn() or (anyClass and ns.ComboStyle ~= nil and ns.CBar ~= nil and ns.CBar.Cfg ~= nil))
        and (canBuild or self.real.combo ~= nil))
    local GF = ns.GroupFrames
    local gf = GF and GF.AdoptPreview and GF.settings
    want("actionbar1", canBuild or #self.real.bar > 0)
    want("party", gf and geo.groups.party ~= nil and (canBuild or #self.real.party > 0))
    want("raid", gf and geo.groups.raid ~= nil and (canBuild or #self.real.raid > 0))
    return out
end

-- Puts frame f at the item rectangle (root units of the sheet).
local function placeAt(f, sheetH, it)
    local s = it.scale or 1
    if s <= 0 then
        s = 1
    end
    f:SetScale(s)
    f:ClearAllPoints()
    f:SetPoint("TOPLEFT", f:GetParent(), "TOPLEFT", it.l / s, -(sheetH - it.b - it.h) / s)
    return it.w / s, it.h / s
end

local function drawUnit(self, unit, it, H)
    local cfg = unitCfg(unit)
    local frame = self.real.units[unit]
    if not frame then
        frame = CreateFrame("Button", nil, self.hud)
        frame:Hide()
        ns.UF.Adopt(frame, unit, nil, cfg, UNIT_ELEMENTS, "unitframes.preview")
        self.real.units[unit] = frame
    end
    local w, h = placeAt(frame, H, it)
    frame.zuiW, frame.zuiH = w, h
    frame:SetSize(w, h)
    ns.UF.SetPreview(frame, Stage.Sample(unit))
    ns.UF.Restyle(frame, cfg)
end

local function drawCast(self, it, H)
    local cfg = castCfg()
    local bar = self.real.cast
    if not bar then
        bar = ns.Cast.Create(self.hud, cfg, { owner = "castbars.preview" })
        bar.unit = "player"
        self.real.cast = bar
    end
    local w, h = placeAt(bar, H, it)
    ns.Cast.Style(bar, cfg)
    ns.Cast.SetSize(bar, w, h)
    ns.Cast.SetPreview(bar, Stage.Sample("spell"))
end

local function drawCombo(self, it, H)
    local CBar = ns.CBar
    local view = self.real.combo
    if not view then
        view = ns.ComboStyle.New(self.hud)
        self.real.combo = view
    end
    local cfg = CBar.Cfg("combo") or {}
    local comboH = 12
    for _, comp in ipairs(CBar.comps or {}) do
        if comp.id == "combo" and comp.size then
            local _, ch = comp.size()
            comboH = type(ch) == "number" and ch > 0 and ch or comboH
        end
    end
    local holder = { l = it.l, b = it.b + it.h - comboH, w = it.w, h = comboH, scale = it.scale }
    local w, h = placeAt(view.frame, H, holder)
    -- the segments in the shape of the design drawn (ZENIAL Signature: slanted), as the class bar does it for the saved one
    local VD = ns.VisualDesigns
    local design = VD and VD.ViewFor({ preview = true })
    if view.Slant then
        view:Slant(design ~= nil and design.params ~= nil and design.params.classBar == "slant")
    end
    view:Style(cfg.style)
    view:Layout(w, h, CBar.Gap and CBar.Gap() or 2, 5)
    view:Value(3)
    view:Color(ns.ComboStyle.Gold())
    view.frame:Show()
end

-- One button of the first action bar as a picture: the background panel of the action bar buttons with an icon and the key.
local function newButton(parent)
    local bg = CreateFrame("Frame", nil, parent)
    D.panel(bg, { surface = "bg", shadow = false })
    bg.icon = bg:CreateTexture(nil, "ARTWORK")
    bg.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    bg.shade = bg:CreateTexture(nil, "ARTWORK", nil, 2)
    bg.shade:SetAllPoints(bg.icon)
    bg.shade:SetColorTexture(0, 0, 0, 0.55)
    bg.key = D.text(bg, "number", "tiny", "theme")
    bg.key:SetJustifyH("RIGHT")
    bg.key:SetWordWrap(false)
    return bg
end

-- The frame of a button in the design drawn: the compact plate of the family, else the edge of its icon frame (the styling of
-- the action bar buttons, Modules/ActionBars/Button.lua, for the design of the drawing). Returns the inset of the icon.
local function styleButton(bg, view, size)
    local panel = bg.zuiPanel
    local VD, AB = ns.VisualDesigns, ns.AB
    local spec = view and VD.Style(view, "borderCompact", "normal") or nil
    if spec and AB and AB.PlateVariant then
        spec = AB.PlateVariant(spec, view, "tile")
    end
    local inset = px(1)
    if panel and spec and type(spec.plate) == "table" then
        panel:SetFamilyEdge(nil)
        panel:SetFamilyPlate(spec, {})
        inset = min(px(max(1, (spec.edgeWidth or 1) + 1)), max(px(1), size * 0.2))
    elseif panel then
        panel:SetFamilyPlate(nil)
        local frame = view and VD.Style(view, "iconFrame", "normal") or nil
        panel:SetFamilyEdge(frame and frame.material or nil)
    end
    -- the form of the family over the icon, as on the bars (the design shown here, not the saved one)
    if AB and AB.ShapeSpec and AB.PaintShape then
        local shape = view and AB.ShapeSpec(view) or nil
        if shape and not bg.zuiShape then
            bg.zuiShape = bg:CreateTexture(nil, "ARTWORK", nil, 7)
            bg.zuiShape:Hide()
        end
        if bg.zuiShape then
            AB.PaintShape(bg.zuiShape, bg, shape, size)
        end
    end
    return inset
end

-- Rows and columns of n square buttons that fill a w x h rectangle best.
local function barGrid(n, w, h)
    local best, bestCols = nil, n
    for cols = 1, n do
        if n % cols == 0 then
            local rows = n / cols
            local d = math.abs(math.log((cols / rows) / max(w / max(h, 1), 0.01)))
            if not best or d < best then
                best, bestCols = d, cols
            end
        end
    end
    return bestCols, ceil(n / bestCols)
end

local function drawBar(self, it, H)
    local holder = self.barHolder
    local w, h = placeAt(holder, H, it)
    holder:SetSize(max(w, 1), max(h, 1))
    holder:Show()
    local cfg = ns.AB and ns.AB.Cfg and ns.AB.Cfg(1) or nil
    local n = math.min(type(cfg) == "table" and tonumber(cfg.buttons) or 12, 12)
    local cols, rows = barGrid(n, w, h)
    local sp = type(cfg) == "table" and tonumber(cfg.spacing) or 4
    local size = max(4, min((w - (cols - 1) * sp) / cols, (h - (rows - 1) * sp) / rows))
    local shot = ns.AB and ns.AB.Snapshot and ns.AB.Snapshot(1) or nil
    local VD = ns.VisualDesigns
    local view = VD and VD.ViewFor({ preview = true }) or nil
    local list = self.real.bar
    for i = 1, n do
        local b = list[i]
        if not b then
            b = newButton(holder)
            list[i] = b
        end
        local col, row = (i - 1) % cols, floor((i - 1) / cols)
        b:ClearAllPoints()
        b:SetPoint("BOTTOMLEFT", holder, "BOTTOMLEFT", col * (size + sp), (rows - 1 - row) * (size + sp))
        b:SetSize(size, size)
        local inset = styleButton(b, view, size)
        b.icon:ClearAllPoints()
        b.icon:SetPoint("TOPLEFT", b, "TOPLEFT", inset, -inset)
        b.icon:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -inset, inset)
        local own = shot and shot[i]
        local icon = own and own.icon or (not shot and "Interface\\Icons\\" .. BAR_ICONS[i]) or nil
        b.icon:SetTexture(icon)
        b.icon:SetShown(icon ~= nil)
        b.shade:SetShown(icon ~= nil and not shot and i == BAR_COOLDOWN)
        b.key:ClearAllPoints()
        b.key:SetPoint("TOPRIGHT", b, "TOPRIGHT", -px(3), -px(3))
        b.key:SetText(own and own.key or (not shot and BAR_KEYS[i]) or "")
        b:Show()
    end
    for i = n + 1, #list do
        list[i]:Hide()
    end
end

local function hideGroup(list, from)
    local GF = ns.GroupFrames
    for i = from, #list do
        local f = list[i]
        if f:IsShown() or f.zuiPreview then
            GF.EndPreviewFrame(f)
        end
    end
end

local BRACKET = { "small", "medium", "large" }

local function drawGroup(self, kind, it, spec, H, bracket)
    local GF = ns.GroupFrames
    local list = self.real[kind]
    local holder = self.groupHolder[kind]
    local w, h = placeAt(holder, H, it)
    holder:SetSize(max(w, 1), max(h, 1))
    holder:Show()
    local count = kind == "party" and (spec.capacity or 5) or math.min(spec.capacity or 10, MAX_RAID)
    local size = kind == "raid" and BRACKET[bracket] or nil
    for i = 1, count do
        local f = list[i]
        if not f then
            f = CreateFrame("Button", nil, holder)
            f:Hide()
            GF.AdoptPreview(f, kind, "zui_gf_stage_setup_" .. kind .. i, size)
            list[i] = f
        end
        f.zuiBracket = size
        local x, y = GF.Offset(spec, i)
        f:ClearAllPoints()
        f:SetPoint(spec.corner, holder, spec.corner, x, y)
        f:SetSize(spec.w, spec.h)
        GF.SetFrameSize(f, spec.w, spec.h)
        f.zuiPrevTarget = i == 2
        GF.Restyle(f)
        local key
        if kind == "party" then
            key = (spec.capacity or 5) >= 5 and PARTY_KEYS[i] or PARTY_KEYS[i + 1]
        else
            key = "raid" .. i
        end
        ns.UF.SetPreview(f, Stage.Member(key, i))
    end
    hideGroup(list, count + 1)
end

-- The real frames come one frame after the stage was first drawn, and only when it is still on the screen then: an
-- assistant that is closed again at once (at login, "/zui start") builds none of them.
local function arm(self)
    if self.armed or self.arming then
        return
    end
    self.arming = true
    self.armKey = self.armKey or ("setup_stage_" .. tostring(self))
    ns.E.NextFrame(self.armKey, function()
        self.arming = false
        if self.frame:IsVisible() and self.geo and not C.inCombat() then
            self.armed = true
            self:Set(self.geo, self.lastOpts)
        end
    end)
end

-- The middle of the screen ------------------------------------------------------------------------------------------------

-- The view of the middle (the first step: the look, not the arrangement) holds only what is drawn as the real thing: the own
-- frame, the target with its target, the cast bar, the class bar, the first action bar and the group. Every other item is
-- left out; the drawn part is the box around them.
local FOCUS_PAD = 28 -- root units of room around them
local ITEM_FIELDS = { "state", "scale", "source", "reserved" }

-- The geometry of the part of the screen a box of boxW x boxH shows: as large as the items of `keep` need with some room,
-- in the shape of the box, never at more than the size of the game. Returns the derived geometry (tables kept for the next
-- call) and the part { l, b, w, h } in root units of the screen.
local function focusGeo(self, geo, boxW, boxH, keep)
    local W, H = geo.screen.W, geo.screen.H
    local l, b, r, t
    for id in pairs(keep) do
        local it = geo.items[id]
        if it and it.state == "shown" and (it.w or 0) > 0 and (it.h or 0) > 0 then
            l, b = l and min(l, it.l) or it.l, b and min(b, it.b) or it.b
            r, t = r and max(r, it.l + it.w) or it.l + it.w, t and max(t, it.b + it.h) or it.b + it.h
        end
    end
    if not l then
        l, b, r, t = 0, 0, W, H
    end
    l, b, r, t = l - FOCUS_PAD, b - FOCUS_PAD, r + FOCUS_PAD, t + FOCUS_PAD
    local aspect = boxW / max(boxH, 1)
    local cw = max(r - l, (t - b) * aspect, boxW)
    local ch = cw / aspect
    -- centred on them: nothing else is drawn, so the part may reach past the edge of the screen (an action bar at the bottom)
    local cl, cb = (l + r - cw) / 2, (b + t - ch) / 2
    local v = self.focus or { screen = {}, items = {} }
    self.focus = v
    v.key, v.style, v.situation, v.role, v.density = geo.key, geo.style, geo.situation, geo.role, geo.density
    v.view, v.order, v.groups, v.smart, v.problems = geo.view, geo.order, geo.groups, geo.smart, geo.problems
    for k, value in pairs(geo.screen) do
        v.screen[k] = value
    end
    v.screen.W, v.screen.H, v.screen.CW = cw, ch, cw
    for id in pairs(v.items) do
        if not geo.items[id] then
            v.items[id] = nil
        end
    end
    for id, it in pairs(geo.items) do
        local o = v.items[id] or {}
        v.items[id] = o
        for _, f in ipairs(ITEM_FIELDS) do
            o[f] = it[f]
        end
        o.l, o.b, o.w, o.h = it.l, it.b, it.w, it.h
        if it.state == "shown" and it.l and it.w then
            if keep[id] then
                o.l, o.b = it.l - cl, it.b - cb
            else
                o.state = "hidden"
            end
        end
    end
    local crop = self.crop or {}
    crop.l, crop.b, crop.w, crop.h = cl, cb, cw, ch
    return v, crop
end

-- geo: Presets.Geometry(...). o: { design, smart, modules, labels, focus, anyClass (the combo points for every class) }.
function Object:Set(geo, o)
    o = o or {}
    self.geo, self.lastOpts = geo, o
    self.crop = nil
    if o.focus then
        -- what can be drawn as the real thing here (built now or one frame later); the rest is left out
        local keep = self.keep or {}
        self.keep = keep
        for k in pairs(keep) do
            keep[k] = nil
        end
        for id in pairs(realIds(self, geo, canDrawReal(), o.anyClass)) do
            keep[id] = true
        end
        geo, self.crop = focusGeo(self, geo, self.w, self.h, keep)
    end
    self.drawn = geo
    local combat = C.inCombat()
    if combat then
        -- drawn with places only: the setup window draws again after the combat (Setup.AfterCombat)
        if ns.Setup then ns.Setup.stale = true end
    end
    if not self.armed and not combat and canDrawReal() then
        arm(self)
    end
    local ids = realIds(self, geo, not combat and self.armed == true, o.anyClass)
    local blockOpts = self.blockOpts or {}
    self.blockOpts = blockOpts
    blockOpts.labels, blockOpts.design, blockOpts.smart, blockOpts.modules, blockOpts.skip = o.labels, o.design, o.smart,
        o.modules, ids
    blockOpts.quiet = true -- the blocks stay quieter than the real frames
    self.blocks:SetGeometry(geo, blockOpts)
    local W, H = geo.screen.W, geo.screen.H
    local k = self.blocks.drawW / W
    self.scale = k
    self.hud:SetSize(W, H)
    self.hud:SetScale(k)
    self.hud:Show()
    Stage.WithDesign(o.design, function()
        for _, unit in ipairs(UNITS) do
            local frame = self.real.units[unit]
            if ids[unit] then
                drawUnit(self, unit, geo.items[unit], H)
            elseif frame then
                frame:Hide()
            end
        end
        if ids.castbar_player then
            drawCast(self, geo.items.castbar_player, H)
        elseif self.real.cast then
            ns.Cast.SetPreview(self.real.cast, nil)
            self.real.cast:Hide()
        end
        if ids.classbar then
            drawCombo(self, geo.items.classbar, H)
        elseif self.real.combo then
            self.real.combo.frame:Hide()
        end
        if ids.actionbar1 then
            drawBar(self, geo.items.actionbar1, H)
        else
            self.barHolder:Hide()
        end
        for _, kind in ipairs({ "party", "raid" }) do
            if ids[kind] then
                drawGroup(self, kind, geo.items[kind], geo.groups[kind], H, geo.view.bracket)
            else
                self.groupHolder[kind]:Hide()
                if #self.real[kind] > 0 then
                    hideGroup(self.real[kind], 1)
                end
            end
        end
    end)
    local placed = self.blocks:Placed()
    self.placed = placed
    self.note:SetText(combat and next(ids) == nil and L("Im Kampf zeigt die Vorschau nur die Plätze.",
        "In combat the preview shows the places only.") or "")
    self.frame:Show()
end

-- Ends the previews of the group frames and the cast bar and hides the real frames; they are kept for the next :Set.
function Object:Release()
    for _, kind in ipairs({ "party", "raid" }) do
        if #self.real[kind] > 0 then
            hideGroup(self.real[kind], 1)
        end
        self.groupHolder[kind]:Hide()
    end
    if self.real.cast then
        ns.Cast.SetPreview(self.real.cast, nil)
        self.real.cast:Hide()
    end
    for _, frame in pairs(self.real.units) do
        frame:Hide()
    end
    if self.real.combo then
        self.real.combo.frame:Hide()
    end
    self.barHolder:Hide()
    self.hud:Hide()
end

-- Rectangles of the items in pixels of the drawing: { [id] = { x, y, w, h } } (blocks and real frames alike).
function Object:Placed()
    return self.placed or {}
end

-- The ids that are real frames in the last drawing.
function Object:RealIds()
    return self.realIds or {}
end

-- The number of real frames made so far (for tests: the stage reuses them).
function Object:FrameCount()
    local n = #self.real.party + #self.real.raid
    for _ in pairs(self.real.units) do
        n = n + 1
    end
    return n + (self.real.cast and 1 or 0) + (self.real.combo and 1 or 0) + #self.real.bar
end

-- One real player frame ------------------------------------------------------------------------------------------------------

local Sample = {}
Sample.__index = Sample

-- parent: the frame that holds the sample (a design tile); the frame is made on the first :Set that comes one frame after
-- the first request while the parent is still on the screen, out of combat. fallback: a frame shown instead while the real
-- frame is not drawn (the colour swatch of the tile); it is hidden whenever the real frame is drawn, also when the frame comes
-- one frame later.
function Stage.NewFrameSample(parent, fallback)
    return setmetatable({ parent = parent, fallback = fallback }, Sample)
end

local function showFallback(self, on)
    if self.fallback then
        self.fallback:SetShown(on)
    end
end

local function armSample(self)
    if self.arming then
        return
    end
    self.arming = true
    self.armKey = self.armKey or ("setup_sample_" .. tostring(self))
    ns.E.NextFrame(self.armKey, function()
        self.arming = false
        if self.parent:IsVisible() and self.wanted and not C.inCombat() then
            self.armed = true
            self:Set(self.wanted.design, self.wanted.it, self.wanted.maxW, self.wanted.maxH)
        end
    end)
end

-- design: the id drawn; it: { w, h, scale } (root units, size times scale); maxW, maxH: the room. The frame stands centred in
-- the parent at the size of the game, smaller only when it does not fit. Returns true when the real frame is drawn.
function Sample:Set(design, it, maxW, maxH)
    local wanted = self.wanted or {}
    self.wanted = wanted
    wanted.design, wanted.it, wanted.maxW, wanted.maxH = design, it, maxW, maxH
    local cfg = unitCfg("player")
    if not (it and cfg and canDrawReal()) then
        if self.frame then
            self.frame:Hide()
        end
        showFallback(self, true)
        return false
    end
    if not self.frame then
        if not self.armed or C.inCombat() then
            if not C.inCombat() then
                armSample(self)
            else
                if ns.Setup then ns.Setup.stale = true end
            end
            showFallback(self, true)
            return false
        end
        local frame = CreateFrame("Button", nil, self.parent)
        frame:Hide()
        frame:EnableMouse(false)
        ns.UF.Adopt(frame, "player", nil, cfg, UNIT_ELEMENTS, "unitframes.preview")
        frame:EnableMouse(false) -- the click belongs to the tile
        self.frame = frame
    end
    local frame = self.frame
    local s = (it.scale or 1) > 0 and it.scale or 1
    local fit = min(1, (maxW or it.w) / it.w, (maxH or it.h) / it.h)
    local w, h = it.w / s, it.h / s
    frame:SetScale(s * fit)
    frame:ClearAllPoints()
    frame:SetPoint("CENTER", self.parent, "CENTER", 0, 0)
    frame.zuiW, frame.zuiH = w, h
    frame:SetSize(w, h)
    self.scale = s * fit
    Stage.WithDesign(design, function()
        ns.UF.SetPreview(frame, Stage.Sample("player"))
        ns.UF.Restyle(frame, cfg)
    end)
    showFallback(self, false)
    return true
end

function Sample:Release()
    if self.frame then
        self.frame:Hide()
    end
end
