local ADDON, ns = ...

local C, D, L, Schema, NP = ns.C, ns.D, ns.L, ns.Schema, ns.NP



-- The preview strip of the nameplates page: one example plate built from the real blocks (NP.NewPlate, NP.Style), never bound
-- to a unit, in no list of the real plates, without events and without a read of the game. NP.NewPreviewPlate makes it,
-- NP.FillPreview fills its parts from a table of plain example data. What only the client's aura area can fill (the rows of
-- auras) is drawn with the same icons and the same layout (NP.NewPreviewAuras); the crowd control icon is one such icon.

local ROOT = "modules.nameplates."
local ICONS = "Interface\\Icons\\"
local HEIGHT = 187   -- tall enough for the default design to be shown at 1.4 times its size
local MARGIN = 8
local ZOOM = 2   -- the plate is shown up to twice as large
local SIDES = { "top", "bottom", "left", "right" }
local RAID_ROWS, RAID_COLUMNS, SKULL = 4, 4, 8
local OWN_GROUPS, BUFF_GROUPS = { "own" }, { "purge", "important" }

-- Example data ---------------------------------------------------------------------------------------------------------------

local function icon(name, duration, own)
    return { icon = ICONS .. name, duration = duration, count = 1, harmful = own ~= nil, own = own }
end

local DEBUFFS = { icon("Spell_Shadow_CurseOfSargeras", 15, true), icon("Spell_Shadow_ShadowWordPain", 12, true) }
local BUFFS = { icon("Spell_Holy_PowerWordShield", 20) }
local CONTROL = icon("Spell_Frost_ChainsOfIce", 8)
local DOTS = { { amount = 18, school = 32 }, { amount = 12, school = 4 } }

local function cast()
    return { name = L("Feuerball", "Fireball"), icon = ICONS .. "Spell_Fire_FlameBolt", duration = 3, progress = 0.55,
        interruptible = true }
end

-- The plain example data of the kinds beyond the core (what their Preview functions read). A missing field is the "unknown" look.
local function widgetSample(into)
    into.threat, into.threatPercent, into.threatValue, into.otherTank = "aggro", 85, 420000, true
    into.targetOfTarget, into.targetIsPlayer, into.focus, into.inRange = "Kaelwyn", true, true, false
    into.power, into.powerToken, into.absorb = 0.6, "MANA", 25
    into.guild, into.questProgress, into.combat, into.pvp, into.role = L("Die Wache", "The Watch"), "2/5", true, true, "TANK"
    into.mouseover, into.aggro = true, true
    return into
end

-- state: nil | "target" | "cast" | "elite" | "control" | "dots" | "quest" | "all" ("all": the target, an uninterruptible cast, a boss and
-- low health, so that every effect shows). The settings page asks for the first six; "all" is for plates that carry a design.
-- unknown: the fields of the kinds beyond the core are left out (every one of them shows nothing).
local function sampleFor(state, unknown)
    local all = state == "all"
    local sample = { name = "Gorvath", level = 60, health = all and 30 or 70, healthMax = 100, current = 840000, missing = 360000,
        quest = state == "quest" or all, debuffs = DEBUFFS, buffs = BUFFS, target = state == "target" or all,
        cast = (state == "cast" or all) and cast() or nil, castTarget = "Kaelwyn",
        classification = (state == "elite" and "elite") or (all and "worldboss") or nil,
        control = (state == "control" or all) and CONTROL or nil, dots = (state == "dots" or all) and DOTS or nil }
    if all and sample.cast then
        sample.cast.interruptible = false
    end
    if not unknown then
        widgetSample(sample)
    end
    return sample
end

-- The example data for a plate that carries a design (P.previewDesign); `unknown` leaves out the data of the new kinds.
function NP.PreviewSample(state, unknown)
    return sampleFor(state, unknown == true)
end

-- The rows of auras --------------------------------------------------------------------------------------------------------------

-- The stand-in of an aura display on the example plate: the same normalised spec, the same flow (so the rows have the size and
-- the places of the real ones), icons filled with example data, no unit and no client container.
local Rows = {}
Rows.__index = Rows

local function groupFor(spec, keys)
    for i = 1, spec.ng do
        local group = spec.groups[i]
        for j = 1, #keys do
            if group.key == keys[j] then
                return group
            end
        end
    end
    return nil
end

function Rows:Place()
    local a = self.anchor
    if a and a.rel then
        self.frame:ClearAllPoints()
        self.frame:SetPoint(ns.Auras.Corner(self.spec.growth), a.rel, a.point, a.x, a.y)
    end
end

function Rows:Size()
    return self.width, self.height
end

function Rows:SetAnchor(relativeTo, relativePoint, x, y)
    local a = self.anchor
    if not a then
        a = {}
        self.anchor = a
    end
    a.rel, a.point, a.x, a.y = relativeTo, relativePoint, x or 0, y or 0
    self:Place()
end

local function put(self, list, group)
    if not (group and list) then
        return
    end
    local Auras, spec = ns.Auras, self.spec
    for i = 1, #list do
        if group.pn >= group.max then
            break
        end
        local index = group.pn + 1
        local one = group.icons[index]
        if not one then
            one = Auras.NewIcon(self.frame, group.size)
            group.icons[index] = one
        end
        Auras.StyleIcon(one, spec, group.size)
        Auras.FillPreview(one, list[i], spec)
        one:Show()
        group.pn = index
    end
end

-- Draws the example auras: the debuffs in the row of the own debuffs, the buffs in the first buff row that is switched on.
function Rows:Render()
    local Auras, spec = ns.Auras, self.spec
    local groups = spec.groups
    for g = 1, #groups do
        groups[g].pn = 0
    end
    put(self, self.debuffs, groupFor(spec, OWN_GROUPS))
    put(self, self.buffs, groupFor(spec, BUFF_GROUPS))
    for g = 1, #groups do
        local icons = groups[g].icons
        for i = groups[g].pn + 1, #icons do
            icons[i]:Hide()
        end
    end
    Auras.Flow(spec, true, self.frame, "pn")
end

function Rows:SetItems(debuffs, buffs)
    self.debuffs, self.buffs = debuffs, buffs
    self:Render()
end

function Rows:Restyle(raw)
    local Auras = ns.Auras
    self.spec = Auras.Normalize(raw, self.spec)
    local w, h = Auras.Flow(self.spec, false, nil, "max")
    self.frame:SetSize(w, h)
    self.width, self.height = w, h
    self:Place()
    self:Render()
end

function Rows:Suspend()
    self.frame:Hide()
end

function NP.NewPreviewAuras(P)
    local rows = setmetatable({ frame = CreateFrame("Frame", nil, P), width = 1, height = 1 }, Rows)
    rows:Restyle(NP.AuraSpec(P))
    return rows
end

-- The example plate ----------------------------------------------------------------------------------------------------------

local function followParentScale(P)
    P:SetIgnoreParentScale(false)
    return true
end

-- A plate that is a hostile bar plate of no unit: it takes the scale of its parent (the canvas of the strip), lives in no pool
-- and no list of the module and gets no event.
function NP.NewPreviewPlate(parent)
    local P = NP.NewPlate()
    P.preview = true
    P.ignoreScale = false
    if type(P.SetIgnoreParentScale) == "function" then
        C.guard("plates.scale", followParentScale, P)
    end
    P:SetParent(parent)
    P.mode, P.hostile = "bar", true
    return P
end

local function short(n)
    if n >= 1000000 then
        return string.format("%.1fM", n / 1000000)
    elseif n >= 1000 then
        return string.format("%dK", n / 1000)
    end
    return string.format("%d", n)
end

local function healthLabel(sample, format)
    local percent = string.format("%d%%", sample.health * 100 / sample.healthMax)
    if format == "current" then
        return short(sample.current)
    elseif format == "both" then
        return short(sample.current) .. " " .. percent
    elseif format == "deficit" then
        return "-" .. short(sample.missing)
    end
    return percent
end

local function fillClass(P, kind)
    local Class = ns.UF and ns.UF.Class
    if P.classOn and kind and Class then
        local r, g, b = Class.Colors(kind)
        local lines = P.classFrame.lines
        for i = 1, #SIDES do
            lines[SIDES[i]]:SetColorTexture(r, g, b, 1)
        end
        Class.SetBadge(P.classBadge, kind)
        P.classBadge:Show()
        P.classFrame:Show()
        P.classKind, P.classShown = kind, true
        NP.PlaceName(P)
    else
        NP.ClearClass(P)
    end
end

local function fillLevel(P, sample)
    if not P.showLevel then
        return
    end
    local mark = (sample.classification and not P.classKind) and "+" or ""
    P.levelText:SetText(sample.level .. mark)
    P.levelText:SetTextColor(D.color("text"))
end

-- The plan a preview plate shows when it carries a design of its own (P.previewDesign, compiled): the parts then decide what the
-- picture holds. nil without one (the flat settings decide, as ever).
local function designPlan(P)
    if type(P.previewDesign) == "table" and P.previewProblem == nil and P.plan and P.plan.id == P.previewDesign.id then
        return P.plan
    end
    return nil
end

-- The first enabled, visible part of a kind in the plan and its rect (nil when the plan has none).
local function partOf(P, plan, kind)
    local widgets = plan.widgets
    for i = 1, #widgets do
        local inst = widgets[i]
        if inst.kind == kind and inst.enabled and inst.visible then
            local rect = P.rects and P.rects[inst.id]
            if rect and rect.shown then
                return inst, rect
            end
        end
    end
    return nil
end

local function fillControl(P, db, sample)
    local Auras = ns.Auras
    local one = P.previewCC
    local plan = designPlan(P)
    local ccInst, ccRect
    if plan then
        ccInst, ccRect = partOf(P, plan, "crowdControl")
    end
    local wanted = plan and ccInst ~= nil or (not plan and db.pvpAuras == true)
    if sample.control and P.aurasOn and P.hostile and wanted and P.ccPlace then
        local size = ccRect and ccRect.w or NP.clamp(db.auras and db.auras.crowdSize, 32, 14, 64)
        if not one then
            one = Auras.NewIcon(P, size)
            P.previewCC = one
        end
        local spec = { showTime = true, showStacks = false, dispelBorder = false, tooltips = false, cancelable = false,
            expiry = Auras.ExpiryMode() }
        one:SetFrameLevel(P:GetFrameLevel() + 11)
        Auras.StyleIcon(one, spec, size)
        Auras.FillPreview(one, sample.control, spec)
        local at = P.ccPlace
        one:ClearAllPoints()
        one:SetPoint(at.point, P, at.relPoint, at.x, at.y)
        one:Show()
    elseif one then
        one:Hide()
    end
end

local function fillDots(P, db, sample)
    local Dots = ns.Dots
    local W = Dots and Dots.Widget
    local w = P.dotW
    local plan = designPlan(P)
    local wanted = sample.dots and (plan == nil or partOf(P, plan, "dotForecast") ~= nil)
    if wanted and W and Dots.Active() then
        if not w then
            w = W.New(P, P.bar, { place = "right", kind = "stage", iconLevel = P:GetFrameLevel() + 16,
                numKey = "plateNumber", shiftX = P.dotShift })
            if not w then
                return
            end
            P.dotW = w
            W.Size(w, NP.BaseSize(P))
            W.Style(w)
        end
        W.Preview(w, sample.health, sample.healthMax, Dots.Sample(sample.dots))
    elseif w and w.on then
        W.Hide(w)
    end
end

-- The kinds of the plan that have a preview fill (the legacy design has none): each one runs inside the guard of its kind, with
-- the element NP.Style made for it. Nothing is bound and nothing asks the client.
local function fillKinds(P, sample)
    local plan, handles = P.plan, P.handles
    if not (plan and handles) then
        return
    end
    local widgets = plan.widgets
    for i = 1, #widgets do
        local inst = widgets[i]
        local spec = NP.Widgets.Get(inst.kind)
        local handle = handles[inst.id]
        if spec.Preview and handle then
            C.guard(spec.guardKey, spec.Preview, P, handle, inst, sample)
        end
    end
end

-- Fills the parts of the example plate (after NP.Style) from `sample`. Reads no unit and no client data.
function NP.FillPreview(P, sample)
    local db = NP.M.db
    local C_ON, C_OFF = C.ALPHA_ON, C.ALPHA_OFF
    P.bar:SetShown(true)
    D.barColor(P.bar, D.tint(D.color("danger")))
    D.setBar(P.bar, sample.health, sample.healthMax)

    if P.showName then
        P.nameText:SetText(sample.name)
        local mode = P.nameColorMode
        P.nameText:SetTextColor(D.color(mode == "white" and "white" or (mode == "reaction" and "danger" or "text")))
    end
    fillClass(P, sample.classification)
    fillLevel(P, sample)
    if P.showHealthText then
        local plan = designPlan(P)
        local inst = plan and partOf(P, plan, "healthText")
        P.healthText:SetText(healthLabel(sample, inst and inst.options.format or db.healthText))
        P.healthText:SetTextColor(D.color("text"))
    end
    if P.raidOn then
        P.raidIcon:SetSpriteSheetCell(SKULL, RAID_ROWS, RAID_COLUMNS)
        P.raidIcon:Show()
    end
    P.quest:SetShown(P.questOn == true and sample.quest == true)

    -- the target: highlight, the larger plate; the plates that are not the target are dimmed
    local target = sample.target == true
    P.hl:SetAlpha(target and C_ON or C_OFF)
    local grow = target and P.tscale > 1.0001
    if P.scaledUp ~= grow then
        P.scaledUp = grow
        NP.ApplyScale(P)
    end
    P:SetAlpha(target and 1 or P.dim)

    -- the cast bar and the target of the spell
    local bar = P.cast
    if bar and ns.Cast then
        ns.Cast.SetPreview(bar, (P.castOn and sample.cast) or nil)
    end
    if P.castTarget then
        P.castTarget:SetText((P.castTargetOn and sample.cast) and sample.castTarget or "")
    end

    if P.auras and P.aurasOn then
        P.auras:SetItems(sample.debuffs, sample.buffs)
    end
    fillControl(P, db, sample)
    fillDots(P, db, sample)
    fillKinds(P, sample)
end

-- The strip ---------------------------------------------------------------------------------------------------------------------

local function dotsAvailable()
    local Dots = ns.Dots
    if not (Dots and Dots.Widget and Dots.Sample and Dots.Active and Dots.Active()) then
        return false
    end
    local profile = ns.DB.profile
    local cfg = profile and profile.modules and profile.modules.dots
    return type(cfg) == "table" and cfg.plates ~= false
end

-- True when the performance level leaves out a block that is switched on (the times of the cast bar and of the auras are
-- options of their blocks and do not count).
local function levelHides(db, detail)
    if detail >= 2 then
        return false
    end
    local cb, au = db.castbar or {}, db.auras or {}
    return db.showLevel == true or (db.healthText or "percent") ~= "none" or cb.enabled == true
        or (au.debuffs or "own") ~= "off" or au.removable == true or au.important == true or db.pvpAuras == true
        or db.questMark == true or db.highlightElite == true or db.hoverHighlight == true
end

local function build(stage)
    assert(NP.M and NP.M.db, "nameplate settings are not loaded")
    stage.plate = NP.NewPreviewPlate(stage.canvas)
    local note = D.text(stage.frame, "body", "tiny")
    note:SetPoint("BOTTOMLEFT", stage.frame, "BOTTOMLEFT", 2, 0)
    note:SetText(L("Die Leistungsstufe blendet Teile aus.", "The performance level hides some parts."))
    note:Hide()
    stage.levelNote = note
    local zoom = D.text(stage.frame, "body", "tiny")
    zoom:SetPoint("BOTTOMRIGHT", stage.frame, "BOTTOMRIGHT", -2, 0)
    zoom:Hide()
    stage.scaleNote = zoom
    D.register(stage.frame, function()
        note:SetTextColor(D.color("muted"))
        zoom:SetTextColor(D.color("muted"))
        zoom:SetAlpha(0.7)
    end)
    note:SetTextColor(D.color("muted"))
    zoom:SetTextColor(D.color("muted"))
    zoom:SetAlpha(0.7)
end

-- "Enlarged ×1.5": one decimal, none when it is whole
local function zoomText(scale)
    local number = string.format("%.1f", scale):gsub("%.0$", "")
    if L("de", "en") == "de" then
        number = number:gsub("%.", ",")
    end
    return L("Vergrößert ×", "Enlarged ×") .. number
end

local function update(stage, state)
    local P, note = stage.plate, stage.levelNote
    local db = NP.M and NP.M.db
    if not db then
        P:Hide()
        note:Hide()
        return
    end
    if state == "dots" and not dotsAvailable() then
        state = nil
    end
    NP.Style(P)
    local sample = sampleFor(state)
    sample.quest = true -- (the strip of the settings page always shows its quest mark when the setting is on)
    NP.FillPreview(P, sample)
    local detail = ns.Perf.k.plateDetail
    note:SetShown(detail < 3 and levelHides(db, detail))

    -- the plate is as large as its settings make it (the target at its enlarged size at most), shown up to ZOOM times larger
    -- as far as the strip allows, smaller when the strip is too small for it
    local scale = P.pscale or 1
    local biggest = NP.clamp(db.scale, 1, 0.5, 2) * (P.tscale or 1)
    local w, h = NP.BaseSize(P)
    local left, right, top, bottom = P.extL or 0, P.extR or 0, P.extT or 0, P.extB or 0
    -- the room for the number of the forecast on the right is only kept while the forecast is shown
    if not (state == "dots" and P.dotW and P.dotW.on) and (P.dotPlace == "right" or P.dotPlace == "above") then
        local reach = P.dotShift or 0
        if P.questOn and P.quest and P.quest:IsShown() then
            local _, _, _, x = P.quest:GetPoint(1)
            reach = math.max(reach, (x or 0) + (P.quest:GetWidth() or 0))
        end
        right = math.min(right, math.max(reach, 0))
    end
    local canvas, zoom = stage:Fit((left + w + right) * biggest + 2 * MARGIN, (bottom + h + top) * biggest + 2 * MARGIN, ZOOM)
    stage.scaleNote:SetText(zoomText(zoom))
    stage.scaleNote:SetShown(zoom > 1.0001 and zoomText(zoom) ~= zoomText(1))
    P:ClearAllPoints()
    -- offsets count in the scale of the plate
    P:SetPoint("CENTER", canvas, "CENTER", (left - right) / 2, (bottom - top) / 2)
    P:Show()
    return scale
end

local function parts(stage)
    local P = stage.plate
    local list = {
        { frame = P.bar, path = ROOT .. "width" },
        { frame = P.nameText, path = ROOT .. "name.position" },
        { frame = P.levelText, path = ROOT .. "showLevel" },
        { frame = P.healthText, path = ROOT .. "healthText" },
    }
    if P.cast then
        list[#list + 1] = { frame = P.cast, path = ROOT .. "castbar.position" }
    end
    if P.auras then
        list[#list + 1] = { frame = P.auras.frame, path = ROOT .. "auras.position" }
    end
    if P.previewCC then
        list[#list + 1] = { frame = P.previewCC, path = ROOT .. "auras.crowdPosition" }
    end
    list[#list + 1] = { frame = P.raidIcon, path = ROOT .. "raidTargetPosition" }
    if P.dotW then
        list[#list + 1] = { frame = P.dotW.num, page = "dots" }
    end
    return list
end

local function release(stage)
    local P = stage.plate
    if P then
        P:Hide()
        stage.levelNote:Hide()
    end
end

-- The chips: the forecast chip exists only while the forecast can show on plates.
local CHIPS = {
    { "target", L("Ziel", "Target") },
    { "cast", L("Zaubert", "Casting") },
    { "elite", L("Elite", "Elite") },
    { "control", L("Kontrolle", "Control") },
}

local spec = {
    height = HEIGHT,
    build = build,
    update = update,
    parts = parts,
    release = release,
}

setmetatable(spec, { __index = function(_, key)
    if key == "states" then
        local list = {}
        for i = 1, #CHIPS do
            list[i] = CHIPS[i]
        end
        if dotsAvailable() then
            list[#list + 1] = { "dots", L("Mit DoT", "With DoT") }
        end
        return list
    end
    return nil
end })

Schema.Preview("nameplates", spec)
