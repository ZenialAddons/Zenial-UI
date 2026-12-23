local ADDON, ns = ...

-- The ring on the screen (insecure drawing only; it decides nothing, the choice is made by the snippet of Secure.lua).
-- Nothing exists before the first press: the frames are built on the first RV.Show. While the ring is visible an OnUpdate
-- moves the highlight (same maths as the snippet: RX.Pick) and BAG_UPDATE_DELAYED / SPELL_UPDATE_COOLDOWN refresh the icons;
-- hidden, neither runs. Cooldowns follow Modules/ActionBars/Cooldown.lua: duration objects, isActive is never secret,
-- no value is compared or computed.
-- Three states that never share a means: the chosen slot has a 2 px contour in the accent colour outside its frame and full
-- brightness while the others are dimmed; a slot on cooldown has the dark sweep of the cooldown over its icon; a locked slot (not
-- known, none in the bags, not collected) is grey and carries a lock sign on its top left corner. Nothing lies on the middle of an
-- icon, and the decoration takes no mouse: the choice is the angle of the cursor (RX.Pick), the area of a slot does not change.
-- Visual design family: the edge of the family on the panel of every slot (D.FamilyIconFrame), taken again when the design changes.

local C, E, D = ns.C, ns.E, ns.D
local RS, RA, RX = ns.RadialStore, ns.RadialActions, ns.RadialSecure

local RV = {}
ns.RadialView = RV

local RADIUS, ICON = 70, 40
local DIM = 0.6
local RING_GAP, RING_W = 1, 2 -- the contour of the chosen slot: 1 px outside the frame, 2 px wide
local LOCK = 14               -- size of the lock sign; its centre sits on the corner of the frame
local NAME = "ZenialUIRadialRing"
local KEY_CD = "radial.cooldown"
local KEY_ITEM_CD = "radial.cooldown.item"
local KEY_MOUNT = "radial.mountspell"

local sin, cos, rad = math.sin, math.cos, math.rad

RV.frame = nil -- built on the first Show

local state = { n = nil, ox = 0, oy = 0 }

-- Cooldown ---------------------------------------------------------------------------------------------------------------

local function spellCooldown(cd, spellID)
    local info = C_Spell.GetSpellCooldown(spellID)
    if C_Spell.GetSpellCooldownDuration then
        if info and info.isActive then
            cd.zuiOn = true
            cd:SetCooldownFromDurationObject(C_Spell.GetSpellCooldownDuration(spellID), true)
        elseif cd.zuiOn then
            cd.zuiOn = false
            cd:Clear()
        end
        return true
    end
    if type(info) == "table" and type(info.startTime) == "number" and type(info.duration) == "number" then
        cd:SetCooldown(info.startTime, info.duration) -- (0, 0) clears it, no comparison needed
    end
    return true
end

local function itemCooldown(cd, itemID)
    local start, duration = C_Item.GetItemCooldown(itemID)
    -- a secret start/duration cannot be drawn with SetCooldown: no swipe then (and nothing is compared)
    if type(start) == "number" and type(duration) == "number" and not C.secret(start) and not C.secret(duration) then
        cd:SetCooldown(start, duration)
    end
    return true
end

local function mountSpell(id)
    if C_MountJournal and C_MountJournal.GetMountInfoByID then
        local _, spellID = C_MountJournal.GetMountInfoByID(id)
        return spellID
    end
end

local function updateCooldown(f, entry)
    local kind = entry and entry.kind
    if kind == "spell" and C_Spell and C_Spell.GetSpellCooldown then
        C.guard(KEY_CD, spellCooldown, f.cd, entry.id)
    elseif kind == "mount" and C_Spell and C_Spell.GetSpellCooldown then
        local spellID = C.guard(KEY_MOUNT, mountSpell, entry.id)
        if spellID then
            C.guard(KEY_CD, spellCooldown, f.cd, spellID)
        end
    elseif kind == "item" and C_Item and C_Item.GetItemCooldown then
        C.guard(KEY_ITEM_CD, itemCooldown, f.cd, entry.id)
    elseif f.cd.zuiOn then
        f.cd.zuiOn = false
        f.cd:Clear()
    end
end

-- Frames -----------------------------------------------------------------------------------------------------------------

local function cursorPosition()
    local x, y = GetCursorPosition()
    local scale = UIParent:GetEffectiveScale()
    return x / scale, y / scale
end

local function entryFrame(ring, i)
    local f = ring.entries[i]
    if not f then
        f = CreateFrame("Frame", nil, ring)
        f:SetSize(ICON, ICON)
        f.panel = D.panel(f, { surface = "raised" })
        f.tex = f:CreateTexture(nil, "ARTWORK")
        f.tex:SetPoint("TOPLEFT", f, "TOPLEFT", 3, -3)
        f.tex:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -3, 3)
        f.tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        f.cd = CreateFrame("Cooldown", nil, f, "CooldownFrameTemplate")
        f.cd:SetAllPoints(f.tex)
        if f.cd.SetDrawEdge then f.cd:SetDrawEdge(false) end
        if f.cd.SetDrawBling then f.cd:SetDrawBling(false) end
        f.count = D.text(f, "strong", "tiny")
        f.count:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -3, 3)
        -- the contour of the choice, outside the frame (never on the icon); four strips, hidden until chosen
        local deco = CreateFrame("Frame", nil, f)
        deco:SetAllPoints(f)
        deco:SetFrameLevel(f.cd:GetFrameLevel() + 2) -- above the cooldown sweep
        deco:EnableMouse(false)
        f.deco = deco
        f.sel = {}
        local o, w = RING_GAP + RING_W, RING_W
        local sides = {
            { "TOPLEFT", -o, o, "TOPRIGHT", o, o - w },
            { "BOTTOMLEFT", -o, -o + w, "BOTTOMRIGHT", o, -o },
            { "TOPLEFT", -o, o - w, "BOTTOMLEFT", -o + w, -o + w },
            { "TOPRIGHT", o - w, o - w, "BOTTOMRIGHT", o, -o + w },
        }
        for k = 1, 4 do
            local side = sides[k]
            local t = deco:CreateTexture(nil, "OVERLAY")
            t:SetPoint("TOPLEFT", f, side[1], side[2], side[3])
            t:SetPoint("BOTTOMRIGHT", f, side[4], side[5], side[6])
            t:Hide()
            f.sel[k] = t
        end
        f.lock = deco:CreateTexture(nil, "OVERLAY", nil, 1)
        D.setIcon(f.lock, "lock")
        f.lock:SetSize(LOCK, LOCK)
        f.lock:SetPoint("CENTER", f, "TOPLEFT", 2, -2)
        f.lock:Hide()
        f.zuiFam = nil
        ring.entries[i] = f
    end
    return f
end

-- The contour of the choice on one slot (accent colour of the moment).
local function setChosen(f, on)
    local r, g, b = D.color("accent")
    for k = 1, 4 do
        local t = f.sel[k]
        if on then
            t:SetColorTexture(r, g, b, 1)
        end
        t:SetShown(on)
    end
end

-- The edge of the visual design family on the panel of a slot, again only when the design (its cached view) changed.
local function familyFrame(f)
    local VD = ns.VisualDesigns
    local view = VD and VD.ViewFor() or false
    if f.zuiFam == view then
        return
    end
    f.zuiFam = view
    D.FamilyIconFrame(f)
end

-- Free inner space between the icons on the left and right (icon edges at RADIUS - ICON / 2), minus a small margin.
local LABEL_WIDTH = 2 * RADIUS - ICON - 8

-- Greedy word wrap to at most two lines of LABEL_WIDTH; the second line ends in "…" when the rest does not fit.
-- Measured with an unwrapped helper string, so the result does not depend on the label's own wrapping.
local function wrapLabel(ring, text)
    local m = ring.measure
    local function fits(s)
        m:SetText(s)
        return m:GetStringWidth() <= LABEL_WIDTH
    end
    if fits(text) then
        return text
    end
    local lines, cur, rest = {}, "", {}
    for word in text:gmatch("%S+") do
        rest[#rest + 1] = word
    end
    local i = 1
    while i <= #rest and #lines < 2 do
        local word = rest[i]
        local try = cur == "" and word or (cur .. " " .. word)
        if fits(try) then
            cur = try
            i = i + 1
        elseif cur ~= "" then
            lines[#lines + 1] = cur
            cur = ""
        else
            -- a single word wider than the line: cut it by characters
            local n = #word
            while n > 1 and not fits(word:sub(1, n)) do
                n = n - 1
                while n > 1 and word:byte(n + 1) and word:byte(n + 1) >= 128 and word:byte(n + 1) < 192 do
                    n = n - 1 -- do not cut inside a UTF-8 character
                end
            end
            lines[#lines + 1] = word:sub(1, n)
            rest[i] = word:sub(n + 1)
            if rest[i] == "" then
                i = i + 1
            end
        end
    end
    if #lines < 2 and cur ~= "" then
        lines[#lines + 1] = cur
        cur = ""
    end
    if i <= #rest or cur ~= "" then
        -- text is left over: the second line gets the rest and is cut with "…"
        local tail = lines[2] or ""
        local more = { tail }
        if cur ~= "" then more[#more + 1] = cur end
        for k = i, #rest do more[#more + 1] = rest[k] end
        tail = table.concat(more, " "):gsub("^%s+", "")
        while #tail > 0 and not fits(tail .. "…") do
            -- drop the last character (UTF-8 safe)
            tail = tail:gsub("[%z\1-\127\194-\244][\128-\191]*$", "")
        end
        lines[2] = tail .. "…"
    end
    return table.concat(lines, "\n")
end

local function setLabel(ring, idx)
    local info = idx and ring.infos[idx]
    local text = info and info.label or ""
    if type(text) ~= "string" or text == "" then
        ring.label:SetText("")
        return
    end
    ring.label:SetText(wrapLabel(ring, text))
end

local function highlight(ring, idx)
    if ring.selected == idx then
        return
    end
    ring.selected = idx
    for i = 1, ring.slots do
        local f = ring.entries[i]
        if i == idx then
            setChosen(f, true)
            f:SetAlpha(1)
        else
            setChosen(f, false)
            f:SetAlpha(DIM)
        end
    end
    setLabel(ring, idx)
end

local function onUpdate(ring)
    local x, y = cursorPosition()
    highlight(ring, (RX.Pick(x - state.ox, y - state.oy, ring.slots)))
end

-- `live` is the ring of the screen (named, on top, follows the cursor); the settings page builds the same ring without it.
local rings = setmetatable({}, { __mode = "k" }) -- the ring of the screen and those of the settings page

local function buildRing(parent, name, live)
    local ring = CreateFrame("Frame", name, parent)
    rings[ring] = true
    if live then
        ring:SetFrameStrata("FULLSCREEN_DIALOG")
    end
    ring:EnableMouse(false)
    ring:SetSize(RADIUS * 2 + ICON, RADIUS * 2 + ICON)
    ring.entries, ring.infos, ring.list, ring.slots = {}, {}, {}, 0
    ring.label = D.text(ring, "strong", "small")
    ring.label:SetWidth(LABEL_WIDTH)
    ring.label:SetWordWrap(true)
    if ring.label.SetMaxLines then ring.label:SetMaxLines(2) end
    ring.label:SetJustifyH("CENTER")
    ring.label:SetJustifyV("MIDDLE")
    ring.label:SetPoint("CENTER", ring, "CENTER", 0, 0)
    ring.measure = D.text(ring, "strong", "small") -- unwrapped, invisible: only measures the text width
    ring.measure:SetAlpha(0)
    if live then
        ring:SetScript("OnUpdate", onUpdate)
    end
    ring:Hide()
    return ring
end

-- Icon, grey, count and cooldown of one slot from the entry's display info.
local function paint(ring, i)
    local f = ring.entries[i]
    local entry = ring.list[i]
    if not entry then
        ring.infos[i] = nil
        f.lock:Hide()
        f:Hide()
        return
    end
    local info = RA.Info(entry)
    ring.infos[i] = info
    f.tex:SetTexture(info.icon)
    if info.coords then
        f.tex:SetTexCoord(info.coords[1], info.coords[2], info.coords[3], info.coords[4])
    else
        f.tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    end
    local locked = info.missing == true or info.usable == false
    f.tex:SetDesaturated(locked)
    f.lock:SetShown(locked)
    f.count:SetText(entry.kind == "item" and info.count or "")
    updateCooldown(f, entry)
    f:Show()
end

local function refreshVisible()
    local ring = RV.frame
    if ring and ring:IsShown() then
        for i = 1, ring.slots do
            paint(ring, i)
        end
        setLabel(ring, ring.selected)
    end
end

-- The slots of a ring in a circle, each painted from its entry.
local function layout(ring, slots, entries)
    for i = 1, #ring.entries do
        ring.entries[i]:Hide()
    end
    ring.slots = slots
    for i = 1, slots do
        local f = entryFrame(ring, i)
        familyFrame(f)
        local angle = rad((i - 1) * 360 / slots)
        f:ClearAllPoints()
        f:SetPoint("CENTER", ring, "CENTER", RADIUS * sin(angle), RADIUS * cos(angle))
        ring.list[i] = entries[i]
        paint(ring, i)
    end
end

-- Public -----------------------------------------------------------------------------------------------------------------

-- The ring of the settings page: the same frames, circle, icons and label as the ring on the screen, but a child of the page, with
-- no name, no cursor and no events. Empty slots stand pale (the ring on the screen leaves them out); `slot` is the one that
-- stands highlighted with its label in the middle (nil: none).
RV.PREVIEW_SIZE = RADIUS * 2 + ICON
function RV.PreviewRing(parent)
    return buildRing(parent, nil, false)
end

function RV.PreviewPaint(ring, slots, entries, slot)
    layout(ring, slots, entries)
    ring.selected = false
    highlight(ring, slot)
    for i = 1, slots do
        local f = ring.entries[i]
        f:SetAlpha(1) -- a slot that was empty in the last picture
        if not entries[i] then
            f.tex:SetTexture(nil)
            f.count:SetText("")
            f.lock:Hide()
            f:SetAlpha(0.35)
            f:Show()
        end
    end
end

function RV.Hide()
    local ring = RV.frame
    if ring then
        E.Off("BAG_UPDATE_DELAYED", refreshVisible)
        E.Off("SPELL_UPDATE_COOLDOWN", refreshVisible)
        ring:Hide()
        ring.selected = nil
    end
    state.n = nil
end

-- Plain frames, so this is allowed in combat. A ring without an entry in its visible slots draws nothing.
function RV.Show(n)
    local data = RX.shown[n] -- the copy the vault holds: the ring shows what the button fires, also after a change in combat
    if not data or not data.slots or data.slots < 1 then
        RV.Hide()
        return
    end
    local slots = data.slots
    local ring = RV.frame
    if not ring then
        ring = buildRing(UIParent, NAME, true)
        RV.frame = ring
    end
    state.n = n
    state.ox, state.oy = cursorPosition()
    ring:ClearAllPoints()
    ring:SetPoint("CENTER", UIParent, "BOTTOMLEFT", state.ox, state.oy)
    layout(ring, slots, data.entries)
    ring.selected = false -- forces the first highlight pass
    highlight(ring, nil)
    ring:Show()
    E.On("BAG_UPDATE_DELAYED", refreshVisible, "radial.view")
    E.On("SPELL_UPDATE_COOLDOWN", refreshVisible, "radial.view")
end

-- Cooldown, count and grey of the shown ring; nothing happens while it is hidden.
function RV.Refresh(n)
    if state.n and (n == nil or n == state.n) then
        refreshVisible()
    end
end

RX.onPress = function(n) RV.Show(n) end
RX.onRelease = function(n) if n == state.n then RV.Hide() end end
RX.onCancel = function(n) if n == state.n then RV.Hide() end end

-- A new design or style: the slots that exist take the edge of the family and the accent of the choice again (open or not).
E.On("ZUI_THEME_CHANGED", function()
    for ring in pairs(rings) do
        for i = 1, #ring.entries do
            local f = ring.entries[i]
            familyFrame(f)
            setChosen(f, ring.selected ~= nil and ring.selected ~= false and ring.selected == i)
        end
    end
end, "radial.family")
