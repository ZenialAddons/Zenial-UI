local ADDON, ns = ...

local C, D, E, L, Pixel = ns.C, ns.D, ns.E, ns.L, ns.Pixel
local GF = ns.GroupFrames

local type, floor = type, math.floor
local secret = C.secret

-- The leader tools: ready check, role poll, countdown, the raid and world markers and the pings as one bar (settings:
-- modules.groupframes.leadertools). It stands in for Blizzard's raid manager, which GroupFrames/Blizzard.lua silences.
-- Nothing protected is called from addon code (ARCHITECTURE 3.2): the buttons carry secure attributes and the client runs
-- them, also in combat. What the addon itself does is create and place the frames (out of combat) and dim buttons with
-- SetAlpha (allowed in combat).
--   Ready, Countdown   SecureActionButtonTemplate, `type = "macro"`: SECURE_ACTIONS.macro runs the attribute `macrotext`
--                      (Blizzard_FrameXML/SecureTemplates.lua), and the slash commands call exactly the client functions
--                      the raid manager calls.
--   Roles              a plain button: InitiateRolePoll has no slash command, so the click calls it through C.guard
--   Target markers     macro `/tm !n` (the "!" leaves a marker that is already set) and `/tm 0`; the cross runs the
--                      raidtarget action clear-all of SECURE_ACTIONS (same file)
--   Ground markers     the worldmarker action of SECURE_ACTIONS; where the client has no ground markers
--                      (IsRaidMarkerSystemEnabled) the row is dimmed and says so
--   Pings              macro `/ping`, with the number of the kind (SlashCommandsOverrides.lua): on the target, without one
--                      on the player. The cursor lies on the button, so a ping on the ground is not possible from here
--   Marker toggle      SecureHandlerClickTemplate: its `_onclick` snippet shows or hides the marker frame through a frame
--                      reference, which a protected frame may do in combat (Blizzard_RestrictedAddOnEnvironment)
-- The bar shows only in a group through a state driver (the same conditionals as GF.Driver), which the client evaluates in
-- combat as well.
local LT = {}
GF.LeaderTools = LT

local ID = "leadertools"
local VISIBILITY = "groupframes.leadertools"
-- unit existence instead of [group:...]: the client keeps those at the state of the start of a fight (Geometry.lua, GF.Driver)
local DRIVER = "[@raid1,exists][@party1,exists][group] show; hide"
local FAIL = "groupframes.leadertools."

-- Root units: cell, gap, width of the label column, bar width and height (the top row alone is 24 high).
local CELL, GAP, LABEL, W, H = 24, 2, 40, 272, 102
local DIM = 0.4 -- alpha of what the player may not use

local TEXTURE = "Interface\\TargetingFrame\\UI-RaidTargetingIcons"
local ROWS, COLUMNS = 4, 4
-- Left to right in both marker rows: the order of Blizzard's raid manager, skull first (raid target index 8 .. 1).
local ORDER = { 8, 7, 6, 5, 4, 3, 2, 1 }
-- World marker id of the raid target index 1 .. 8 (star .. skull): WORLD_RAID_MARKER_ORDER in
-- Blizzard_CompactRaidFrameManager.lua.
local WORLD = { 5, 6, 3, 2, 7, 1, 4, 8 }

-- The pings in the order of their numbers in `/ping`: name of the global string, the fallback, the art of the ping wheel.
local PINGS = {
    { "PING_TYPE_ATTACK", L("Angriff", "Attack"), "Attack" },
    { "PING_TYPE_WARNING", L("Warnung", "Warning"), "Warning" },
    { "PING_TYPE_ON_MY_WAY", L("Unterwegs", "On My Way"), "OnMyWay" },
    { "PING_TYPE_ASSIST", L("Unterstützung", "Assist"), "Assist" },
}

-- Restricted code (no `function`, no table constructor): shows or hides the marker frame. The click also works in combat
-- because the marker frame is protected (SecureHandlerBaseTemplate) and reached through a frame reference.
local TOGGLE = [[
local markers = self:GetFrameRef("markers")
if markers:IsShown() then
    markers:Hide()
else
    markers:Show()
end
]]

local bar, markers, zone, toggle, ready, roles, countdown
local failed = false
local driven = false
local texts, tints = {}, {} -- font strings and textures that follow the theme colour
local rows = { target = {}, ground = {} } -- what is dimmed with the right to mark: the label and the buttons of a row

local function settings()
    local m = GF.module
    local db = m and m.db
    return db and db.leadertools
end

-- Rights ---------------------------------------------------------------------------------------------------------------------------

local function readableOn(value)
    return not secret(value) and value ~= nil and value ~= false
end

-- Who may do what (the rules of CompactRaidFrameManager_UpdateOptionsFlowContainer): canLead = ready check, role poll and
-- countdown, canMark = markers, canRoles = canLead and no dungeon finder restriction and no battleground. A secret answer
-- is never compared; then everything counts as allowed, so nothing is dimmed wrongly.
function LT.Rights()
    local leader, assist, raid = UnitIsGroupLeader("player"), UnitIsGroupAssistant("player"), IsInRaid()
    local canLead, canMark
    if secret(leader) or secret(assist) or secret(raid) then
        canLead, canMark = true, true
    else
        canLead = leader == true or (raid == true and assist == true)
        canMark = raid ~= true or leader == true or assist == true
    end
    local canRoles = canLead
    if canRoles and type(HasLFGRestrictions) == "function" and readableOn(HasLFGRestrictions()) then
        canRoles = false
    end
    if canRoles and type(UnitInBattleground) == "function" and readableOn(UnitInBattleground("player")) then
        canRoles = false
    end
    return canLead, canMark, canRoles
end

local function setDim(frame, allowed)
    local alpha = allowed and 1 or DIM
    if frame.zuiAlpha ~= alpha then
        frame.zuiAlpha = alpha
        frame:SetAlpha(alpha)
    end
end

local function setRowDim(row, allowed)
    for i = 1, #row do
        setDim(row[i], allowed)
    end
end

-- Has the client ground markers at all? A missing or secret answer counts as yes.
local function groundMarkers()
    if type(IsRaidMarkerSystemEnabled) ~= "function" then
        return true
    end
    local on = IsRaidMarkerSystemEnabled()
    return secret(on) or on ~= false
end

-- Alpha only: nothing protected, so this runs in combat too. Everybody may ping.
function LT.Refresh()
    if not bar then
        return
    end
    local canLead, canMark, canRoles = LT.Rights()
    setDim(ready, canLead)
    setDim(countdown, canLead)
    setDim(roles, canRoles)
    setRowDim(rows.target, canMark)
    setRowDim(rows.ground, canMark and groundMarkers())
end

-- Buttons ---------------------------------------------------------------------------------------------------------------------------

local function showTip(b)
    if type(GameTooltip_SetDefaultAnchor) == "function" then
        GameTooltip_SetDefaultAnchor(GameTooltip, b)
    else
        GameTooltip:SetOwner(b, "ANCHOR_RIGHT")
    end
    local tip = b.zuiTip
    GameTooltip:SetText(type(tip) == "function" and tip() or tip, 1, 1, 1, 1, true)
    GameTooltip:Show()
end

local function onEnter(self)
    self.zuiOv.hl:Show()
    C.guard(FAIL .. "tip", showTip, self)
end

local function onLeave(self)
    self.zuiOv.hl:Hide()
    self.zuiOv.press:Hide()
    if GameTooltip:GetOwner() == self then
        GameTooltip:Hide()
    end
end

local function onDown(self)
    self.zuiOv.press:Show()
end

local function onUp(self)
    self.zuiOv.press:Hide()
end

-- Background, hover and pressed layer of a button, as the action buttons draw them (ActionBars/Button.lua BuildLook). Out of
-- combat only.
local function newButton(parent, name, template, tip)
    local b = CreateFrame("Button", name, parent, template)
    b.zuiTip = tip
    local base = b:GetFrameLevel()
    local bg = CreateFrame("Frame", nil, b)
    bg:SetAllPoints(b)
    bg:SetFrameLevel(base + 1)
    D.panel(bg, { surface = "panel", shadow = false })
    local ov = CreateFrame("Frame", nil, b)
    ov:SetAllPoints(b)
    ov:SetFrameLevel(base + 2)
    ov.hl = ov:CreateTexture(nil, "ARTWORK")
    ov.hl:SetAllPoints(b)
    ov.hl:SetColorTexture(1, 1, 1, 0.16)
    ov.hl:Hide()
    ov.press = ov:CreateTexture(nil, "ARTWORK")
    ov.press:SetAllPoints(b)
    ov.press:SetColorTexture(0, 0, 0, 0.3)
    ov.press:Hide()
    b.zuiOv = ov
    b:HookScript("OnEnter", onEnter)
    b:HookScript("OnLeave", onLeave)
    b:HookScript("OnMouseDown", onDown)
    b:HookScript("OnMouseUp", onUp)
    return b
end

local function newText(parent, role)
    local fs = D.text(parent, role, "small", "theme")
    texts[#texts + 1] = fs
    return fs
end

local function newIcon(parent, name, size)
    local tex = parent:CreateTexture(nil, "OVERLAY")
    D.setIcon(tex, name)
    tex:SetSize(size, size)
    tints[#tints + 1] = tex
    return tex
end

-- One direction only, pinned with `useOnKeyDown`: the answer does not depend on the CVar then.
local function secureDown(b)
    b:RegisterForClicks("AnyDown")
    b:SetAttribute("useOnKeyDown", true)
end

-- Both directions of the click: SecureActionButton_OnClick acts on the press when the CVar ActionButtonUseKeyDown is set and
-- on the release otherwise (the precedent is ClassBar/Totems.lua). RegisterForClicks is protected: out of combat only.
local function secureClicks(b)
    b:RegisterForClicks("AnyUp", "AnyDown")
end

local function place(frame, parent, x, y, w, h)
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", parent, "TOPLEFT", Pixel.round(x), -Pixel.round(y))
    frame:SetSize(w, h)
end

local function setMarkerIcon(tex, index)
    tex:SetTexture(TEXTURE)
    if tex.SetSpriteSheetCell then
        tex:SetSpriteSheetCell(index, ROWS, COLUMNS)
    else
        local col, row = (index - 1) % COLUMNS, floor((index - 1) / COLUMNS)
        tex:SetTexCoord(col / COLUMNS, (col + 1) / COLUMNS, row / ROWS, (row + 1) / ROWS)
    end
end

-- Row 1: the four buttons share the width, the gap between them is 2. The edges are rounded to whole pixels, so the widths
-- may differ by one pixel but the row always ends at the right edge.
local function row1Edge(i, right)
    local cell = (W - 3 * GAP) / 4
    if right then
        return Pixel.round(i * cell + (i - 1) * GAP)
    end
    return Pixel.round((i - 1) * (cell + GAP))
end

local function textButton(index, name, template, label, tip)
    local b = newButton(bar, name, template, tip)
    local left = row1Edge(index, false)
    place(b, bar, left, 0, row1Edge(index, true) - left, CELL)
    local fs = newText(b.zuiOv, "strong")
    fs:SetPoint("CENTER", b.zuiOv, "CENTER", 0, 0)
    fs:SetText(label)
    b.zuiOv.text = fs
    return b
end

local function macroButton(index, name, label, tip, macro)
    local b = textButton(index, name, "SecureActionButtonTemplate", label, tip)
    b:SetAttribute("type", "macro")
    b:SetAttribute("macrotext", macro)
    secureClicks(b)
    return b
end

-- Arrow of the marker toggle: down while the rows are closed, up while they are open.
local function setArrow(name)
    if toggle and toggle.zuiArrow ~= name then
        toggle.zuiArrow = name
        D.setIcon(toggle.zuiOv.arrow, name)
    end
end

local function onRolesClick()
    local _, _, canRoles = LT.Rights()
    if canRoles and type(InitiateRolePoll) == "function" then
        C.guard(FAIL .. "rolepoll", InitiateRolePoll)
    end
end

-- Marker rows -------------------------------------------------------------------------------------------------------------------------

-- kind "target": the target; kind "ground": the ground marker is placed with the target circle. A left click sets, a right
-- click removes; the last button of a row removes all.
local function markerAttributes(b, kind, t)
    if kind == "target" then
        b:SetAttribute("type", "macro")
        b:SetAttribute("macrotext1", "/tm !" .. t)
        b:SetAttribute("macrotext2", "/tm 0")
    else
        b:SetAttribute("type", "worldmarker")
        b:SetAttribute("marker", WORLD[t])
        b:SetAttribute("action1", "set")
        b:SetAttribute("action2", "clear")
    end
end

local function clearAttributes(b, kind)
    if kind == "target" then
        b:SetAttribute("type", "raidtarget")
        b:SetAttribute("action", "clear-all")
    else
        -- worldmarker without `marker` clears all of them (SECURE_ACTIONS.worldmarker)
        b:SetAttribute("type", "worldmarker")
        b:SetAttribute("action", "clear")
    end
end

local function rowLabel(y, label)
    local fs = newText(markers, "body")
    fs:SetPoint("TOPLEFT", markers, "TOPLEFT", 0, -Pixel.round(y))
    fs:SetSize(LABEL - GAP, CELL)
    fs:SetJustifyH("LEFT")
    fs:SetJustifyV("MIDDLE")
    fs:SetText(label)
    return fs
end

local function markerRow(kind, y, label, namePrefix, tip, clearTip)
    local row = rows[kind]
    row[1] = rowLabel(y, label)
    for i = 1, #ORDER do
        local t = ORDER[i]
        local b = newButton(markers, namePrefix .. t, "SecureActionButtonTemplate", tip)
        place(b, markers, LABEL + (i - 1) * (CELL + GAP), y, CELL, CELL)
        markerAttributes(b, kind, t)
        secureDown(b)
        row[#row + 1] = b
        local icon = b.zuiOv:CreateTexture(nil, "OVERLAY")
        icon:SetPoint("TOPLEFT", b.zuiOv, "TOPLEFT", 3, -3)
        icon:SetPoint("BOTTOMRIGHT", b.zuiOv, "BOTTOMRIGHT", -3, 3)
        setMarkerIcon(icon, t)
        b.zuiOv.icon = icon
    end
    local clear = newButton(markers, namePrefix .. "Clear", "SecureActionButtonTemplate", clearTip)
    place(clear, markers, LABEL + #ORDER * (CELL + GAP), y, CELL, CELL)
    clearAttributes(clear, kind)
    secureDown(clear)
    row[#row + 1] = clear
    local x = newIcon(clear.zuiOv, "close", 12)
    x:SetPoint("CENTER", clear.zuiOv, "CENTER", 0, 0)
    clear.zuiOv.icon = x
end

-- The four pings; each button is as wide as two markers.
local function pingRow(y)
    rowLabel(y, L("Ping", "Ping"))
    for i = 1, #PINGS do
        local def = PINGS[i]
        local name = _G[def[1]]
        if type(name) ~= "string" or name == "" then
            name = def[2]
        end
        local b = newButton(markers, "ZenialUILeaderToolsPing" .. i, "SecureActionButtonTemplate",
            name .. "\n" .. L("Auf dein Ziel, ohne Ziel auf dich", "On your target, without one on you"))
        place(b, markers, LABEL + (i - 1) * 2 * (CELL + GAP), y, 2 * CELL + GAP, CELL)
        b:SetAttribute("type", "macro")
        b:SetAttribute("macrotext", "/ping [@target,exists] " .. i .. "; [@player] " .. i)
        secureDown(b)
        local atlas = "Ping_Wheel_Icon_" .. def[3]
        if C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(atlas) then
            local icon = b.zuiOv:CreateTexture(nil, "OVERLAY")
            icon:SetAtlas(atlas)
            icon:SetSize(CELL - 4, CELL - 4)
            icon:SetPoint("CENTER", b.zuiOv, "CENTER", 0, 0)
            b.zuiOv.icon = icon
        else
            local fs = newText(b.zuiOv, "body")
            fs:SetPoint("LEFT", b.zuiOv, "LEFT", 2, 0)
            fs:SetPoint("RIGHT", b.zuiOv, "RIGHT", -2, 0)
            fs:SetWordWrap(false)
            fs:SetText(name)
            b.zuiOv.text = fs
        end
    end
end

-- The marker frame was opened or closed (by the toggle's snippet, also in combat, or by SetShown). The state is saved
-- like a setting (nothing protected; LT.Setting ignores it). A bar that goes out of sight (the driver hides it
-- when the player leaves the group, the layout hides its holder, the whole interface is hidden) hides this frame with it,
-- and that must not count as closing it: only a change while the bar is visible is the player's.
local function remember(open)
    local cfg = settings()
    if cfg and bar:IsVisible() and cfg.expanded ~= open then
        ns.DB.Set("modules.groupframes.leadertools.expanded", open)
    end
end

local function onMarkersShow()
    setArrow("up")
    remember(true)
end

local function onMarkersHide()
    setArrow("down")
    remember(false)
end

-- Creation ----------------------------------------------------------------------------------------------------------------------------

-- Mouse-over for the visibility choice: the top row, and the marker rows while they are open. Hovering any button counts,
-- and so does the gap between two buttons.
local hover = {}

function hover:IsMouseOver()
    if not bar or not bar:IsShown() then
        return false
    end
    return zone:IsMouseOver() == true or (markers:IsShown() and markers:IsMouseOver() == true)
end

-- Out of combat only: creates secure frames.
local function create()
    local holder = ns.Layout.Register(ID, {
        title = L("Leiterwerkzeuge", "Leader tools"),
        group = "units",
        size = { W, H },
        default = { point = "TOPLEFT", anchor = "screen", x = 16, y = -316 },
        resizable = false, protected = true,
    })
    local frame = CreateFrame("Frame", "ZenialUILeaderTools", holder, "SecureHandlerStateTemplate")
    frame:SetSize(W, H)
    frame:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, 0)
    bar = frame
    zone = CreateFrame("Frame", nil, bar)
    place(zone, bar, 0, 0, W, CELL)

    ready = macroButton(1, "ZenialUILeaderToolsReady", L("Bereit", "Ready"),
        L("Bereitschaftscheck starten", "Start a ready check"), "/readycheck")
    roles = textButton(2, "ZenialUILeaderToolsRoles", nil, L("Rollen", "Roles"),
        L("Rollenabfrage starten", "Start a role poll"))
    roles:SetScript("OnClick", onRolesClick)
    countdown = macroButton(3, "ZenialUILeaderToolsCountdown", L("Countdown", "Countdown"),
        L("Countdown von 10 Sekunden starten", "Start a 10 second countdown"), "/countdown 10")
    toggle = textButton(4, "ZenialUILeaderToolsToggle", "SecureHandlerClickTemplate", L("Marker", "Markers"),
        L("Marker ein- und ausklappen", "Show or hide the markers"))
    local arrow = newIcon(toggle.zuiOv, "down", 12)
    toggle.zuiOv.arrow = arrow
    toggle.zuiArrow = "down"
    toggle.zuiOv.text:ClearAllPoints()
    toggle.zuiOv.text:SetPoint("CENTER", toggle.zuiOv, "CENTER", -7, 0)
    arrow:SetPoint("LEFT", toggle.zuiOv.text, "RIGHT", 3, 0)

    markers = CreateFrame("Frame", "ZenialUILeaderToolsMarkers", bar, "SecureHandlerBaseTemplate")
    place(markers, bar, 0, CELL + GAP, W, 3 * CELL + 2 * GAP)
    markerRow("target", 0, L("Ziel", "Target"), "ZenialUILeaderToolsTarget",
        L("Markiert dein Ziel, Rechtsklick entfernt", "Marks your target, right click removes"),
        L("Alle Zielmarker entfernen", "Remove all target markers"))
    markerRow("ground", CELL + GAP, L("Boden", "Ground"), "ZenialUILeaderToolsGround",
        function()
            if not groundMarkers() then
                return L("Dieser Client hat keine Bodenmarker", "This client has no ground markers")
            end
            return L("Linksklick, dann auf den Boden klicken, Rechtsklick entfernt",
                "Left click, then click the ground, right click removes")
        end,
        L("Alle Bodenmarker entfernen", "Remove all world markers"))
    pingRow(2 * (CELL + GAP))

    toggle:SetFrameRef("markers", markers)
    toggle:SetAttribute("_onclick", TOGGLE)
    local cfg = settings()
    markers:SetShown(cfg ~= nil and cfg.expanded == true)
    setArrow(markers:IsShown() and "up" or "down")
    markers:HookScript("OnShow", onMarkersShow)
    markers:HookScript("OnHide", onMarkersHide)
    LT.Restyle()
    return true
end

-- Applies the settings: creates the bar when it is wanted (never when it starts off), drives its visibility, opens or closes
-- the marker rows as saved. Out of combat only; callers go through E.AfterCombat.
function LT.Apply()
    if C.inCombat() then
        E.AfterCombat("zui_gf_leadertools", LT.Apply)
        return
    end
    local cfg = settings()
    if not cfg then
        return
    end
    if cfg.enabled == true then
        if not bar and not failed then
            if not C.guard(FAIL .. "create", create) then
                -- half a bar must not take part in anything: it is put away and never rebuilt this session
                failed = true
                if bar then
                    bar:Hide()
                end
                bar = nil
            end
        end
        if not bar then
            return
        end
        if not driven then
            driven = true
            RegisterStateDriver(bar, "visibility", DRIVER)
        end
        markers:SetShown(cfg.expanded == true)
        ns.Visibility.Attach(VISIBILITY, { frame = bar, hover = hover, read = LT.Mode })
        LT.Refresh()
    elseif bar then
        if driven then
            driven = false
            UnregisterStateDriver(bar, "visibility")
        end
        bar:Hide()
        ns.Visibility.Detach(VISIBILITY)
    end
end

-- Only "always" and "mouseover" exist for this bar.
function LT.Mode()
    local cfg = settings()
    return cfg and cfg.visibility == "mouseover" and "mouseover" or "always"
end

-- A setting below modules.groupframes.leadertools changed (`key`: its name, "" for the whole table: reset, import, profile).
-- `expanded` is state the bar writes itself.
function LT.Setting(key)
    if key == "expanded" then
        return
    elseif key == "visibility" then
        ns.Visibility.Refresh(VISIBILITY)
    else
        E.AfterCombat("zui_gf_leadertools", LT.Apply)
    end
end

function LT.Restyle()
    if not bar then
        return
    end
    for i = 1, #texts do
        texts[i]:SetTextColor(D.color("text"))
    end
    for i = 1, #tints do
        tints[i]:SetVertexColor(D.color("text"))
    end
end

function LT.Register(module)
    module:On("GROUP_ROSTER_UPDATE", LT.Refresh)
    module:On("PARTY_LEADER_CHANGED", LT.Refresh)
    module:On("PLAYER_ENTERING_WORLD", LT.Refresh)
end
