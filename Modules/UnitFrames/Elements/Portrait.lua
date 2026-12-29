local ADDON, ns = ...

local C, D, UF, Pixel = ns.C, ns.D, ns.UF, ns.Pixel

local UnitClass, UnitIsPlayer, UnitGUID, UnitIsUnit, GetTime = UnitClass, UnitIsPlayer, UnitGUID, UnitIsUnit, GetTime
local SetPortraitTexture = SetPortraitTexture
local secret = C.secret
local px = Pixel.px
local Identity = ns.Identity

-- Portrait: nothing, the class icon, or the unit itself. The unit is shown as a 3D model (PlayerModel:SetUnit needs a
-- declassified unit identity and raises without it, e.g. under the dungeon map restriction); when the model refuses
-- the unit, SetPortraitTexture shows the 2D portrait (no identity precondition, Blizzard's own frames use it); when
-- that fails too, the class icon (readable player class) or the neutral glyph. A refusal concerns one unit at one
-- moment, so nothing is switched off for the session: the next unit change tries the model again.
-- SetUnit restarts the model's animation, so a full update (frames without unit events get one four times a second)
-- only sets the model again when the unit is another one. A 2D portrait has no animation and follows every tick.

local UNKNOWN_GAP = 5 -- seconds between two model attempts while the unit's identity cannot be read
local LOG_LIMIT = 3   -- logged failures per kind; the diagnostics page needs a hint, not a flood

local ATLAS = {}
for _, class in ipairs({ "WARRIOR", "PALADIN", "PRIEST", "SHAMAN", "DRUID", "ROGUE", "MAGE", "WARLOCK", "HUNTER" }) do
    ATLAS[class] = "classicon-" .. class:lower() -- GetClassAtlas(className) of Blizzard_SharedXML
end

local logged = { model = 0, face = 0, mask = 0 }

local function logFailure(kind, err)
    if logged[kind] < LOG_LIMIT then
        logged[kind] = logged[kind] + 1
        C.LogFailure("uf.portrait." .. kind, err)
    end
end

-- Round shape and ring (theme.portraitShape, theme.portraitRing). Only textures are masked: the class icon, the 2D
-- portrait and the round backdrop. The 3D model cannot be masked, so while it is shown the portrait stays square and
-- has no ring. One mask per portrait, created on first use; a change of the shape removes or adds it again on the same
-- textures, so masks never pile up. All of this touches children of the unit frame only (no protected call).
local MASK_WRAP = "CLAMPTOBLACKADDITIVE"

local function maskOf(frame)
    local mask = frame.zuiPortraitMask
    if mask == nil then
        local box = frame.zuiPortrait
        local ok, made = pcall(function()
            local m = box:CreateMaskTexture()
            m:SetTexture(D.tex.PortraitMask, MASK_WRAP, MASK_WRAP)
            m:SetAllPoints(box)
            return m
        end)
        if ok and made then
            mask = made
        else
            mask = false -- no mask support: the portrait stays square
            logFailure("mask", made)
        end
        frame.zuiPortraitMask = mask
    end
    return mask or nil
end

local function maskedTextures(frame)
    local box = frame.zuiPortrait
    local disc = frame.zuiPortraitDisc
    if not disc then
        disc = box:CreateTexture(nil, "BACKGROUND", nil, -6)
        disc:SetAllPoints(box)
        disc:SetTexture(D.tex.white)
        disc:Hide()
        frame.zuiPortraitDisc = disc
    end
    return { frame.zuiPortraitIcon, frame.zuiPortraitFace, disc }
end

-- Puts the mask on (or takes it off) icon, face and disc. True when the portrait is masked afterwards.
local function setMasked(frame, on)
    if (frame.zuiPortraitMasked == true) == on then
        return on
    end
    local mask = maskOf(frame)
    if not mask then
        return false
    end
    local ok, err = pcall(function()
        local textures = maskedTextures(frame)
        for i = 1, #textures do
            if on then
                textures[i]:AddMaskTexture(mask)
            else
                textures[i]:RemoveMaskTexture(mask)
            end
        end
    end)
    if not ok then
        logFailure("mask", err)
        return false
    end
    frame.zuiPortraitMasked = on
    return on
end

-- The socket art of the active design family (Design/VisualDesigns.lua Style(...).socket), or nil: legacy, raid, another unit.
-- Second value: whether the family has a plate of its own (not modern); modern only swaps the dark rim for its socket ring.
local function socketOf(frame)
    local geo, VD = frame.zuiGeo, ns.VisualDesigns
    local view = geo and geo.design
    if not view or not VD then
        return nil
    end
    local spec = VD.Style(view, "border", "normal")
    if not spec or not spec.socket or type(spec.socket.texture) ~= "string" then
        return nil
    end
    return spec.socket, view.family ~= "modern"
end

local WHITE = { 1, 1, 1, 1 }

local function clamp01(v)
    v = type(v) == "number" and v or 1
    return v < 0 and 0 or (v > 1 and 1 or v)
end

-- The standard ring (accent, class); the family has its socket instead.
local function ringTexture(frame)
    local tex = frame.zuiPortraitRingTex
    local want = D.tex.PortraitRing
    if frame.zuiPortraitRingPath == want then
        return
    end
    tex:SetTexture(want)
    frame.zuiPortraitRingPath = want
    frame.zuiPortraitRingSig = nil -- paint again
end

local function paintRing(frame, mode)
    ringTexture(frame)
    local key = frame.zuiPortraitKey
    local class = mode == "class" and key ~= nil and key ~= "neutral" and key or nil
    -- beside the pill the ring takes the colour of an elite, rare or boss unit, so the medallion and the inner line
    -- of the pill read as one piece (the rectangular outline of the classification is not drawn there)
    local kind = frame.zuiGeo and frame.zuiGeo.round and frame.zuiClassKind or nil
    local sig = kind and ("kind|" .. kind) or class and ("class|" .. class) or "theme"
    if sig == frame.zuiPortraitRingSig then
        return
    end
    frame.zuiPortraitRingSig = sig
    local r, g, b
    if kind then
        r, g, b = UF.Class.Colors(kind)
    elseif class then
        r, g, b = D.classColor(class)
    else
        r, g, b = D.color("accent")
    end
    frame.zuiPortraitRingTex:SetVertexColor(r, g, b, 1)
end

-- The socket of a family plate: always visible with a round portrait. The ring setting only colours its inner bevel: the class
-- colour ("class"), the accent ("theme"), else the line colour of the family; a classification (elite, rare, boss) colours it in
-- every setting. The socket sprite itself keeps its colours.
local function paintSocket(frame, ring, spec)
    local line = frame.zuiPortraitSockLine
    if not spec.line then
        return
    end
    local key = frame.zuiPortraitKey
    local kind = frame.zuiClassKind
    local class = ring == "class" and key ~= nil and key ~= "neutral" and key or nil
    -- the opacity of the edges (high contrast: opaque) is the alpha of the bevel
    local alpha = D.surfaceAlpha(ns.Theme.borderAlpha)
    local sig = (kind and ("kind|" .. kind) or class and ("class|" .. class) or ("ring|" .. ring)) .. "|" .. alpha
    if sig == frame.zuiPortraitSockSig then
        return
    end
    frame.zuiPortraitSockSig = sig
    local r, g, b, a
    if kind then
        r, g, b = UF.Class.Colors(kind)
    elseif class then
        r, g, b = D.classColor(class)
    elseif ring == "theme" then
        r, g, b = D.color("accent")
    else
        local c = spec.lineColor or { 1, 1, 1, 1 }
        r, g, b, a = c[1], c[2], c[3], c[4]
    end
    line:SetVertexColor(r, g, b, (a or 1) * alpha)
end

-- The line of the portrait of a family with an identity (Design/Identity.lua): the ring setting alone decides, no round shape
-- needed. off: hidden; theme: the line colour of the family; class: the class colour when readable, else the line colour.
local function paintIdentityLine(frame)
    local tex = frame.zuiIdPortLine
    local view = frame.zuiGeo.design
    if not tex or not view then
        return
    end
    local ring = UF.PortraitRing(frame)
    if ring == "off" then
        tex:SetShown(false)
        return
    end
    local line = Identity.Of(view, frame.zuiIdArt).line
    local c = line and line.color or WHITE
    local r, g, b = c[1], c[2], c[3]
    local key = frame.zuiPortraitKey
    if ring == "class" and key ~= nil and key ~= "neutral" then
        r, g, b = D.classColor(key)
    end
    local a = (c[4] or 1) * D.surfaceAlpha(clamp01(view.settings.borderAlpha))
    local sig = r + g * 3 + b * 7 + a * 11
    tex:SetShown(true)
    if frame.zuiIdPLineSig ~= sig then
        frame.zuiIdPLineSig = sig
        tex:SetVertexColor(r, g, b, a)
    end
end

-- The ring (or the socket of a family) again after the classification of the unit changed or a design change: the socket takes
-- the place of the dark rim, the family needs no ring of the standard kind.
function UF.RefreshPortraitRing(frame)
    local geo = frame.zuiGeo
    if geo and geo.identity then
        paintIdentityLine(frame)
        return
    end
    local holder = frame.zuiPortraitRingFrame
    if not (holder and holder:IsShown()) then
        return
    end
    local spec, plated = socketOf(frame)
    local sock, line = frame.zuiPortraitSock, frame.zuiPortraitSockLine
    frame.zuiPortraitRimTex:SetShown(spec == nil)
    if spec then
        if frame.zuiPortraitSockPath ~= spec.texture then
            frame.zuiPortraitSockPath = spec.texture
            sock:SetTexture(spec.texture)
        end
        -- the socket is the edge of the disc of a family: it follows the opacity of the edges (modern keeps its ring as it was)
        local sockAlpha = plated and D.surfaceAlpha(ns.Theme.borderAlpha) or 1
        if frame.zuiPortraitSockAlpha ~= sockAlpha then
            frame.zuiPortraitSockAlpha = sockAlpha
            sock:SetVertexColor(1, 1, 1, sockAlpha)
        end
        sock:Show()
        local lineOn = plated and type(spec.line) == "string"
        if lineOn then
            if frame.zuiPortraitSockLinePath ~= spec.line then
                frame.zuiPortraitSockLinePath = spec.line
                line:SetTexture(spec.line)
                frame.zuiPortraitSockSig = nil
            end
            line:Show()
        else
            line:Hide()
        end
    else
        sock:Hide()
        line:Hide()
    end
    local ring = UF.PortraitRing(frame)
    frame.zuiPortraitRingTex:SetShown(ring ~= "off" and not plated)
    if plated and spec then
        paintSocket(frame, ring, spec)
    elseif ring ~= "off" then
        paintRing(frame, ring)
    end
end

-- The ground of the portrait of a family with an identity: the shape of the portrait in the body colour, in the opacity of the body
-- (full while the 3D model is shown, which needs a ground).
local function paintBack(frame)
    local back, view = frame.zuiIdBack, frame.zuiGeo.design
    local id = view and Identity.Of(view, frame.zuiIdArt)
    local c = id and id.body
    if not back then
        return
    end
    if not c then
        back:Hide()
        return
    end
    back:SetVertexColor(c[1], c[2], c[3], frame.zuiPortraitMode == "model" and 1 or D.surfaceAlpha(clamp01(view.settings.bgAlpha)))
end

-- A family with an identity gives the portrait its own shape (the mask file of the recipe, Layout): no round mask, no disc, no ring.
local function lookIdentity(frame)
    local box = frame.zuiPortrait
    if frame.zuiPortraitMasked then
        setMasked(frame, false)
    end
    if frame.zuiPortraitBare ~= true then
        frame.zuiPortraitBare = true
        box.zuiPanel:SetBodyShown(false)
    end
    if frame.zuiPortraitRound ~= false then
        frame.zuiPortraitRound = false
        if frame.zuiPortraitDisc then
            frame.zuiPortraitDisc:Hide()
        end
    end
    if frame.zuiPortraitRingFrame then
        frame.zuiPortraitRingFrame:Hide()
    end
    paintBack(frame)
    UF.RefreshPortraitRing(frame)
end

-- The look that goes with the shape, the visible mode and the ring: called when the mode or the style changes.
local function look(frame)
    local style, box = frame.zuiPortraitStyle, frame.zuiPortrait
    local geo = frame.zuiGeo
    if geo and geo.identity then
        lookIdentity(frame)
        return
    end
    local shape = style ~= nil and style ~= "none" and UF.PortraitShape(frame) == "round" and setMasked(frame, true)
    if not shape then
        setMasked(frame, false)
    end
    local mode = frame.zuiPortraitMode or (style == "model" and "model" or "icon")
    local round = shape and mode ~= "model" or false
    -- a square portrait on a family plate has no frame of its own either: the plate and its divider are the frame
    local bare = round or (frame.zuiGeo ~= nil and frame.zuiGeo.plated == true)
    if frame.zuiPortraitBare ~= bare then
        frame.zuiPortraitBare = bare
        box.zuiPanel:SetBodyShown(not bare)
    end
    if frame.zuiPortraitRound ~= round then
        frame.zuiPortraitRound = round
        local disc = frame.zuiPortraitDisc
        if disc then
            local r, g, b = D.color("raised")
            disc:SetVertexColor(r, g, b, D.surfaceAlpha(ns.Theme.bgAlpha))
            disc:SetShown(round)
        end
    end
    -- the frame of the medallion: always the dark outer edge (so the disc does not fray), and, with a ring, the ring
    -- band in its colour inside it; both scale with the diameter
    if not round then
        if frame.zuiPortraitRingFrame then
            frame.zuiPortraitRingFrame:Hide()
        end
        return
    end
    if not frame.zuiPortraitRingFrame then
        local holder = CreateFrame("Frame", nil, box)
        holder:SetAllPoints(box)
        holder:SetFrameLevel(box:GetFrameLevel() + 2) -- above the model (+1), below the texts of the frame (+20)
        local rim = holder:CreateTexture(nil, "OVERLAY", nil, 0)
        rim:SetAllPoints(holder)
        rim:SetTexture(D.tex.PortraitRim)
        local tex = holder:CreateTexture(nil, "OVERLAY", nil, 1)
        tex:SetAllPoints(holder)
        tex:SetTexture(D.tex.PortraitRing)
        -- the socket of a family plate (instead of the rim) and its tintable inner bevel
        local sock = holder:CreateTexture(nil, "OVERLAY", nil, 0)
        sock:SetAllPoints(holder)
        sock:Hide()
        local sockLine = holder:CreateTexture(nil, "OVERLAY", nil, 1)
        sockLine:SetAllPoints(holder)
        sockLine:Hide()
        frame.zuiPortraitRingFrame, frame.zuiPortraitRingTex, frame.zuiPortraitRimTex = holder, tex, rim
        frame.zuiPortraitSock, frame.zuiPortraitSockLine = sock, sockLine
    end
    frame.zuiPortraitRingFrame:Show()
    UF.RefreshPortraitRing(frame)
end

-- Exactly one of model, 2D portrait and icon is visible.
local function setMode(frame, mode)
    frame.zuiPortraitMode = mode
    local model, face = frame.zuiPortraitModel, frame.zuiPortraitFace
    if model then
        model:SetShown(mode == "model")
    end
    if face then
        face:SetShown(mode == "face")
    end
    frame.zuiPortraitIcon:SetShown(mode == "icon")
    look(frame)
end

-- Comparisons with "player" and "target" stay readable where a third token's identity is restricted: a frame token
-- that is one of them is read through that token.
local OTHERS = { "player", "target" }

local function source(unit)
    if unit == "player" or unit == "target" then
        return unit
    end
    for i = 1, #OTHERS do
        local same = UnitIsUnit(unit, OTHERS[i])
        if not secret(same) and same == true then
            return OTHERS[i]
        end
    end
    return unit
end

local function classIcon(frame, unit)
    local icon = frame.zuiPortraitIcon
    local _, class = UnitClass(unit)
    local isPlayer = UnitIsPlayer(unit)
    local key = "neutral"
    if not secret(class) and not secret(isPlayer) and class and isPlayer and ATLAS[class] then
        key = class
    end
    if key ~= frame.zuiPortraitKey then
        frame.zuiPortraitKey = key
        if key == "neutral" then
            D.setIcon(icon, "units")
        else
            icon:SetTexCoord(0, 1, 0, 1)
            icon:SetAtlas(ATLAS[key])
        end
    end
end

-- The 3D model of a family with an identity sits in the model rectangle of the recipe (inside the shape of the portrait); the model
-- cannot be masked. Otherwise it fills the portrait box.
local function placeModel(frame)
    local model, geo = frame.zuiPortraitModel, frame.zuiGeo
    if not model then
        return
    end
    local box = geo and geo.identity and frame.zuiIdBox
    if box and box.model.shown then
        local mb, pb = box.model, box.portrait
        model:ClearAllPoints()
        model:SetPoint("TOPLEFT", frame.zuiPortrait, "TOPLEFT", mb.l - pb.l, -(mb.t - pb.t))
        model:SetSize(mb.w, mb.h)
        frame.zuiIdModelPlaced = true
    elseif frame.zuiIdModelPlaced then
        frame.zuiIdModelPlaced = nil
        model:ClearAllPoints()
        model:SetAllPoints(frame.zuiPortrait)
    end
end

-- The view on the head. SetUnit resets the camera of the model, and a model that is still loading takes its camera only once
-- it is there (seen on the small target of target: the chest instead of the head), so the view is set again after both.
local function headView(model)
    pcall(model.SetPortraitZoom, model, 1)
end

local function createModel(frame)
    local model = CreateFrame("PlayerModel", nil, frame.zuiPortrait)
    model:SetAllPoints(frame.zuiPortrait)
    model:SetFrameLevel(frame.zuiPortrait:GetFrameLevel() + 1)
    headView(model)
    pcall(model.SetScript, model, "OnModelLoaded", headView)
    frame.zuiPortraitModel = model
    if frame.zuiGeo and frame.zuiGeo.identity then
        placeModel(frame)
    end
    return model
end

local function trySetModel(frame, unit)
    local model = frame.zuiPortraitModel
    if not model then
        local ok, made = pcall(createModel, frame)
        if not ok then
            logFailure("model", made)
            return false
        end
        model = made
    end
    local ok, res = pcall(model.SetUnit, model, unit)
    if not ok then
        logFailure("model", res)
    end
    headView(model)
    return ok and res == true
end

local function trySetFace(frame, unit)
    local face = frame.zuiPortraitFace
    if not face or not SetPortraitTexture then
        return false
    end
    -- no engine mask: the portrait is square, or the round shape masks it with its own circle (look)
    local ok, err = pcall(SetPortraitTexture, face, unit, true)
    if not ok then
        logFailure("face", err)
    end
    return ok
end

-- The readable identity of the unit, or nil.
local function identity(unit)
    local ok, guid = pcall(UnitGUID, unit)
    if not ok or guid == nil or secret(guid) then
        return nil
    end
    return guid
end

-- Whether the unit is "player" / "target" as a number (bit 1: player, bit 2: target), nil while one answer is secret.
local function signature(unit)
    local bits = 0
    for i = 1, #OTHERS do
        local same = UnitIsUnit(unit, OTHERS[i])
        if secret(same) then
            return nil
        end
        if same == true then
            bits = bits + i
        end
    end
    return bits
end

-- tryModel false: the 3D model is not set again (only the 2D portrait is refreshed).
local function refresh(frame, tryModel)
    local unit = source(frame.unit)
    frame.zuiPortraitGuid, frame.zuiPortraitSrc = identity(unit), unit
    if tryModel then
        frame.zuiPortraitAt, frame.zuiPortraitSig = GetTime(), signature(frame.unit)
        if trySetModel(frame, unit) then
            setMode(frame, "model")
            return
        end
    end
    if trySetFace(frame, unit) then
        setMode(frame, "face")
        return
    end
    setMode(frame, "icon")
    classIcon(frame, unit)
end

local function onEvent(frame)
    if frame.zuiPortraitStyle == "face" then
        refresh(frame, false) -- the 2D portrait has no animation: it is drawn again
        return
    end
    if frame.zuiPortraitStyle ~= "model" or not frame.zuiPortraitModelOn then
        return
    end
    refresh(frame, true)
end

local function full(frame)
    local style = frame.zuiPortraitStyle
    if style == "none" then
        return
    end
    if frame.zuiPortraitPrev then
        -- the preview showed the own character: forget it, the real unit is read again
        frame.zuiPortraitPrev = nil
        frame.zuiPortraitGuid, frame.zuiPortraitSrc, frame.zuiPortraitMode, frame.zuiPortraitGen = nil, nil, nil, nil
    end
    local unit = source(frame.unit)
    classIcon(frame, unit)
    frame.zuiPortraitModelOn = style == "model"
    if style == "face" then
        refresh(frame, false) -- 2D portrait of the unit; the class icon when the client refuses it
        return
    end
    if style ~= "model" then
        setMode(frame, "icon")
        return
    end
    -- After a real unit switch the model is set again: with a secret identity the signature below cannot tell two
    -- other units apart (target A and target B both read "01"), and the old model would stay.
    if frame.zuiPortraitGen ~= frame.zuiSwitchGen then
        frame.zuiPortraitGen = frame.zuiSwitchGen
        refresh(frame, true)
        return
    end
    local mode, guid = frame.zuiPortraitMode, identity(unit)
    local same = guid ~= nil and guid == frame.zuiPortraitGuid and unit == frame.zuiPortraitSrc
    if mode == "model" then
        if same then
            return -- the same unit: the running animation is left alone
        end
        if not guid and unit == frame.zuiPortraitSrc then
            -- no readable identity: a changed signature or the gap makes a new attempt
            local sig = signature(frame.unit)
            if sig and sig == frame.zuiPortraitSig then
                return
            end
            if not sig and frame.zuiPortraitAt and GetTime() - frame.zuiPortraitAt < UNKNOWN_GAP then
                return
            end
        end
        refresh(frame, true)
    elseif mode == "face" then
        if same then
            return -- the model refused this unit; the next unit change tries it again
        end
        local tryModel = guid ~= nil or unit ~= frame.zuiPortraitSrc
        if not tryModel then
            local sig = signature(frame.unit)
            tryModel = (sig ~= nil and sig ~= frame.zuiPortraitSig)
                or not frame.zuiPortraitAt or GetTime() - frame.zuiPortraitAt >= UNKNOWN_GAP
        end
        refresh(frame, tryModel)
    else
        refresh(frame, true)
    end
end

-- The mask of the portrait slot of a family with an identity: the shape file of the recipe on icon and face (mirrored file on a
-- mirrored frame). Not in the performance profile. Family.LayoutIdentity calls this again after it took the masks off.
function UF.RefreshPortraitMask(frame)
    local geo, art, box = frame.zuiGeo, frame.zuiIdArt, frame.zuiIdBox
    if not (geo and geo.identity and art and art.portrait and box and geo.portraitW > 0) then
        return
    end
    if ns.Perf.profile == "performance" or Identity.Masks(frame) == false then
        return
    end
    local file = Identity.File(art, "Portrait", "Mask")
    if geo.mirror == true then
        file = Identity.Mirror(file)
    end
    Identity.SetMask(frame, "portrait", file, box.portrait)
    local list = frame.zuiIdPList
    if not list then
        list = {}
        frame.zuiIdPList = list
    end
    list[1], list[2] = frame.zuiPortraitIcon, frame.zuiPortraitFace
    Identity.ApplyMask(frame, "portrait", list)
end

local RING_LEVEL = 12 -- over the portrait box (+10) and the model (+11), see spec 5.1

-- A family with an identity: the portrait box sits on the box `portrait` of the recipe, the picture fills it under the mask of the
-- shape, the model sits in the model rectangle, the frame and the line of the portrait lie on the ring painter above. The
-- performance profile has no mask: icon and face then sit in the model rectangle on the ground.
local function layoutIdentity(frame)
    local geo, art, box = frame.zuiGeo, frame.zuiIdArt, frame.zuiIdBox
    local pf = frame.zuiPortrait
    local ring = frame.zuiIdPaintRing
    local spec = art.portrait
    if not spec or geo.portraitW <= 0 then
        if ring then
            ring:Hide()
        end
        if frame.zuiIdBack then
            frame.zuiIdBack:Hide()
        end
        return
    end
    local view = geo.design
    local mirror = geo.mirror == true
    local perf = ns.Perf.profile == "performance"
    local pb, mb = box.portrait, box.model
    pf:SetPoint("TOPLEFT", frame, "TOPLEFT", pb.l, -pb.t)
    pf:SetSize(pb.w, pb.h)
    -- the picture
    frame.zuiPortraitInner = nil
    local icon, face = frame.zuiPortraitIcon, frame.zuiPortraitFace
    icon:ClearAllPoints()
    face:ClearAllPoints()
    local dl, dt, dr, db = 0, 0, 0, 0
    -- a hanging shield (alliance) is taller than the picture: the picture keeps its proportions in the model rectangle
    if (perf or spec.hang) and mb.shown then
        dl, dt = mb.l - pb.l, mb.t - pb.t
        dr, db = (pb.l + pb.w) - (mb.l + mb.w), (pb.t + pb.h) - (mb.t + mb.h)
    end
    icon:SetPoint("TOPLEFT", pf, "TOPLEFT", dl, -dt)
    icon:SetPoint("BOTTOMRIGHT", pf, "BOTTOMRIGHT", -dr, db)
    face:SetPoint("TOPLEFT", pf, "TOPLEFT", dl, -dt)
    face:SetPoint("BOTTOMRIGHT", pf, "BOTTOMRIGHT", -dr, db)
    placeModel(frame)
    -- the ground: the shape of the portrait as a plain texture
    local back = frame.zuiIdBack
    if not back then
        back = pf:CreateTexture(nil, "BACKGROUND", nil, -7)
        back:SetAllPoints(pf)
        frame.zuiIdBack = back
    end
    local mask = Identity.File(art, "Portrait", "Mask")
    back:SetTexture(Identity.Media(mirror and Identity.Mirror(mask) or mask))
    back:SetTexCoord(0, 1, 0, 1)
    back:Show()
    UF.RefreshPortraitMask(frame)
    -- the frame and the line of the portrait
    ring = Identity.Painter(frame, "Ring", RING_LEVEL)
    frame.zuiIdPaintRing = ring
    ring:Begin()
    local rim = D.surfaceAlpha(clamp01(view.settings.borderAlpha))
    -- (the grey frame of a frame style takes the edge colour of the family, as the rim of its plate does)
    local e = Identity.Of(view, art).edge
    ring:Single("PortraitFrame", Identity.File(art, "Portrait", "Frame"), spec.rect, spec.atlas, pb, mirror, "ARTWORK", 0,
        e and e[1] or 1, e and e[2] or 1, e and e[3] or 1, rim)
    frame.zuiIdPortLine = nil
    if spec.parts.Line and ring:Single("PortraitLine", Identity.File(art, "Portrait", "Line"), spec.rect, spec.atlas, pb, mirror,
        "ARTWORK", 1, 1, 1, 1, 1) then
        frame.zuiIdPortLine = ring.tex.PortraitLine
    end
    frame.zuiIdPLineSig = nil
    paintBack(frame)
    UF.RefreshPortraitRing(frame)
end

UF.Element("portrait", {
    events = { "UNIT_PORTRAIT_UPDATE", "UNIT_MODEL_CHANGED" },
    on = { UNIT_PORTRAIT_UPDATE = onEvent, UNIT_MODEL_CHANGED = onEvent },
    Update = full,

    Enabled = function(frame)
        return UF.PortraitStyle(frame) ~= "none"
    end,

    Create = function(frame)
        local box = CreateFrame("Frame", nil, frame)
        box:SetFrameLevel(frame:GetFrameLevel() + 2)
        D.panel(box, { surface = "raised", shadow = false })
        local icon = box:CreateTexture(nil, "ARTWORK")
        icon:SetPoint("TOPLEFT", box, "TOPLEFT", px(1), -px(1))
        icon:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -px(1), px(1))
        local face = box:CreateTexture(nil, "ARTWORK")
        face:SetPoint("TOPLEFT", box, "TOPLEFT", px(1), -px(1))
        face:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -px(1), px(1))
        face:Hide()
        frame.zuiPortrait, frame.zuiPortraitIcon, frame.zuiPortraitFace = box, icon, face
    end,

    Style = function(frame)
        local style = UF.PortraitStyle(frame)
        frame.zuiPortraitStyle = style
        frame.zuiPortraitKey = nil
        frame.zuiPortraitGuid, frame.zuiPortraitAt, frame.zuiPortraitSrc, frame.zuiPortraitSig = nil, nil, nil, nil
        frame.zuiPortraitMode, frame.zuiPortraitGen, frame.zuiPortraitPrev = nil, nil, nil
        frame.zuiPortrait:SetShown(style ~= "none")
        if style ~= "model" and style ~= "face" then
            if frame.zuiPortraitModel then
                frame.zuiPortraitModel:Hide()
            end
            frame.zuiPortraitFace:Hide()
        end
        frame.zuiPortraitRound, frame.zuiPortraitRingSig, frame.zuiPortraitSockSig, frame.zuiPortraitBare = nil, nil, nil, nil -- colours may have changed: paint again
        look(frame)
    end,

    Layout = function(frame)
        local geo, box = frame.zuiGeo, frame.zuiPortrait
        box:ClearAllPoints()
        -- the round frames carry the portrait as a medallion that overlaps the bar end: above the bars (which reach
        -- level +5), below the texts (+20); children follow with their own offsets (model +1, ring +2)
        local level = frame:GetFrameLevel() + ((geo.medal or geo.identity) and 10 or 2)
        if box:GetFrameLevel() ~= level then
            box:SetFrameLevel(level)
            if frame.zuiPortraitModel then
                frame.zuiPortraitModel:SetFrameLevel(level + 1)
            end
            if frame.zuiPortraitRingFrame then
                frame.zuiPortraitRingFrame:SetFrameLevel(level + 2)
            end
        end
        if geo.identity then
            layoutIdentity(frame)
            return
        end
        if frame.zuiIdBack then
            -- no identity any more: the ground of its portrait goes, the model fills the box again
            frame.zuiIdBack:Hide()
            placeModel(frame)
        end
        -- the inner offset of the picture: one px for the frame of the portrait, none where the plate is the frame
        local inner = geo.plated and not geo.medal and 0 or px(1)
        if frame.zuiPortraitInner ~= inner then
            frame.zuiPortraitInner = inner
            for _, tex in ipairs({ frame.zuiPortraitIcon, frame.zuiPortraitFace }) do
                tex:ClearAllPoints()
                tex:SetPoint("TOPLEFT", box, "TOPLEFT", inner, -inner)
                tex:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -inner, inner)
            end
        end
        if geo.portraitW > 0 then
            local mirror = geo.mirror
            local inset = mirror and -geo.portraitInset or geo.portraitInset
            if geo.medal then
                local point = mirror and "RIGHT" or "LEFT"
                box:SetPoint(point, frame, point, inset, 0) -- centred on the frame height
            else
                local point = mirror and "TOPRIGHT" or "TOPLEFT"
                box:SetPoint(point, frame, point, inset, -(geo.portraitTop or geo.top))
            end
            box:SetSize(geo.portraitW, geo.portraitW)
        end
    end,

    Preview = function(frame, fake)
        if frame.zuiPortraitStyle == "none" then
            return
        end
        frame.zuiPortraitKey = nil
        if fake.class and ATLAS[fake.class] and not fake.hostile then
            frame.zuiPortraitKey = fake.class
            frame.zuiPortraitIcon:SetTexCoord(0, 1, 0, 1)
            frame.zuiPortraitIcon:SetAtlas(ATLAS[fake.class])
        else
            frame.zuiPortraitKey = "neutral"
            D.setIcon(frame.zuiPortraitIcon, "units")
        end
        -- The preview shows the own character as the 2D portrait or the 3D model; the class icon where that is
        -- not possible. The model is set once per style (SetUnit restarts its animation).
        local style, mode = frame.zuiPortraitStyle, "icon"
        if style == "face" then
            if trySetFace(frame, "player") then
                mode = "face"
            end
        elseif style == "model" then
            if frame.zuiPortraitPrev == "model" and frame.zuiPortraitMode == "model" or trySetModel(frame, "player") then
                mode = "model"
            end
        end
        frame.zuiPortraitPrev = mode
        setMode(frame, mode) -- also paints the ring with the class of the fake unit
    end,
})
