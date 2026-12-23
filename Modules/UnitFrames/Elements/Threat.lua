local ADDON, ns = ...

local C, D, UF, Pixel = ns.C, ns.D, ns.UF, ns.Pixel

local UnitThreatSituation, UnitIsDeadOrGhost = UnitThreatSituation, UnitIsDeadOrGhost
local secret = C.secret
local px = Pixel.px

-- Aggro loss on the target frame (design review 2, finding 3). A tank in a group and in a fight whose hostile target is held by
-- another member that is not a tank, or by a companion, sees it on the target frame itself: a contour of its own form (2 px in
-- the danger colour, 3 px outside the frame on a dark backing, so it does not merge with the threat outline on the edge) and a
-- tab above the frame with a pointer and the name of the holder. The holder comes from the group (Core/Holders.lua, the same
-- rule as the aggro overview): the target of the enemy is often secret in group content and is not read. Nothing shows when
-- something needed is secret, when another tank holds it (a swap) or outside a fight. The name goes to SetText as it comes.
-- Damage dealers and healers keep the outline of the player frame ("you have aggro") unchanged.
local LOSS_OUT, LOSS_TAB_W, LOSS_TAB_H, LOSS_TAB_GAP = 3, 96, 16, 4
local LOSS_HOLDER = { other = true, pet = true }

-- An outline in the threat colour. Player frame: the own threat situation; any other frame: the player's
-- situation against that unit. The status is secret against some units: then the outline stays hidden, and the
-- status never indexes the colour table.

local COLOR = { "threatHigh", "threatUnsafe", "threatAggro" }
local SIDES = { "top", "bottom", "left", "right" }

-- The colour of a threat status (1..3), for the line of the plate of a frame with an identity (Family.lua).
function UF.ThreatColor(status)
    return D.color(COLOR[status])
end

local function setStatus(frame, status)
    if status == frame.zuiThreatStatus then
        return
    end
    frame.zuiThreatStatus = status
    local lines = frame.zuiThreat.lines
    local geo = frame.zuiGeo
    if geo and geo.identity then
        -- a frame with an identity: no rectangle over the silhouette; the line of the plate takes the colour (a recipe without a line,
        -- minimal, shows nothing)
        frame.zuiThreat.box:Hide()
        UF.Family.PaintIdentityLine(frame)
        return
    end
    if status == 0 then
        frame.zuiThreat.box:Hide()
        return
    end
    local r, g, b = D.color(COLOR[status])
    for i = 1, 4 do
        lines[SIDES[i]]:SetColorTexture(r, g, b, 1)
    end
    frame.zuiThreat.box:Show()
end

local function lossLine(box, key, layer)
    local tex = box:CreateTexture(nil, "OVERLAY", nil, layer)
    tex:SetTexture(D.tex.white)
    box[key] = tex
    return tex
end

local function makeLoss(frame)
    local box = CreateFrame("Frame", nil, frame)
    box:SetAllPoints(frame)
    box:SetFrameLevel(frame:GetFrameLevel() + 32)
    for i = 1, 4 do
        lossLine(box, "back" .. SIDES[i], 1)
        lossLine(box, SIDES[i], 2)
    end
    local tab = CreateFrame("Frame", nil, box)
    tab.bg = tab:CreateTexture(nil, "BACKGROUND")
    tab.bg:SetAllPoints(tab)
    tab.bg:SetTexture(D.tex.white)
    tab.edge = tab:CreateTexture(nil, "BORDER")
    tab.edge:SetTexture(D.tex.white)
    tab.pointer = tab:CreateTexture(nil, "ARTWORK")
    tab.pointer:SetTexture(D.tex.Diamond)
    tab.name = tab:CreateFontString(nil, "OVERLAY")
    tab.name:SetWordWrap(false)
    box.tab = tab
    box:Hide()
    frame.zuiLoss = box
    return box
end

-- Four sides of a rectangle `out` px outside the frame, `t` thick.
local function placeRing(box, frame, prefix, out, t)
    local top, bottom, left, right = box[prefix .. "top"], box[prefix .. "bottom"], box[prefix .. "left"], box[prefix .. "right"]
    for _, tex in ipairs({ top, bottom, left, right }) do
        tex:ClearAllPoints()
    end
    top:SetPoint("BOTTOMLEFT", frame, "TOPLEFT", -out - t, out)
    top:SetPoint("BOTTOMRIGHT", frame, "TOPRIGHT", out + t, out)
    top:SetHeight(t)
    bottom:SetPoint("TOPLEFT", frame, "BOTTOMLEFT", -out - t, -out)
    bottom:SetPoint("TOPRIGHT", frame, "BOTTOMRIGHT", out + t, -out)
    bottom:SetHeight(t)
    left:SetPoint("TOPRIGHT", frame, "TOPLEFT", -out, out)
    left:SetPoint("BOTTOMRIGHT", frame, "BOTTOMLEFT", -out, -out)
    left:SetWidth(t)
    right:SetPoint("TOPLEFT", frame, "TOPRIGHT", out, out)
    right:SetPoint("BOTTOMLEFT", frame, "BOTTOMRIGHT", out, -out)
    right:SetWidth(t)
end

local function styleLoss(frame)
    local box = frame.zuiLoss
    local t, b = px(2), px(1)
    placeRing(box, frame, "", LOSS_OUT, t)
    placeRing(box, frame, "back", LOSS_OUT - b, t + 2 * b)
    local r, g, bl = D.color("danger")
    for i = 1, 4 do
        box[SIDES[i]]:SetVertexColor(r, g, bl, 1)
        box["back" .. SIDES[i]]:SetVertexColor(0, 0, 0, 0.85)
    end
    -- the tab: above the frame at the side of the target of target (the right), its edge on the side of the frame
    local tab = box.tab
    tab:ClearAllPoints()
    tab:SetPoint("BOTTOMRIGHT", frame, "TOPRIGHT", LOSS_OUT + t, LOSS_OUT + t + LOSS_TAB_GAP)
    tab:SetSize(LOSS_TAB_W, LOSS_TAB_H)
    local br, bg, bb = D.color("bg")
    tab.bg:SetVertexColor(br, bg, bb, 0.92)
    tab.edge:ClearAllPoints()
    tab.edge:SetPoint("BOTTOMLEFT", tab, "BOTTOMLEFT", 0, 0)
    tab.edge:SetPoint("BOTTOMRIGHT", tab, "BOTTOMRIGHT", 0, 0)
    tab.edge:SetHeight(t)
    tab.edge:SetVertexColor(r, g, bl, 1)
    local size = LOSS_TAB_H - 6
    tab.pointer:ClearAllPoints()
    tab.pointer:SetPoint("LEFT", tab, "LEFT", 4, 1)
    tab.pointer:SetSize(size, size)
    tab.pointer:SetVertexColor(r, g, bl, 1)
    D.font(tab.name, "body", "small", "theme")
    tab.name:SetTextColor(D.color("text"))
    tab.name:ClearAllPoints()
    tab.name:SetPoint("LEFT", tab.pointer, "RIGHT", 4, 0)
    tab.name:SetPoint("RIGHT", tab, "RIGHT", -4, 1)
    tab.name:SetJustifyH("LEFT")
end

local function hideLoss(frame)
    local box = frame.zuiLoss
    if box and box.holder ~= nil then
        box.holder = nil
        box:Hide()
    end
end

-- The holder of the target when the player, a tank, lost it to a member that is not a tank or to a companion; else nil.
local function lostTo(frame)
    if ns.Situation == nil or ns.Situation.role ~= "TANK" or not C.fighting() or not IsInGroup() then
        return nil
    end
    local unit = frame.unit
    if type(UnitCanAttack) ~= "function" or C.plain(UnitCanAttack("player", unit)) ~= true then
        return nil
    end
    local dead = UnitIsDeadOrGhost(unit)
    if secret(dead) or dead then
        return nil
    end
    local kind, holder = ns.Holders.Of(unit)
    if LOSS_HOLDER[kind] and type(holder) == "string" then
        return holder
    end
    return nil
end

local function updateLoss(frame)
    local holder = C.guard("uf.threat.loss", lostTo, frame)
    if not holder then
        hideLoss(frame)
        return
    end
    local box = frame.zuiLoss or makeLoss(frame)
    if not box.styled then
        box.styled = true
        styleLoss(frame)
    end
    if box.holder ~= holder then
        box.holder = holder
        box.tab.name:SetText(UnitName(holder))
    end
    box:Show()
end

local function update(frame)
    if frame.zuiKey == "target" then
        updateLoss(frame)
    end
    local unit = frame.unit
    local status
    if unit == "player" then
        status = UnitThreatSituation("player")
    else
        status = UnitThreatSituation("player", unit)
    end
    if secret(status) or not status or status < 1 or status > 3 or UnitIsDeadOrGhost(unit) then
        setStatus(frame, 0)
    else
        setStatus(frame, status)
    end
end

local function restyle(box)
    local t = px(2)
    local lines, frame = box.lines, box.owner
    for i = 1, 4 do
        lines[SIDES[i]]:ClearAllPoints()
    end
    lines.top:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    lines.top:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
    lines.top:SetHeight(t)
    lines.bottom:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
    lines.bottom:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
    lines.bottom:SetHeight(t)
    lines.left:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -t)
    lines.left:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, t)
    lines.left:SetWidth(t)
    lines.right:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, -t)
    lines.right:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, t)
    lines.right:SetWidth(t)
    box.owner.zuiThreatStatus = nil -- the palette may have changed (colour vision): repaint
    local loss = box.owner.zuiLoss
    if loss and loss.styled then
        styleLoss(box.owner)
    end
end

UF.Element("threat", {
    events = { "UNIT_THREAT_LIST_UPDATE" },
    feedbackEvents = { "UNIT_THREAT_SITUATION_UPDATE" },
    -- the start and the end of a fight: the aggro loss of the target frame shows only in a fight
    globalEvents = { "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED" },
    Update = update,

    Enabled = function(_, cfg)
        return cfg.threat == true
    end,

    Create = function(frame)
        local box = CreateFrame("Frame", nil, frame)
        box:SetAllPoints(frame)
        box:SetFrameLevel(frame:GetFrameLevel() + 30)
        local lines = {}
        for i = 1, 4 do
            lines[SIDES[i]] = box:CreateTexture(nil, "OVERLAY")
        end
        box.lines, box.owner = lines, frame
        box:Hide()
        frame.zuiThreat = { box = box, lines = lines }
        restyle(box)
        D.register(box, restyle)
    end,

    Style = function(frame, cfg)
        frame.zuiThreatStatus = nil
        if cfg.threat ~= true then
            frame.zuiThreat.box:Hide()
            hideLoss(frame)
        end
        if frame.zuiLoss and frame.zuiLoss.styled then
            styleLoss(frame)
        end
    end,

    Preview = function(frame, fake)
        frame.zuiThreatStatus = nil
        local status = fake.threat or 0
        setStatus(frame, (status >= 1 and status <= 3) and status or 0)
    end,
})
