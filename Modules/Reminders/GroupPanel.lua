local ADDON, ns = ...

local C, D, L, RM = ns.C, ns.D, ns.L, ns.RM
local Grp, GB = RM.Group, RM.GroupButton

local pairs, max, min, format = pairs, math.max, math.min, string.format

-- The overview of the group buff button (GROUP-BUFF-PLAN.md): a row per class, in it a field per member with the buff planned for it
-- and its name. Opened and closed with a right click on the button. Fields and class symbols are secure buttons under the rules of
-- GroupButton.lua (GB.NewSecure, GB.Arm); the panel hangs on a holder the client hides for the fight, so it comes back by itself.
--   field         left click buffs this member, wheel changes its blessing, right click back to automatic
--   class symbol  left click casts the group version (learned, reagent there), wheel and right click as above, for the class
-- The states are told apart without colour: missing = framed and lit; there from me = a check; there from another player = a figure;
-- out of reach, offline or dead = pale; left out for the PvP flag = a flag. An own choice carries a pin.
-- Whether it is open is not stored.
local GP = {}
RM.GroupPanel = GP

local PAD, GAP, EDGE = 8, 2, 8
local MARK = 12
local DROP = 10 -- between the button and the panel: its shadow stays off the name under the button
-- fields get smaller with the size of the group: up to `count` members, icon, room above and below it, fields in a line
local SIZES = {
    { count = 10, icon = 24, pad = 3, line = 5 },
    { count = 25, icon = 20, pad = 2, line = 5 },
    { count = 40, icon = 18, pad = 2, line = 5 },
}
local NAME_MIN, NAME_MAX = 44, 110

local root, panel, title, note, ruler
local open = false
local fields, heads = {}, {} -- secure buttons, reused
local widths = {}            -- name -> its width, in the present font
local measured = 0

local function toGroup(fn, ...)
    if not C.inCombat() and fn(GB.ctx, ...) then
        GB.Now()
        return true
    end
end

-- Tooltips -------------------------------------------------------------------------------------------------------------------------

local function buffName(key)
    local k = key and GB.ctx.kindOf[key]
    local kind = k and GB.ctx.kinds[k]
    return kind and (GB.ctx.read.spellName(kind.best or kind.data.ranks[1][1])) or L("Buff", "Buff")
end

local function stateText(m)
    if m.state == "missing" then
        if m.skip then
            return L("Für PvP markiert: Ein Buff markiert auch dich.", "Flagged for PvP: a buff flags you too.")
        end
        return format(L("%s fehlt", "%s is missing"), buffName(m.kind))
    elseif m.state == "mine" then
        return format(L("%s vorhanden", "%s is there"), buffName(m.kind))
    elseif m.state == "other" then
        if m.by then
            return format(L("%s von %s", "%s from %s"), buffName(m.kind), m.by)
        end
        return format(L("%s vorhanden", "%s is there"), buffName(m.kind))
    elseif m.state == "unreachable" then
        return L("Nicht erreichbar", "Not reachable")
    elseif m.state == "unknown" then
        return L("Buffs nicht lesbar", "Buffs not readable")
    end
    return L("Kein Buff vorgesehen", "No buff planned")
end

local function fieldTip(self)
    local m = self.zuiMember
    if not m then
        return
    end
    local r, g, b = D.classColor(m.class)
    local hint
    if not Grp.CanChoose(GB.ctx) then
        hint = m.spell and L("Linksklick: buffen", "Left click: buff") or nil
    elseif m.choice == "unit" then
        hint = L("Eigene Wahl. Rechtsklick: automatisch", "Own choice. Right click: automatic")
    elseif m.choice == "class" then
        hint = L("Wahl für die Klasse. Mausrad: ändern", "Choice for the class. Wheel: change")
    else
        hint = L("Automatisch. Mausrad: ändern", "Automatic. Wheel: change")
    end
    GB.ShowTip(self, m.name or "?", r, g, b, stateText(m), nil, hint)
end

local function headTip(self)
    local row = self.zuiRow
    if not row then
        return
    end
    local r, g, b = D.classColor(row.class)
    local choose = Grp.CanChoose(GB.ctx)
    local text = choose and (row.choice and format(L("%s für die Klasse", "%s for the class"), buffName(row.kind))
        or L("Automatisch", "Automatic")) or nil
    local hint
    if row.spell then
        hint = L("Linksklick: Gruppenversion", "Left click: group version")
    elseif choose then
        hint = row.choice and L("Rechtsklick: automatisch", "Right click: automatic") or L("Mausrad: Segen wählen", "Wheel: choose a blessing")
    end
    GB.ShowTip(self, RM.ClassName(row.class), r, g, b, text, nil, hint)
end

-- Buttons ----------------------------------------------------------------------------------------------------------------------------

local function onEnter(self)
    self.zuiOver = true
    self.zuiHover:Show()
    self.zuiTip(self)
end

local function onLeave(self)
    self.zuiOver = false
    self.zuiHover:Hide()
    GB.HideTip(self)
end

local function changed(self, did)
    if did and self.zuiOver then
        self.zuiTip(self)
    end
end

local function fieldWheel(self, delta)
    changed(self, self.zuiMember and toGroup(Grp.CycleUnit, self.zuiMember, delta > 0 and -1 or 1))
end

local function headWheel(self, delta)
    changed(self, self.zuiRow and toGroup(Grp.CycleClass, self.zuiRow.class, delta > 0 and -1 or 1))
end

local function resetUnit(_, member)
    return Grp.ResetUnit(member)
end

local function resetClass(_, class)
    return Grp.ResetClass(class)
end

local function fieldRight(self)
    changed(self, self.zuiMember and Grp.CanChoose(GB.ctx) and toGroup(resetUnit, self.zuiMember))
end

local function headRight(self)
    changed(self, self.zuiRow and Grp.CanChoose(GB.ctx) and toGroup(resetClass, self.zuiRow.class))
end

-- A glyph on a small dark plate at the lower right corner of the symbol.
local function newMark(b)
    b.zuiPlate = b:CreateTexture(nil, "ARTWORK", nil, 3)
    b.zuiPlate:SetPoint("BOTTOMRIGHT", b.zuiIcon, "BOTTOMRIGHT", 2, -2)
    b.zuiMark = b:CreateTexture(nil, "ARTWORK", nil, 4)
    b.zuiMark:SetPoint("TOPLEFT", b.zuiPlate, "TOPLEFT", 1, -1)
    b.zuiMark:SetPoint("BOTTOMRIGHT", b.zuiPlate, "BOTTOMRIGHT", -1, 1)
end

local function setMark(b, glyph, colorKey)
    b.zuiPlate:SetShown(glyph ~= nil)
    b.zuiMark:SetShown(glyph ~= nil)
    if glyph then
        local r, g, bl = D.color("bg")
        b.zuiPlate:SetColorTexture(r, g, bl, 0.9)
        D.setIcon(b.zuiMark, glyph)
        b.zuiMark:SetVertexColor(D.color(colorKey))
    end
end

local function newButton(right, wheel, tip)
    local b = GB.NewSecure(panel, nil, right)
    b.zuiTip = tip
    b.zuiHover = b:CreateTexture(nil, "BACKGROUND", nil, 2)
    b.zuiHover:SetAllPoints(b)
    b.zuiHover:Hide()
    b.zuiIcon = b:CreateTexture(nil, "ARTWORK", nil, 1)
    newMark(b)
    b:SetScript("OnEnter", onEnter)
    b:SetScript("OnLeave", onLeave)
    b:SetScript("OnMouseWheel", wheel)
    b:EnableMouseWheel(false)
    return b
end

local EDGES = { { "TOPLEFT", "TOPRIGHT" }, { "BOTTOMLEFT", "BOTTOMRIGHT" }, { "TOPLEFT", "BOTTOMLEFT" }, { "TOPRIGHT", "BOTTOMRIGHT" } }

local function fieldAt(i)
    local b = fields[i]
    if b then
        return b
    end
    b = newButton(fieldRight, fieldWheel, fieldTip)
    b.zuiLit = b:CreateTexture(nil, "BACKGROUND", nil, 1)
    b.zuiLit:SetAllPoints(b)
    b.zuiEdges = {}
    for n = 1, #EDGES do
        local line = b:CreateTexture(nil, "BORDER")
        line:SetPoint(EDGES[n][1], b, EDGES[n][1], 0, 0)
        line:SetPoint(EDGES[n][2], b, EDGES[n][2], 0, 0)
        b.zuiEdges[n] = line
    end
    b.zuiIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    b.zuiName = D.text(b, "strong", "small")
    b.zuiName:SetJustifyH("LEFT")
    b.zuiName:SetWordWrap(false)
    b.zuiPin = b:CreateTexture(nil, "ARTWORK", nil, 1)
    b.zuiPin:SetSize(10, 10)
    b.zuiPin:SetPoint("RIGHT", b, "RIGHT", -3, 0)
    D.setIcon(b.zuiPin, "pin")
    b.zuiPin:Hide()
    fields[i] = b
    return b
end

local function headAt(i)
    local b = heads[i]
    if not b then
        b = newButton(headRight, headWheel, headTip)
        b.zuiIcon:SetPoint("CENTER", b, "CENTER", 0, 0)
        heads[i] = b
    end
    return b
end

-- Painting ---------------------------------------------------------------------------------------------------------------------------

local STATE_MARK = { mine = { "check", "success" }, other = { "units", "info" } }

local function paintField(b, m)
    b.zuiMember = m
    if b.pName ~= m.name then
        b.pName = m.name
        b.zuiName:SetText(m.name or "?")
    end
    if b.pSpell ~= m.spell then
        b.pSpell = m.spell
        b.zuiIcon:SetTexture(GB.Texture(m.spell))
    end
    if b.pState ~= m.state or b.pClass ~= m.class or b.pSkip ~= m.skip then
        b.pState, b.pClass, b.pSkip = m.state, m.class, m.skip
        local missing = m.state == "missing"
        local there = m.state == "mine" or m.state == "other"
        local pale = not missing and not there
        local lit = missing and not m.skip
        b.zuiLit:SetShown(lit)
        for i = 1, #b.zuiEdges do
            b.zuiEdges[i]:SetShown(lit)
        end
        if lit then
            local r, g, bl = D.color("text")
            b.zuiLit:SetColorTexture(r, g, bl, 0.09) -- neutral: every class colour stays readable on it
            r, g, bl = D.color("accent")
            for i = 1, #b.zuiEdges do
                b.zuiEdges[i]:SetColorTexture(r, g, bl, 0.9)
            end
        end
        b.zuiIcon:SetDesaturated(pale)
        b.zuiIcon:SetAlpha(pale and 0.35 or 1)
        local r, g, bl = D.classColor(m.class)
        b.zuiName:SetTextColor(r, g, bl, pale and 0.45 or 1)
        local mark = STATE_MARK[m.state]
        if missing and m.skip then
            setMark(b, "pvp", "danger")
        else
            setMark(b, mark and mark[1], mark and mark[2])
        end
    end
    local pinned = m.choice == "unit"
    if b.pPin ~= pinned then
        b.pPin = pinned
        b.zuiPin:SetVertexColor(D.color("muted"))
        b.zuiPin:SetShown(pinned)
    end
end

local function paintHead(b, row)
    b.zuiRow = row
    if b.pClass ~= row.class then
        b.pClass = row.class
        if row.class == "UNKNOWN" then
            D.setIcon(b.zuiIcon, "units")
        else
            b.zuiIcon:SetTexCoord(0, 1, 0, 1)
            b.zuiIcon:SetAtlas("classicon-" .. row.class:lower())
        end
    end
    if b.pChoice ~= row.choice then
        b.pChoice = row.choice
        setMark(b, row.choice and "pin" or nil, "accent")
    end
end

local function restyleButton(b)
    b.pState, b.pChoice, b.pPin = nil, nil, nil
    local r, g, bl = D.color("text")
    b.zuiHover:SetColorTexture(r, g, bl, 0.1)
end

-- Layout -----------------------------------------------------------------------------------------------------------------------------

local function sizesFor(count)
    for i = 1, #SIZES do
        if count <= SIZES[i].count then
            return SIZES[i]
        end
    end
    return SIZES[#SIZES]
end

local function widthOf(name)
    local w = widths[name]
    if not w then
        if measured >= 200 then
            widths, measured = {}, 0
        end
        ruler:SetText(name)
        w = math.ceil(ruler:GetStringWidth()) + 1
        widths[name], measured = w, measured + 1
    end
    return w
end

local function setPlace(b, x, y, w, h, s)
    local size, pad = s.icon, s.pad
    if b.pX ~= x or b.pY ~= y then
        b.pX, b.pY = x, y
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", panel, "TOPLEFT", x, -y)
    end
    if b.pW ~= w or b.pH ~= h then
        b.pW, b.pH = w, h
        b:SetSize(w, h)
    end
    if b.pSize ~= size then
        b.pSize = size
        b.zuiIcon:SetSize(size, size)
        b.zuiPlate:SetSize(MARK, MARK)
        if b.zuiName then
            local px = ns.Pixel.px(1)
            b.zuiIcon:ClearAllPoints()
            b.zuiIcon:SetPoint("LEFT", b, "LEFT", pad + 1, 0)
            b.zuiName:ClearAllPoints()
            b.zuiName:SetPoint("LEFT", b.zuiIcon, "RIGHT", 5, 0)
            b.zuiName:SetPoint("RIGHT", b, "RIGHT", -3, 0)
            for i = 1, 2 do
                b.zuiEdges[i]:SetHeight(px)
                b.zuiEdges[i + 2]:SetWidth(px)
            end
        end
    end
end

-- Would a panel there cover the group or raid frames?
local function coversGroup(x, y, w, h)
    local id = GB.ctx.read.inRaid() and "raid" or "party"
    local item = ns.Layout.Item(id)
    if not item or not item.holder:IsVisible() then
        return false
    end
    local l, b, ew, eh = ns.Layout.Rect(id)
    return x < l + ew and l < x + w and y < b + eh and b < y + h
end

-- Under the button, or above it, or beside it, wherever there is room; its edge in line with the button on the side of the screen
-- centre, so it opens away from what stands in the middle, unless the group frames are there. Root units, from the place the
-- layout gives the button.
local function placePanel(w, h)
    local l, b, ew, eh = ns.Layout.Rect(GB.ID)
    if not l then
        return
    end
    local env = ns.Layout.Env()
    local W, H = env.W, env.H
    local left = l + ew / 2 <= W / 2
    local x, y = left and l + ew - w or l, b - DROP - h
    if y < EDGE then
        y = b + eh + DROP
        if y + h > H - EDGE then
            y = max(EDGE, min(H - EDGE - h, b + eh - h))
            x = left and l + ew + DROP or l - DROP - w
        end
    end
    if coversGroup(x, y, w, h) then
        local other = left and l or l + ew - w
        if other >= EDGE and other + w <= W - EDGE and not coversGroup(other, y, w, h) then
            x = other
        end
    end
    x = max(EDGE, min(W - EDGE - w, x))
    if panel.pX ~= x or panel.pY ~= y or panel.pW ~= w or panel.pH ~= h then
        panel.pX, panel.pY, panel.pW, panel.pH = x, y, w, h
        panel:SetSize(w, h)
        panel:ClearAllPoints()
        panel:SetPoint("BOTTOMLEFT", ns.Root, "BOTTOMLEFT", x, y)
    end
end

local function bringUp(b, wheel)
    if b.pWheel ~= wheel then
        b.pWheel = wheel
        b:EnableMouseWheel(wheel)
    end
    if not b:IsShown() then
        b:Show()
    end
end

local function hideFrom(list, first)
    for i = first, #list do
        local b = list[i]
        if b:IsShown() then
            b.zuiMember, b.zuiRow = nil, nil
            GB.Arm(b, nil)
            GB.HideTip(b)
            b:Hide()
        end
    end
end

-- Out of combat only.
local function build()
    if panel then
        return
    end
    root = GB.NewHolder(GB.NAME .. "PanelRoot", ns.Root)
    root:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", 0, 0)
    GB.Drive(root)
    panel = CreateFrame("Frame", GB.NAME .. "Panel", root)
    panel:SetFrameStrata("HIGH")
    panel:EnableMouse(true)
    panel:SetClampedToScreen(true)
    panel:SetSize(100, 60)
    panel:Hide()
    D.panel(panel)
    ruler = D.text(panel, "strong", "small")
    ruler:Hide()
    local Kit = ns.Kit
    if Kit and Kit.FamilyTrack then
        Kit.FamilyTrack(panel, {})
    end
    local close = ns.Config.IconButton(panel, "close", 22)
    close:SetScript("OnClick", function()
        GP.Close()
    end)
    panel.close = close
    if Kit and Kit.WindowHead then
        local head = Kit.WindowHead(panel, { title = L("Gruppenbuffs", "Group buffs"), pad = PAD, close = close, track = false,
            after = function(_, ink)
                panel.ink = ink
                if ink then
                    note:SetTextColor(ink[1], ink[2], ink[3])
                else
                    note:SetTextColor(D.color("muted"))
                end
            end })
        title = head.Text
        note = D.text(head, "body", "small")
        note:SetPoint("RIGHT", head, "RIGHT", -(Kit.HEAD.clear + 16), 0) -- clear of the end ornament a head material has
        panel.headHeight = Kit.HEAD.height
        head.Track()
    else
        title = D.text(panel, "strong", "label")
        title:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, -7)
        title:SetText(L("Gruppenbuffs", "Group buffs"))
        note = D.text(panel, "body", "small")
        note:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -28, -8)
        close:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -3, -3)
        panel.headHeight = 28
    end
    GP.panel, GP.fields, GP.heads = panel, fields, heads
end

-- Brings the overview in line with the last run; `live` false: there is no group to show, it closes. Out of combat only.
function GP.Update(ctx, live)
    if not open then
        return
    end
    if not live then
        GP.Close()
        return
    end
    if ctx.locked then
        GP.Disarm() -- the auras are not readable yet: nothing is cast on old knowledge
        return
    end
    local s = sizesFor(ctx.count)
    local nameW = NAME_MIN
    for i = 1, ctx.count do
        nameW = max(nameW, widthOf(ctx.roster[i].name or "?"))
    end
    local choose = Grp.CanChoose(ctx)
    nameW = min(nameW, NAME_MAX) + (choose and 12 or 0) -- room for the pin
    local h = s.icon + 2 * s.pad
    local w = s.pad + 1 + s.icon + 5 + nameW + 3
    local y, n, widest = panel.headHeight + PAD, 0, 0
    for c = 1, ctx.classCount do
        local row = ctx.classes[c]
        local head = headAt(c)
        if head.pHover == nil then
            head.pHover = true
            restyleButton(head)
        end
        setPlace(head, PAD, y, h, h, s)
        paintHead(head, row)
        GB.Arm(head, row.spell, row.unit, row.guid, row.guid, row.kind, true)
        bringUp(head, choose)
        local col = 0
        for i = 1, ctx.count do
            local m = ctx.roster[i]
            if m.class == row.class then
                if col == s.line then
                    col, y = 0, y + h + GAP
                end
                n = n + 1
                local b = fieldAt(n)
                if b.pHover == nil then
                    b.pHover = true
                    restyleButton(b)
                end
                setPlace(b, PAD + h + 4 + col * (w + GAP), y, w, h, s)
                paintField(b, m)
                GB.Arm(b, m.spell, m.unit, m.guid, m.id, m.kind, false)
                bringUp(b, choose)
                col = col + 1
                widest = max(widest, col)
            end
        end
        y = y + h + (c < ctx.classCount and GAP + 2 or 0)
    end
    hideFrom(fields, n + 1)
    hideFrom(heads, ctx.classCount + 1)
    if panel.pOpen ~= ctx.open then
        panel.pOpen = ctx.open
        if ctx.open > 0 then
            note:SetFormattedText(L("%d offen", "%d open"), ctx.open)
        else
            note:SetText("")
        end
    end
    local need = title:GetStringWidth() + note:GetStringWidth() + 3 * PAD + 46
    placePanel(max(math.ceil(need), 2 * PAD + h + 4 + widest * (w + GAP) - GAP), y + PAD)
    if not panel:IsShown() then
        panel:Show()
    end
end

-- Switching ----------------------------------------------------------------------------------------------------------------------------

function GP.IsOpen()
    return open
end

-- Nothing is cast from the overview any more until the next Update (the start of a fight).
function GP.Disarm()
    for i = 1, #fields do
        GB.Arm(fields[i], nil)
        GB.HideTip(fields[i])
    end
    for i = 1, #heads do
        GB.Arm(heads[i], nil)
        GB.HideTip(heads[i])
    end
end

function GP.Close()
    if not open or C.inCombat() then
        return
    end
    open = false
    hideFrom(fields, 1)
    hideFrom(heads, 1)
    panel:Hide()
    GB.Now()
end

function GP.Toggle()
    if C.inCombat() then
        return
    end
    if open then
        GP.Close()
    else
        build()
        open = true
        GB.Now()
    end
end

-- The layout moved the button.
function GP.Moved()
    if open and panel:IsShown() and not C.inCombat() then
        placePanel(panel.pW, panel.pH)
    end
end

function GP.Restyle()
    if not panel then
        return
    end
    for name in pairs(widths) do
        widths[name] = nil
    end
    measured = 0
    for i = 1, #fields do
        restyleButton(fields[i])
        fields[i].pSize = nil
    end
    for i = 1, #heads do
        restyleButton(heads[i])
    end
    if panel.ink == nil then
        note:SetTextColor(D.color("muted"))
    end
end
