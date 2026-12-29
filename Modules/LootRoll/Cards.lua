local ADDON, ns = ...

local C = {cards = {}, pool = {}, slots = {}, expanded = {}, heights = {}}
ns.LootRollCards = C
local D, E, M, N, tr = ns.D, ns.E, ns.LootRollModel, ns.LootRollNative, ns.L
local ID = "lootroll" -- the layout item
local NEUTRAL_ICON = 134400

-- Modules/LootRoll: the cards of the loot roll window. The state lives in ns.LootRoll (LootRoll.lua); this file only draws it.
-- A card keeps its place while it exists: arriving decisions change its texts, never its size or
-- the position of its buttons. Gaps between cards close only while no card behind them is still open,
-- or at once when a card was closed with its X.
--
-- A card has two lines beside its icon: the item and the time left, below them the choices (while the roll runs) or the result.
-- The time left is also a thin bar on the lower edge. The list of the group and the own choice open below the card. With the
-- setting "compact" every roll is one line instead (wider, no list). A new roll flashes once in the colour of its quality, so
-- it is noticed. The header of the window shows only while it is placed (layout editor); the window is dragged at a card.

local CARD_W, CARD_H, ROW_W, COMPACT_H, GAP = 240, 46, 340, 26, 4
local HEADER_H = 22
local LIST_ROWS, ROW_H = 8, 14
local LIST_H = (LIST_ROWS + 1) * ROW_H + 8 -- a line for the own choice, then the players
local ICON, PAD, SMALL = 36, 4, 18 -- the icon of a card, its room to the edge, the X and the list button
local TEXT_X = PAD + ICON + 6 -- where the two lines start
local BTN_W, BTN_H, BTN_GAP, LINE2 = 54, 18, 3, 23 -- the choices of a card and the top of their line
local BAR_WIDTH = CARD_W - 2
local URGENT = 10 -- seconds: from here the time left and its bar take the warning colour (issue #62)
local FLASH_TIME, FLASH_TIMES, FLASH_ALPHA = 0.5, 2, 0.6

local function settings() return ns.LootRoll.Settings() end
local function state() return ns.LootRoll.state end
local function width() return settings().compact and ROW_W or CARD_W end
-- The header shows only while the window is placed.
local function headShown() return C.moving == true or C.editing == true end

-- The rolls that already flashed (by their table: an id is used again for a later roll).
C.flashed = setmetatable({}, {__mode = "k"})

-- Colours of the ZENIAL UI design by the key the Utility cards used.
local TONES = {text = "text", muted = "muted", dim = "muted", gold = "accent", online = "success"}
local function tint(fs, key)
    fs:SetTextColor(D.color(TONES[key] or key))
end

local function label(parent, role, size, key)
    local fs = D.text(parent, role, size)
    tint(fs, key or "text")
    return fs
end

----------------------------------------------------------------------
-- Texts and colours
----------------------------------------------------------------------
local function clientText(name, fallback)
    local value = _G[name]
    return type(value) == "string" and value ~= "" and value or fallback
end

local function kindLabel(kind)
    if kind == "NEED" then return clientText("NEED", tr("Bedarf", "Need")) end
    if kind == "GREED" then return clientText("GREED", tr("Gier", "Greed")) end
    if kind == "PASS" then return clientText("PASS", tr("Passen", "Pass")) end
    if kind == "TRANSMOG" then
        local text = clientText("TRANSMOGRIFICATION", "")
        return (text ~= "" and #text <= 12) and text or "Transmog"
    end
    if kind == "WAITING" then return tr("offen", "open") end
    return "?"
end

C.KindLabel = kindLabel

local function actionLabel(action) return kindLabel(M.ActionKind(action)) end

-- How many players of the group chose each kind so far; nil while no decision of the group is known (unknown is not 0).
local function kindCounts(roll)
    if #roll.players == 0 then return nil end
    local counts = {NEED = 0, GREED = 0, TRANSMOG = 0, PASS = 0}
    for _, player in ipairs(roll.players) do
        if counts[player.kind] then counts[player.kind] = counts[player.kind] + 1 end
    end
    return counts
end

local function qualityColor(quality)
    local entry = _G.ITEM_QUALITY_COLORS and _G.ITEM_QUALITY_COLORS[quality or 1]
    if type(entry) == "table" and entry.r then return entry.r, entry.g, entry.b end
    return 1, 1, 1
end

-- "|cffrrggbbName|r" with the class colour, or the plain name.
local function playerName(player)
    local name = player.name or "?"
    local entry = player.class and _G.RAID_CLASS_COLORS and _G.RAID_CLASS_COLORS[player.class]
    if type(entry) ~= "table" or not entry.r then return name end
    return string.format("|cff%02x%02x%02x%s|r", math.floor(entry.r * 255 + .5), math.floor(entry.g * 255 + .5), math.floor(entry.b * 255 + .5), name)
end

local function playerDetail(player)
    local text = playerName(player) .. " (" .. kindLabel(player.kind)
    if player.roll then text = text .. " " .. player.roll end
    return text .. ")"
end

local function ownText(roll)
    local kind = roll.ownChoice or (roll.pendingChoice and M.ActionKind(roll.pendingChoice))
    if not kind then return nil end
    local text = tr("Du: ", "You: ") .. kindLabel(kind)
    local automatic = roll.ownChoice and roll.ownSource == "auto" or (not roll.ownChoice and roll.pendingSource == "auto")
    if automatic then text = text .. tr(" (automatisch)", " (automatic)") end
    return text, automatic == true
end

-- Long status line and its colour key; short form for compact cards.
local function statusText(roll)
    if roll.status == "CANCELLED" then return tr("Ergebnis unbekannt", "Result unknown"), "muted", tr("unbekannt", "unknown") end
    if roll.status == "FINISHED" then
        if roll.winner then
            local key = roll.winner.isSelf and "online" or "gold"
            return tr("Gewinner: ", "Winner: ") .. playerDetail(roll.winner), key, tr("fertig", "done")
        end
        return tr("Alle haben gepasst", "Everyone passed"), "muted", tr("fertig", "done")
    end
    if roll.leader then
        local head = roll.isTied and tr("Gleichstand: ", "Tie: ") or tr("Führend: ", "Leading: ")
        return head .. playerDetail(roll.leader), "text", roll.isTied and tr("gleich", "tie") or ""
    end
    if roll.native and roll.status == "PENDING" then
        return tr("Wahl im Blizzard-Fenster", "Choose in the Blizzard window"), "muted", tr("nativ", "native")
    end
    if roll.status == "WAITING" then
        if roll.match == "ambiguous" then return tr("Nicht eindeutig zuordenbar", "Cannot be matched clearly"), "muted", "?" end
        return tr("Warte auf Ergebnis", "Waiting for the result"), "muted", tr("wartet", "wait")
    end
    return "", "muted", ""
end

----------------------------------------------------------------------
-- Anchor
----------------------------------------------------------------------
-- The place is a layout item (/zui edit); the header is its handle outside the editor as well. C.DEFAULT is the place of the
-- header until the player moves it; the layout templates keep the room of the stack below it free (Presets.LootPlace with
-- C.StackSize).
C.DEFAULT = {point = "CENTER", anchor = "screen", x = 350, y = 200}
C.HEADER_H = HEADER_H

-- Width and height of the window with `n` rolls at once (header and cards, scale 1, no list open).
function C.StackSize(n)
    local compact = settings().compact
    return width(), HEADER_H + (n or 0) * (GAP + (compact and COMPACT_H or CARD_H))
end

local function holderSpec()
    local scale = settings().scale
    local d = C.DEFAULT
    return {title = tr("Loot-Würfe", "Loot rolls"), group = "interface", size = {width() * scale, HEADER_H * scale},
        resizable = false, scalable = false, protected = false,
        default = {point = d.point, anchor = d.anchor, x = d.x, y = d.y}}
end

function C.Holder()
    return ns.Layout.Register(ID, holderSpec())
end

-- Where the dragged holder ended up, as the offsets the layout stores for its TOPLEFT point (root units).
local function dropped(holder)
    local root = ns.Root
    if type(holder.GetLeft) ~= "function" or not root or type(root.GetLeft) ~= "function" then return nil end
    local left, top = holder:GetLeft(), holder:GetTop()
    local rootLeft, rootTop = root:GetLeft(), root:GetTop()
    if not (left and top and rootLeft and rootTop) then return nil end
    local es, rootEs = holder:GetEffectiveScale(), root:GetEffectiveScale()
    return (left * es - rootLeft * rootEs) / rootEs, (top * es - rootTop * rootEs) / rootEs
end

local function stopDrag(holder)
    holder:StopMovingOrSizing()
    local x, y = dropped(holder)
    if x then ns.Layout.Set(ID, {point = "TOPLEFT", anchor = "screen", x = x, y = y}) end
    ns.Layout.ApplyItems({ID})
end

local function createAnchor()
    if C.anchor then return C.anchor end
    local holder = C.Holder()
    local anchor = CreateFrame("Frame", "ZenialUILootRoll", holder)
    anchor:SetSize(width(), HEADER_H)
    anchor:SetScale(settings().scale)
    anchor:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, 0)
    anchor:SetFrameStrata("MEDIUM")
    -- The cards live in a frame of their own on the place of the header, so they show without it.
    local stack = CreateFrame("Frame", nil, holder)
    stack:SetSize(width(), HEADER_H)
    stack:SetScale(settings().scale)
    stack:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, 0)
    stack:SetFrameStrata("MEDIUM")
    stack:Hide()
    C.stack = stack
    holder:SetMovable(true)
    anchor:RegisterForDrag("LeftButton")
    -- The header is a handle of the window: it can be dragged whenever it is on screen (not while the layout editor
    -- is open: the editor moves the item then).
    anchor:EnableMouse(true)
    anchor:SetScript("OnDragStart", function()
        if not C.editing then holder:StartMoving() end
    end)
    anchor:SetScript("OnDragStop", function() stopDrag(holder) end)
    D.panel(anchor, {surface = "raised"})
    anchor.label = label(anchor, "strong", "small", "gold")
    anchor.label:SetText(tr("Loot-Würfe", "Loot rolls"))
    anchor.label:SetPoint("LEFT", 8, 0)
    -- visual design family: the head material of the family on the header of the window (dark title on a light material)
    anchor.Text = anchor.label
    ns.Kit.FamilyHeadTrack(anchor, { text = anchor.label,
        reset = function(text) tint(text, "gold") end,
        after = function(kind) anchor.zuiPanel:SetBodyShown(kind ~= "material") end })
    C.anchor, C.holder = anchor, holder
    return anchor
end

----------------------------------------------------------------------
-- Cards
----------------------------------------------------------------------
local function showTip(owner, build)
    local tip = _G.GameTooltip
    if not tip or not tip.SetOwner then return end
    tip:SetOwner(owner, "ANCHOR_RIGHT")
    build(tip)
    tip:Show()
end

local function hideTip()
    local tip = _G.GameTooltip
    if tip and tip.Hide then tip:Hide() end
end

local function currentRoll(card) return card.rollID ~= nil and state().rolls[card.rollID] or nil end

local function createRows(card)
    if card.rows then return end
    card.rows = {}
    for index = 1, LIST_ROWS do
        local y = -(CARD_H + 3 + index * ROW_H) -- (the first line below the card is the own choice)
        local row = {
            name = label(card, "body", "small", "text"),
            kind = label(card, "body", "small", "dim"),
            roll = label(card, "body", "small", "text"),
        }
        row.name:SetPoint("TOPLEFT", 10, y); row.name:SetWidth(118); row.name:SetWordWrap(false)
        row.kind:SetPoint("TOPLEFT", 132, y); row.kind:SetWidth(62); row.kind:SetWordWrap(false)
        row.roll:SetPoint("TOPRIGHT", -10, y); row.roll:SetWidth(34); row.roll:SetJustifyH("RIGHT")
        card.rows[index] = row
    end
end

-- A button of a card: the ZENIAL UI button; its label, state and look are set on every render.
local function cardButton(card)
    local button = ns.Config.Kit.Button(card)
    button.frame:HookScript("OnEnter", function(self)
        local roll = currentRoll(card)
        if not roll or button.action == nil or self:IsEnabled() then return end
        local reason = roll.native and tr("Wahl im Blizzard-Fenster", "Choose in the Blizzard window") or roll.reasons[button.action]
        if reason then showTip(self, function(tip) tip:SetText(reason, 1, 1, 1, 1, true) end) end
    end)
    button.frame:HookScript("OnLeave", hideTip)
    return button
end

-- A new roll flashes in the colour of its quality: a light over the card that fades, twice.
local function flash(card, r, g, b)
    local tex = card.flash
    if type(tex.CreateAnimationGroup) ~= "function" then return end
    local group = card.flashAnim
    if not group then
        group = tex:CreateAnimationGroup()
        for order = 1, FLASH_TIMES do
            local alpha = group:CreateAnimation("Alpha")
            alpha:SetOrder(order)
            alpha:SetFromAlpha(FLASH_ALPHA)
            alpha:SetToAlpha(0)
            alpha:SetDuration(FLASH_TIME)
            alpha:SetSmoothing("OUT")
        end
        group:SetToFinalAlpha(true)
        group:SetScript("OnFinished", function() tex:Hide() end)
        card.flashAnim = group
    end
    tex:SetColorTexture(r, g, b, 1)
    tex:Show()
    group:Stop()
    group:Play()
end

local function stopFlash(card)
    if card.flashAnim then card.flashAnim:Stop() end
    card.flash:Hide()
end

local function createCard()
    local card = table.remove(C.pool)
    if card then return card end
    card = CreateFrame("Frame", nil, C.stack)
    card:SetSize(CARD_W, CARD_H)
    card:EnableMouse(true)
    -- the window is dragged at a card (not while the layout editor is open: the editor moves the item then)
    card:RegisterForDrag("LeftButton")
    card:SetScript("OnDragStart", function()
        if not C.editing then C.holder:StartMoving() end
    end)
    card:SetScript("OnDragStop", function() stopDrag(C.holder) end)
    D.panel(card, {surface = "panel"})
    -- the light of the flash lies over the whole card, its buttons included (a frame of its own above them; it takes no mouse)
    local light = CreateFrame("Frame", nil, card)
    light:SetPoint("TOPLEFT", -2, 2)
    light:SetPoint("BOTTOMRIGHT", 2, -2)
    if card.GetFrameLevel then light:SetFrameLevel((card:GetFrameLevel() or 0) + 10) end
    card.flash = light:CreateTexture(nil, "OVERLAY")
    card.flash:SetAllPoints(light)
    if card.flash.SetBlendMode then card.flash:SetBlendMode("ADD") end
    card.flash:SetAlpha(0) -- only the flash gives it light
    card.flash:Hide()
    -- visual design family: plate, inner line and body of the family (compact plate while the card is compact: applyMode)
    card.famOpts = {}
    ns.Kit.FamilyTrack(card, card.famOpts)

    local icon = CreateFrame("Button", nil, card)
    icon:SetPoint("TOPLEFT", PAD, -PAD)
    icon:SetSize(ICON, ICON)
    D.panel(icon, {surface = "bg", shadow = false})
    icon.tex = icon:CreateTexture(nil, "ARTWORK")
    icon.tex:SetPoint("TOPLEFT", 3, -3)
    icon.tex:SetPoint("BOTTOMRIGHT", -3, 3)
    icon.count = label(icon, "strong", "small", "text")
    icon.count:SetPoint("BOTTOMRIGHT", -4, 4)
    icon:SetScript("OnEnter", function(self)
        local roll = currentRoll(card)
        if not roll then return end
        showTip(self, function(tip)
            -- Only a roll that is still open can be read through its id.
            if roll.status == "PENDING" and not roll.demo and tip.SetLootRollItem and pcall(tip.SetLootRollItem, tip, roll.rollID) then return end
            if roll.link and tip.SetHyperlink then pcall(tip.SetHyperlink, tip, roll.link) end
        end)
    end)
    icon:SetScript("OnLeave", hideTip)
    icon:SetScript("OnClick", function()
        local roll = currentRoll(card)
        if roll and roll.link then N.Call(_G.HandleModifiedItemClick, roll.link) end
    end)
    card.icon = icon

    card.name = label(card, "strong", "label", "text")
    card.name:SetWordWrap(false)
    card.name:SetJustifyH("LEFT")
    card.sub = label(card, "body", "small", "gold")
    card.sub:SetWordWrap(false)
    card.sub:SetJustifyH("LEFT")
    card.barFill = card:CreateTexture(nil, "ARTWORK")
    -- the time left is the second thing to read after the item: strong, in the text colour (warning colour near the end)
    card.seconds = label(card, "strong", "body", "text")
    card.seconds:SetJustifyH("RIGHT")
    card.status = label(card, "body", "small", "muted")
    card.status:SetWordWrap(false)

    card.buttons = {}
    for index = 1, 3 do
        local button = cardButton(card)
        button.pick = function()
            if card.rollID ~= nil and button.action ~= nil then ns.LootRoll.Choose(card.rollID, button.action) end
        end
        card.buttons[index] = button
    end

    card.toggle = ns.Config.IconButton(card, "down", SMALL)
    card.toggle.icon:SetSize(10, 10)
    card.toggle:SetScript("OnClick", function()
        if card.rollID == nil then return end
        C.expanded[card.rollID] = not C.expanded[card.rollID] or nil
        C.Refresh()
    end)
    card.toggle:HookScript("OnEnter", function(self)
        showTip(self, function(tip) tip:SetText(tr("Gruppenliste ein- oder ausklappen", "Show or hide the group list"), 1, 1, 1, 1, true) end)
    end)
    card.toggle:HookScript("OnLeave", hideTip)

    card.close = ns.Config.IconButton(card, "close", 18)
    card.close.icon:SetSize(10, 10)
    card.close:SetScript("OnClick", function()
        if card.rollID ~= nil then C.Dismiss(card.rollID) end
    end)

    -- Only an open list takes the wheel; otherwise the card would block the camera zoom.
    card:EnableMouseWheel(false)
    card:SetScript("OnMouseWheel", function(self, delta)
        if not C.expanded[self.rollID] then return end
        self.listOffset = math.max(0, (self.listOffset or 0) - delta)
        C.Refresh()
    end)
    return card
end

-- Sets one button of a card: label, size, state and look. Configure only when something changed.
local function paintButton(button, text, width, height, enabled, primary, small)
    -- No key string per call (the tick repaints every button ten times a second): the values themselves are compared.
    if button.paintText == text and button.paintW == width and button.paintH == height and button.paintEnabled == enabled
        and button.paintPrimary == primary and button.paintSmall == small then
        return
    end
    button.paintText, button.paintW, button.paintH = text, width, height
    button.paintEnabled, button.paintPrimary, button.paintSmall = enabled, primary, small
    button:Configure({label = text, run = button.pick, enabled = enabled, primary = primary, width = width})
    button.frame:SetSize(width, height)
    button.text:ClearAllPoints()
    button.text:SetPoint("LEFT", button.frame, "LEFT", 2, 0)
    button.text:SetPoint("RIGHT", button.frame, "RIGHT", -2, 0)
    D.font(button.text, "strong", small and "small" or "body")
end

-- Cards and compact lines share one frame; the mode moves the parts. `large` is the card of two lines.
local function applyMode(card, large)
    if card.large == large then return end
    card.large = large
    card.famOpts.compact = not large
    ns.Kit.Family(card, card.famOpts)
    card:SetWidth(large and CARD_W or ROW_W)
    card.icon:ClearAllPoints(); card.name:ClearAllPoints(); card.sub:ClearAllPoints()
    card.barFill:ClearAllPoints(); card.seconds:ClearAllPoints()
    card.status:ClearAllPoints(); card.toggle:ClearAllPoints(); card.close:ClearAllPoints()
    if large then
        -- line 1: the item, the time left, the X; line 2: the choices or the result, the list button
        card.close:SetPoint("TOPRIGHT", -3, -3)
        card.icon:SetPoint("TOPLEFT", PAD, -PAD); card.icon:SetSize(ICON, ICON)
        card.name:SetPoint("TOPLEFT", TEXT_X, -5); card.name:SetWidth(CARD_W - TEXT_X - 50)
        card.seconds:SetPoint("TOPRIGHT", -(PAD + SMALL + 2), -5); card.seconds:SetWidth(24)
        card.barFill:SetPoint("BOTTOMLEFT", 1, 1); card.barFill:SetSize(BAR_WIDTH, 2)
        card.status:SetPoint("TOPLEFT", TEXT_X, -(LINE2 + 3)); card.status:SetWidth(CARD_W - TEXT_X - PAD - SMALL - BTN_GAP)
        card.toggle:SetPoint("TOPRIGHT", -PAD, -LINE2)
        card.sub:SetPoint("TOPLEFT", 10, -(CARD_H + 3)); card.sub:SetWidth(CARD_W - 20)
        for index, button in ipairs(card.buttons) do
            button.frame:ClearAllPoints()
            button.frame:SetPoint("TOPLEFT", TEXT_X + (index - 1) * (BTN_W + BTN_GAP), -LINE2)
            button.paintText = nil
        end
    else
        card.close:SetPoint("TOPRIGHT", -3, -4)
        card.icon:SetPoint("TOPLEFT", 4, -3); card.icon:SetSize(20, 20)
        card.name:SetPoint("TOPLEFT", 28, -7); card.name:SetWidth(78)
        -- One field: time left while the roll runs, the short status afterwards.
        card.seconds:SetPoint("TOPLEFT", 108, -8); card.seconds:SetWidth(44)
        -- The buttons end left of the X, so a card that moves up never puts a button under it.
        for index, button in ipairs(card.buttons) do
            button.frame:ClearAllPoints()
            button.frame:SetPoint("TOPLEFT", 156 + (index - 1) * 53, -2)
            button.paintText = nil
        end
        card.sub:Hide(); card.status:Hide(); card.barFill:Hide(); card.toggle:Hide()
    end
    card.seconds:SetJustifyH(large and "RIGHT" or "CENTER")
    card.icon.count:SetShown(large)
end

local function renderList(card, roll)
    createRows(card)
    local players = roll.players
    card.listOffset = math.min(card.listOffset or 0, math.max(0, #players - LIST_ROWS))
    for index, row in ipairs(card.rows) do
        local player = players[card.listOffset + index]
        if player then
            row.name:SetText((player.isWinner and "> " or "") .. playerName(player))
            row.kind:SetText(kindLabel(player.kind))
            row.roll:SetText(player.roll and tostring(player.roll) or "")
            tint(row.name, player.isWinner and "gold" or "text")
        elseif index == 1 and #players == 0 then
            row.name:SetText(roll.match == "ambiguous" and tr("Nicht eindeutig zuordenbar", "Cannot be matched clearly")
                or tr("Noch keine Entscheidungen bekannt", "No decisions known yet"))
            row.kind:SetText(""); row.roll:SetText("")
            tint(row.name, "muted")
        else
            row.name:SetText(""); row.kind:SetText(""); row.roll:SetText("")
        end
    end
end

local function showList(card, on)
    if not card.rows then return end
    for _, row in ipairs(card.rows) do
        row.name:SetShown(on); row.kind:SetShown(on); row.roll:SetShown(on)
    end
end

local function render(card, roll, large, now)
    applyMode(card, large)
    card.icon.tex:SetTexture(roll.icon or NEUTRAL_ICON)
    local r, g, b = qualityColor(roll.quality)
    card.icon.zuiPanel:SetBorderColor(r, g, b, 1)
    card.name:SetText(roll.name or "?")
    card.name:SetTextColor(r, g, b)
    card.icon.count:SetText((roll.count or 1) > 1 and tostring(roll.count) or "")

    local pending = roll.status == "PENDING"
    card.close:SetShown(not pending)
    local left = math.max(0, roll.endsAt - now)
    -- The own choice does not end the roll: the time runs on for the others until the result is there or the time is over.
    local running = pending or (roll.status == "WAITING" and left > 0)
    -- the last seconds of an open roll: warning colour on the time and its bar (the number itself says it without colour)
    local urgent = pending and left <= URGENT
    card.barFill:SetColorTexture(D.color(urgent and "warning" or "accent"))
    card.seconds:SetText(running and string.format("%d", math.ceil(left)) or "")
    local automatic = false
    if large then
        tint(card.seconds, urgent and "warning" or "text")
        local fraction = (running and roll.duration and roll.duration > 0) and math.min(1, left / roll.duration) or 0
        card.barFill:SetWidth(math.max(1, BAR_WIDTH * fraction))
        card.barFill:SetShown(running)
        local own
        own, automatic = ownText(roll)
        local parts = {own}
        if roll.bop then parts[#parts + 1] = clientText("ITEM_BIND_ON_PICKUP", tr("Beim Aufheben gebunden", "Binds when picked up")) end
        tint(card.sub, "gold")
        card.sub:SetText(table.concat(parts, "  |  "))
    end

    -- the choices of a card give their line to the result once the roll no longer runs; a compact line keeps them
    local choices = running or not large
    local counts = kindCounts(roll)
    for index, button in ipairs(card.buttons) do
        local action = roll.offers[index]
        button.action = action
        button.frame:SetShown(action ~= nil and choices)
        if action ~= nil then
            local enabled = pending and roll.allowed[action] == true and not roll.native
            local chosen = roll.ownChoice or (roll.pendingChoice and M.ActionKind(roll.pendingChoice))
            local count = counts and counts[M.ActionKind(action)]
            paintButton(button, actionLabel(action) .. (count and (" " .. count) or ""), large and BTN_W or 51, large and BTN_H or 22,
                enabled, chosen == M.ActionKind(action), true)
        end
    end

    local text, key, short = statusText(roll)
    card.status:SetText(large and text or "")
    tint(card.status, key)
    if large then
        card.status:SetShown(not choices)
    else
        card.seconds:SetText(running and string.format("%d", math.ceil(left)) or short)
        tint(card.seconds, running and (urgent and "warning" or "text") or key)
    end

    local expanded = large and C.expanded[roll.rollID] == true
    if large then
        if card.toggleOpen ~= expanded then
            card.toggleOpen = expanded
            D.setIcon(card.toggle.icon, expanded and "up" or "down")
        end
        -- the list holds the group and the own choice (the chosen button already shows a choice made by hand): its button
        -- shows once there is something to read
        card.toggle:SetShown(#roll.players > 0 or expanded or automatic == true)
        card.sub:SetShown(expanded)
    end
    card:EnableMouseWheel(expanded)
    if expanded then renderList(card, roll) end
    showList(card, expanded)
    card:SetHeight(large and (CARD_H + (expanded and LIST_H or 0)) or COMPACT_H)
end

----------------------------------------------------------------------
-- Places
----------------------------------------------------------------------
local function release(rollID)
    local card = C.cards[rollID]
    C.cards[rollID] = nil
    C.slots[rollID], C.expanded[rollID] = nil, nil
    if not card then return end
    card.rollID, card.listOffset = nil, nil
    stopFlash(card)
    card:Hide()
    C.pool[#C.pool + 1] = card
end

local function releaseAll()
    for rollID in pairs(C.cards) do release(rollID) end
    C.slots, C.expanded, C.heights = {}, {}, {}
end

-- `close` (an X click) closes every gap at once; otherwise a gap waits for the open cards behind it.
local function assignSlots(current, close)
    local live = {}
    for _, rollID in ipairs(current.order) do live[rollID] = true end
    for rollID in pairs(C.slots) do
        if not live[rollID] then C.slots[rollID], C.expanded[rollID] = nil, nil end
    end
    local taken, maxSlot = {}, 0
    for _, slot in pairs(C.slots) do taken[slot] = true; maxSlot = math.max(maxSlot, slot) end
    -- A new card takes the first free place.
    for _, rollID in ipairs(current.order) do
        if not C.slots[rollID] then
            local slot = 1
            while taken[slot] do slot = slot + 1 end
            C.slots[rollID], taken[slot], maxSlot = slot, true, math.max(maxSlot, slot)
        end
    end
    local gap
    for slot = 1, maxSlot do
        if not taken[slot] then gap = slot; break end
    end
    if not gap then return end
    for rollID, slot in pairs(C.slots) do
        if not close and slot > gap and current.rolls[rollID].status == "PENDING" then return end
    end
    local ordered = {}
    for rollID in pairs(C.slots) do ordered[#ordered + 1] = rollID end
    table.sort(ordered, function(a, b) return C.slots[a] < C.slots[b] end)
    for index, rollID in ipairs(ordered) do C.slots[rollID] = index end
    C.heights = {}
end

-- The rolls that have a card: a roll closed with its X stays in the state until it ends, without a card.
local function shown(all)
    local order = {}
    for _, rollID in ipairs(all.order) do
        if not all.rolls[rollID].dismissed then order[#order + 1] = rollID end
    end
    return {order = order, rolls = all.rolls}
end

function C.Refresh(close)
    local current = shown(state())
    if #current.order == 0 then
        releaseAll()
        if C.stack then C.stack:Hide() end
        if C.anchor and not headShown() then C.anchor:Hide() end
        return
    end
    local anchor = createAnchor()
    local stack = C.stack
    stack:Show()
    anchor:SetShown(headShown())
    assignSlots(current, close)
    for rollID in pairs(C.cards) do
        if not current.rolls[rollID] or current.rolls[rollID].dismissed then release(rollID) end
    end
    local now = N.Now()
    local cfg = settings()
    local compactAll = cfg.compact
    local up = cfg.grow == "up"
    local bySlot, maxSlot = {}, 0
    for _, rollID in ipairs(current.order) do
        local card = C.cards[rollID]
        local roll = current.rolls[rollID]
        local fresh = false
        if not card then
            card = createCard()
            card.rollID = rollID
            C.cards[rollID] = card
            card:Show()
            -- a roll that just started is new on screen: it flashes once
            if roll.status == "PENDING" and not C.flashed[roll] then
                C.flashed[roll] = true
                fresh = true
            end
        end
        local slot = C.slots[rollID]
        bySlot[slot], maxSlot = card, math.max(maxSlot, slot)
        render(card, roll, not compactAll, now)
        if fresh then flash(card, qualityColor(roll.quality)) end
    end
    -- An empty place keeps its height so the cards behind it do not move. The cards start on the place of the header, or
    -- next to it while it shows.
    local y = headShown() and (HEADER_H + GAP) or 0
    for slot = 1, maxSlot do
        local card = bySlot[slot]
        local height
        if card then
            height = card:GetHeight()
            C.heights[slot] = height
        else
            -- An empty place keeps the height it last had, e.g. after an opened list, until the gap closes.
            height = C.heights[slot] or (compactAll and COMPACT_H or CARD_H)
        end
        if card then
            card:ClearAllPoints()
            if up then card:SetPoint("BOTTOMLEFT", stack, "BOTTOMLEFT", 0, y)
            else card:SetPoint("TOPLEFT", stack, "TOPLEFT", 0, -y) end
        end
        y = y + height + GAP
    end
end

function C.Dismiss(rollID)
    hideTip()
    if ns.LootRoll.Dismiss(rollID) then C.Refresh(true) end
end

-- Shows the header without a roll (while the layout editor is open), so the window can be placed while nothing is going on.
function C.SetMoving(active)
    local anchor = createAnchor()
    C.moving = active == true
    anchor:SetShown(headShown())
    -- the cards stand next to the header while it shows, on its place otherwise
    if #state().order > 0 then C.Refresh() end
end

-- Registers the layout item (so the editor lists it before the first roll).
function C.Ensure()
    C.Holder()
end

-- The layout editor is open: the header is shown without a roll and is moved by the editor.
E.On("ZUI_EDITOR", function(_, active)
    C.editing = active == true
    if C.anchor or (C.editing and ns.LootRoll.active) then C.SetMoving(C.editing) end
end, "lootroll")

-- A new scale or direction, or another profile.
function C.SettingsChanged()
    if not C.anchor then return end
    local scale = settings().scale
    C.anchor:SetScale(scale); C.anchor:SetWidth(width())
    C.stack:SetScale(scale); C.stack:SetWidth(width())
    C.Holder()
    C.Refresh()
end

E.On("ZUI_THEME_CHANGED", function()
    if C.anchor then C.Refresh() end
end, "lootroll")

function C.HideAll()
    releaseAll()
    if C.stack then C.stack:Hide() end
    if C.anchor then C.anchor:Hide() end
end
