local ADDON, ns = ...

local C, E, D = ns.C, ns.E, ns.D
local Kit, SK = ns.Kit, ns.Skins

local type, pairs, ipairs = type, pairs, ipairs

-- Area "tracker": the quest tracker (Blizzard_ObjectiveTracker). Restyle only: fonts, colours, the header art, the
-- progress bars and an optional background panel. The tracker keeps its blocks and lays them out itself; the blocks
-- are reused, so everything here is idempotent and styles a block when the client hands it out (GetBlock) and again
-- when a layout ends (EndLayout). The quest item buttons, the find-group buttons and every other child of a block are
-- never read or touched: only the block's header text, its lines and the progress bars are.
local AREA = "tracker"

-- The position of the tracker is a layout item of its own ("tracker"), independent of the skin: ObjectiveTrackerFrame
-- is an Edit Mode system and a right managed frame (Blizzard_ObjectiveTracker.xml: RightManagedFrameTemplate,
-- EditModeObjectiveTrackerSystemTemplate). In the default position the managed container puts it below the minimap
-- (ManagedFrameContainerMixin:UpdateFrame, and the Layout of the container); Edit Mode anchors it in ApplySystemAnchor.
-- A post-hook of each puts the own anchor back (Layout/Systems.lua). The parent stays the container; the item is scalable
-- (SetScaleBase, as every Edit Mode system gets it: EditModeSystemMixin:OnSystemLoad) and the smart column scales it to its
-- width (Layout/Stack.lua).
-- The height is the layout item's: while the tracker counts as default-positioned, ObjectiveTrackerContainerMixin:
-- UpdateHeight sets it to the height of the managed container plus the offset of its first anchor (screen height minus
-- the minimap, which would run past the bottom once the holder sits low). A post-hook of UpdateHeight (a method call
-- from the container's UpdateFrame and RemoveManagedFrame and from ManageFramePositions) sets the height of the holder
-- again (SetHeight is no Edit Mode override); Blizzard reads it back as GetHeight for the space of its modules, which is
-- what is wanted. The item is resizable in height only (width pinned to the tracker's); its default is 360 (it ends above the damage meter's default place at 1080 high; taller trackers are set in the editor). The tracker
-- is not protected in this build; the system checks IsProtected() at run time and only waits for the end of combat
-- when it is.
-- In the smart column the height of the layout item is only the lowest the holder gets: once the tracker has reported what it
-- occupies, the column makes the holder as high as the room under the other members (Layout/Stack.lua, growTracker), so
-- the client lays out all it has; what the tracker occupies (spec.extent) is the content, and the damage meter follows it.
-- spec.extent: from the top of the visible box to the bottom of the nine-slice, which the container anchors to the last module
-- plus bottomModulePadding (Update), so the bottom margin is in it; an empty tracker hides itself. The nine-slice's
-- OnSizeChanged and the frame's OnShow and OnHide report it again.
-- The header "All Objectives" (Text, MinimizeButton, FilterButton) goes out of sight (alpha 0, no mouse) with trackerHeader off
-- and the style on: spec.box gives its height as the top margin, so the frame hangs that much higher and fit makes it that
-- much taller. A collapsed tracker keeps the header (the way to expand it); the module headers ("Quests") are not touched.
local TRACKER_MIN_H, TRACKER_MAX_H = 120, 2000

local function plain(v)
    return type(v) == "number" and not C.secret(v)
end

local function collapsed(container)
    if type(container.IsCollapsed) == "function" then
        return C.call(container.IsCollapsed, container) == true
    end
    return container.isCollapsed == true
end

-- True while the header is to be out of sight.
local function headerOff(container)
    local cfg = SK.Switch(AREA)
    return cfg ~= nil and cfg.trackerHeader == false and not collapsed(container)
end

-- Height from the top of the frame to the bottom of the header, in units of the frame; 0 when it cannot be read.
local function headerHeight(container)
    local header = container.Header
    if type(header) ~= "table" then
        return 0
    end
    local height
    if type(container.GetTop) == "function" and type(header.GetBottom) == "function" then
        local top, bottom = container:GetTop(), header:GetBottom()
        if plain(top) and plain(bottom) then
            height = top - bottom
        end
    end
    if height == nil and type(header.GetHeight) == "function" then
        height = header:GetHeight()
    end
    return plain(height) and height > 0 and height or 0
end

-- The top margin of the visible box inside the frame.
local function topMargin(container)
    return headerOff(container) and headerHeight(container) or 0
end

-- The sides of the visible box inside the frame (left, right; negative: the box reaches over the frame). The client hangs the
-- nine-slice 30 left and 5 right of the frame (Blizzard_ObjectiveTrackerContainer.xml), and the own panel and the quest buttons
-- follow it. Only in the smart column, which sizes its members by the box and lines their panels up: elsewhere the item keeps
-- the width of the frame. Measured from the rectangles of both; the last measured sides stay while one is missing.
local sides = { 0, 0 }
local sideChosen = false

local function sideMargins(container)
    local Stack = ns.Stack
    if not (Stack and Stack.Chosen("tracker")) then
        return 0, 0
    end
    local nine = container.NineSlice
    if type(nine) == "table" and type(nine.GetLeft) == "function" and type(nine.GetRight) == "function"
        and type(container.GetLeft) == "function" and type(container.GetRight) == "function" then
        local nl, nr, fl, fr = nine:GetLeft(), nine:GetRight(), container:GetLeft(), container:GetRight()
        if plain(nl) and plain(nr) and plain(fl) and plain(fr) then
            sides[1], sides[2] = nl - fl, fr - nr
        end
    end
    return sides[1], sides[2]
end

-- Height of a collapsed tracker in units of the frame: the header and the client's bottom padding (read, 10 without
-- one). Collapsed, the client hides the modules but keeps their height, so the nine-slice still ends at the last one
-- (Blizzard_ObjectiveTrackerContainer.lua, Update; Blizzard_ObjectiveTrackerModule.lua, EndLayout).
local function collapsedHeight(container)
    local pad = container.bottomModulePadding
    pad = (plain(pad) and pad >= 0) and pad or 10
    return headerHeight(container) + pad
end

-- What the tracker occupies in units of the holder: from the top of the visible box to the bottom of the nine-slice;
-- collapsed only the header.
local function occupied(frame, holder)
    if type(frame.IsShown) == "function" and not frame:IsShown() then
        return nil, nil, false
    end
    local nine = frame.NineSlice
    if type(frame.GetTop) ~= "function" or type(nine) ~= "table" or type(nine.GetBottom) ~= "function" then
        return nil, nil, true
    end
    local top, bottom = frame:GetTop(), nine:GetBottom()
    local own, base = holder:GetEffectiveScale(), frame:GetEffectiveScale()
    if not (plain(top) and plain(bottom) and plain(own) and plain(base) and own > 0 and base > 0) then
        return nil, nil, true
    end
    local height = (top - topMargin(frame) - bottom) * base / own
    if collapsed(frame) then
        local short = collapsedHeight(frame) * base / own
        if short > 0 and short < height then
            height = short
        end
    end
    if height <= 0 then
        return nil, nil, true
    end
    -- the hint line (TrackerHint.lua) hangs under the content and belongs to what the column has to leave room for
    local hint = SK.Hint and SK.Hint.Height() or 0
    if hint > 0 then
        height = height + hint * base / own
    end
    return nil, height, true
end

-- The frame is as high as the room the column gives it, the content only as high as it is: the part under the content must not
-- take clicks (the damage meter may stand there). Only the hit rectangle of the frame is set (a bottom inset), never its place,
-- size or parent; out of combat only; put back when the area is restored. Frames that take no mouse are not affected.
local hitBottom = 0
local function trimHit(off)
    local frame = _G.ObjectiveTrackerFrame
    if type(frame) ~= "table" or type(frame.SetHitRectInsets) ~= "function" or C.inCombat() then
        return
    end
    local inset = 0
    if off ~= true and SK.Active(AREA) and type(frame.GetHeight) == "function" and type(frame.GetTop) == "function"
        and type(frame.NineSlice) == "table" and type(frame.NineSlice.GetBottom) == "function" then
        local height, top, bottom = frame:GetHeight(), frame:GetTop(), frame.NineSlice:GetBottom()
        if plain(height) and plain(top) and plain(bottom) and not collapsed(frame) then
            inset = math.max(0, height - (top - bottom))
        end
    end
    if math.abs(inset - hitBottom) > 0.5 then
        hitBottom = inset
        C.guard(SK.Key(AREA) .. ".hit", function()
            frame:SetHitRectInsets(0, 0, 0, inset)
            return true
        end)
    end
end

SK.trackerSystem = ns.Systems.New({
    id = "tracker", title = SK.TITLES.tracker, group = "interface",
    place = { point = "TOPRIGHT", anchor = "screen", x = 0, y = -260 }, -- below the minimap, at the right edge
    size = { 260, 360 }, measure = { w = true }, scalable = true, corner = "TOPRIGHT",
    layout = {
        resizable = true,
        minSize = function(w) return { w, TRACKER_MIN_H } end,
        maxSize = function(w) return { w, TRACKER_MAX_H } end,
    },
    path = "modules.skins.trackerLayout",
    find = function() return _G.ObjectiveTrackerFrame end,
    fit = function(frame, holder)
        local height, own, base = holder:GetHeight(), holder:GetEffectiveScale(), frame:GetEffectiveScale()
        if type(height) == "number" and type(own) == "number" and type(base) == "number" and own > 0 and base > 0
            and not C.secret(height) then
            -- the hint line hangs under the content inside the holder: the client lays out only what is left above it
            local wanted = height * own / base + topMargin(frame) - (SK.Hint and SK.Hint.Height() or 0)
            local now = frame:GetHeight()
            if type(now) ~= "number" or C.secret(now) or math.abs(now - wanted) > 0.01 then
                frame:SetHeight(wanted)
            end
            trimHit()
        end
    end,
    box = function(frame)
        local left, right = sideMargins(frame)
        return left, right, topMargin(frame), 0
    end,
    extent = occupied,
    watch = {
        { target = function() local f = _G.ObjectiveTrackerFrame return type(f) == "table" and f.NineSlice or nil end,
            script = "OnSizeChanged" },
        { target = function() return _G.ObjectiveTrackerFrame end, script = "OnShow" },
        { target = function() return _G.ObjectiveTrackerFrame end, script = "OnHide" },
    },
    hooks = {
        { target = function() return _G.ObjectiveTrackerFrame end, name = "ApplySystemAnchor" },
        { target = function() return _G.ObjectiveTrackerFrame end, name = "UpdateHeight", resize = true },
        { target = function() return _G.RightManagedFrameContainer end, name = "UpdateFrame" },
        { target = function() return _G.RightManagedFrameContainer end, name = "Layout" },
    },
})

-- Manager.lua (ObjectiveTrackerManager:Init): the modules of the tracker, global frames
local MODULES = { "ScenarioObjectiveTracker", "UIWidgetObjectiveTracker", "CampaignQuestObjectiveTracker",
    "QuestObjectiveTracker", "AdventureObjectiveTracker", "AchievementObjectiveTracker",
    "MonthlyActivitiesObjectiveTracker", "InitiativeTasksObjectiveTracker", "ProfessionsRecipeTracker",
    "BonusObjectiveTracker", "WorldQuestObjectiveTracker" }
-- ObjectiveTrackerProgressBarTemplate (Blizzard_ObjectiveTrackerShared.xml): the plain progress bar; the bonus and scenario
-- bars have their own templates and animations and are left as they are
local BAR_TEMPLATE = "ObjectiveTrackerProgressBarTemplate"
local BAR_ART = { "BorderLeft", "BorderRight", "BorderMid" }

local hooked = setmetatable({}, { __mode = "k" })  -- hooked frames
local blocks = setmetatable({}, { __mode = "k" })  -- styled blocks
local headers = setmetatable({}, { __mode = "k" }) -- module and container headers -> own record
local bars = setmetatable({}, { __mode = "k" })    -- progress bars -> own record
local own = {}

-- Own frames and lines are made out of combat; what is missing in combat is made after it.
local apply
local function defer()
    E.AfterCombat("zui_skins_tracker", function()
        if SK.Switch(AREA) then -- the area may have been switched off while the window waited
            SK.Run(AREA, apply)
        end
    end)
end

-- Colours ------------------------------------------------------------------------------------------------------------

-- A line's colour follows the style the client gave it (OBJECTIVE_TRACKER_COLOR, ObjectiveTrackerShared.lua): finished
-- objectives green, failed ones and timers red, everything else the text colour.
local function lineColor(style)
    local colors = _G.OBJECTIVE_TRACKER_COLOR
    if type(colors) == "table" and type(style) == "table" then
        if style == colors.Complete then
            return D.color("success")
        elseif style == colors.Failed or style == colors.FailedHighlight or style == colors.TimeLeft
            or style == colors.TimeLeftHighlight then
            return D.color("danger")
        end
    end
    return D.color("text")
end

local function paint(fontString, r, g, b)
    fontString:SetTextColor(r, g, b)
end

-- Progress in colour (setting trackerColors, off): an objective with a counter goes from danger over warning to success with its
-- share, a finished one is dimmed (muted). The objectives come from C_QuestLog.GetQuestObjectives (readable in combat too); a line
-- belongs to the objective with the key the client gave it (the quest module keys its lines by the objective index), never by its
-- text. A value that is secret, a block that is no quest and a line the client coloured as failed or timed keep the client's colour.
local function colorsOn()
    local cfg = SK.Cfg()
    return cfg ~= nil and cfg.trackerColors == true
end

local QUEST_MODULES = { "QuestObjectiveTracker", "CampaignQuestObjectiveTracker" }

local function isQuestBlock(block)
    local module = block.parentModule
    if type(module) ~= "table" or not plain(block.id) then
        return false
    end
    for _, name in ipairs(QUEST_MODULES) do
        if module == _G[name] then
            return true
        end
    end
    return false
end

-- The objectives of a quest block as a list (nil when they cannot be read).
local function objectivesOf(block)
    local QL = _G.C_QuestLog
    if not colorsOn() or type(QL) ~= "table" or type(QL.GetQuestObjectives) ~= "function" or not isQuestBlock(block) then
        return nil
    end
    local list = C.call(QL.GetQuestObjectives, block.id)
    if type(list) == "table" and not C.secret(list) then
        return list
    end
end

local function mix(a, b, t)
    local ar, ag, ab = D.color(a)
    local br, bg, bb = D.color(b)
    return ar + (br - ar) * t, ag + (bg - ag) * t, ab + (bb - ab) * t
end

-- The colour of an objective's progress; nil when it cannot be told (then the client's colour stays).
local function progressColor(objective)
    if type(objective) ~= "table" then
        return nil
    end
    local done, have, need = objective.finished, objective.numFulfilled, objective.numRequired
    if C.secret(done) or C.secret(have) or C.secret(need) then
        return nil
    end
    if done == true then
        return D.color("muted")
    end
    if type(have) ~= "number" or type(need) ~= "number" or need <= 0 then
        return nil
    end
    local share = have / need
    if share < 0 then
        share = 0
    elseif share > 1 then
        share = 1
    end
    if share < 0.5 then
        return mix("danger", "warning", share * 2)
    end
    return mix("warning", "success", (share - 0.5) * 2)
end

local function failedStyle(style)
    local colors = _G.OBJECTIVE_TRACKER_COLOR
    return type(colors) == "table" and type(style) == "table" and (style == colors.Failed or style == colors.FailedHighlight
        or style == colors.TimeLeft or style == colors.TimeLeftHighlight)
end

-- Design family ---------------------------------------------------------------------------------------------------------

-- The visual design families (Design/VisualDesigns.lua) add a drawing layer on the tracker: the plate of the family round the own
-- background panel (Panel:SetFamilyPlate), a head material per family on the module and container headers (3-slice sprite of
-- Media/Families, dark text on the light ones; alliance and horde keep a 2 px line in the header colour, minimal only the title),
-- the colour of the dashes, the compact plate and scale marks on the progress bars, and wrapping titles. The accent, fonts, sizes
-- and colours of the player stay and nothing else is tinted; legacy, raid and modern draw nothing. The view is read once per pass
-- (apply) and kept until the next one. A member of the smart column gets no own plate: the column owns the panel. A switched off
-- background, a hidden container header and a hidden title stay without family art.
local famCache = { id = false }
local famHeaders = setmetatable({}, { __mode = "k" }) -- header -> { band, parts, ribbon }

local function family()
    local VD = ns.VisualDesigns
    if not VD then
        return nil
    end
    local id = VD.Selected()
    if famCache.id ~= id then
        famCache.id = id
        famCache.view = VD.ViewFor({})
    end
    return famCache.view
end

local function luminance(c)
    return 0.299 * c[1] + 0.587 * c[2] + 0.114 * c[3]
end

-- Head material per family (Media/Families, 128 x 32 texels, 1 texel = 1 px: caps of 32 texels, stretching middle, art in rows
-- 0 to `rows` - 1). The band is cut in nine cells: the four top and four bottom rows and the caps stay 1:1, only the middle row
-- cells stretch, so the band grows with the title (the title of the player can be big). `inset` is the border of the material
-- (rows at the top and at the bottom) that does not carry text, `ink` the text colour of a light material (dark text only where it
-- lies completely on light ground), `base` the colour of a dark material (a title colour of too little contrast gets a light one),
-- `fold` the fixed gutter of an open book in the middle (two pages), `ribbon` the reading band that hangs from the top edge beside
-- the fold, below the head.
local HEAD_MEDIA = "Interface\\AddOns\\ZenialUI\\Media\\Families\\"
local HEADS = {
    classic = { texture = HEAD_MEDIA .. "HeadParchment.tga", rows = 20, inset = { 4, 4 }, ink = { 0.165, 0.118, 0.063 } },
    suess = { texture = HEAD_MEDIA .. "HeadBook.tga", rows = 18, inset = { 2, 3 }, ink = { 0.227, 0.145, 0.208 },
        ribbon = HEAD_MEDIA .. "HeadBookRibbon.tga", fold = HEAD_MEDIA .. "HeadBookFold.tga" },
    comic = { texture = HEAD_MEDIA .. "HeadCaption.tga", rows = 20, inset = { 2, 4 }, ink = { 0.043, 0.039, 0.071 } },
    tactical = { texture = HEAD_MEDIA .. "HeadTactical.tga", rows = 20, inset = { 2, 2 }, base = { 0.059, 0.149, 0.125 } },
}
local HEAD_CAP, HEAD_SLICE, HEAD_PAD, TEXT_CONTRAST = 32, 4, 3, 4.5

local function hideHead(rec)
    rec.band:Hide()
    for _, t in pairs(rec.parts) do
        t:Hide()
    end
    rec.ribbon:Hide()
    if rec.fold then
        rec.fold:Hide()
    end
end

-- One cell of the band: texture rectangle (u0..u1, v0..v1), corners as offsets from the left or right edge of the header (x1, x2
-- with their side p1, p2) and from the vertical centre of the header (y1 top, y2 bottom).
local function headCell(header, rec, i, texture, u0, u1, v0, v1, p1, x1, p2, x2, y1, y2)
    local t = rec.parts[i]
    if not t then
        t = header:CreateTexture(nil, "BACKGROUND", nil, 1)
        rec.parts[i] = t
    end
    t:SetTexture(texture)
    t:SetTexCoord(u0, u1, v0, v1)
    t:ClearAllPoints()
    t:SetPoint("TOPLEFT", header, p1, x1, y1)
    t:SetPoint("BOTTOMRIGHT", header, p2, x2, y2)
    t:Show()
    return t
end

-- Size of the title in units: the font size of the title (the font object of the module headers without an own font).
local function titleSize(text)
    local size
    if type(text) == "table" and type(text.GetFont) == "function" then
        local _, s = text:GetFont()
        size = s
    end
    if type(size) ~= "number" or size <= 0 then
        local font = _G.ObjectiveTrackerHeaderFont
        if type(font) == "table" and type(font.GetFont) == "function" then
            local _, s = font:GetFont()
            size = s
        end
    end
    return type(size) == "number" and size > 0 and size or 14
end

-- Height of the vertical centre of the title above (positive) or below (negative) the vertical centre of the header: the offset of
-- its anchor, otherwise measured. The band follows the title, not the header.
local function titleLift(header)
    local text = header.Text
    if type(text) ~= "table" then
        return 0
    end
    if type(text.GetNumPoints) == "function" and text:GetNumPoints() == 1 then
        local point, rel, relPoint, _, y = text:GetPoint(1)
        if point == "LEFT" and rel == header and (relPoint == "LEFT" or relPoint == "CENTER" or relPoint == "RIGHT") and type(y) == "number" then
            return y
        end
    end
    if type(text.GetCenter) == "function" and type(header.GetCenter) == "function" then
        local _, ty = text:GetCenter()
        local _, hy = header:GetCenter()
        if type(ty) == "number" and type(hy) == "number" then
            return ty - hy
        end
    end
    return 0
end

-- Contrast of two colours (WCAG): (lighter + 0.05) / (darker + 0.05).
local function channel(v)
    return v <= 0.03928 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4
end
local function relative(r, g, b)
    return 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b)
end
local function contrast(a, b)
    local x, y = relative(a[1], a[2], a[3]), relative(b[1], b[2], b[3])
    if x < y then
        x, y = y, x
    end
    return (x + 0.05) / (y + 0.05)
end

-- The head of the family on a header: the material or, for the families without one, the line of at most 2 px over the hairline the
-- tracker already has under its header. `hidden`: the header is out of sight.
local function familyHeader(header, view, hidden)
    local rec = famHeaders[header]
    local VD = ns.VisualDesigns
    local spec = view and view.family ~= "modern" and VD.Style(view, "header", "normal")
    local material = spec and HEADS[view.family]
    local line = spec and not material and view.family ~= "minimal" and spec.fill
    if hidden or not (material or line) then
        if rec then
            hideHead(rec)
        end
        return
    end
    if not rec then
        if C.inCombat() then
            return defer()
        end
        rec = { band = header:CreateTexture(nil, "ARTWORK", nil, 1), parts = {}, ribbon = header:CreateTexture(nil, "BACKGROUND", nil, 2) }
        famHeaders[header] = rec
    end
    hideHead(rec)
    if material then
        local u = Kit.Px(header, 1)
        local rows, texture = material.rows, material.texture
        local size = titleSize(header.Text)
        -- text height + 2 x 3 px at least, never lower than the art; the interior is centred on the title
        local height = math.max(rows * u, size + 2 * HEAD_PAD * u)
        local lift = titleLift(header) - (material.inset[2] - material.inset[1]) * u / 2
        local top, bottom = lift + height / 2, lift - height / 2
        local slice = HEAD_SLICE * u
        local cap = HEAD_CAP * u
        local y = { top, top - slice, bottom + slice, bottom }
        local v = { 0, HEAD_SLICE / 32, (rows - HEAD_SLICE) / 32, rows / 32 }
        local cols = {
            { 0, 0.25, "LEFT", 0, "LEFT", cap },
            { 0.25, 0.75, "LEFT", cap, "RIGHT", -cap },
            { 0.75, 1, "RIGHT", -cap, "RIGHT", 0 },
        }
        for c = 1, 3 do
            local col = cols[c]
            for r = 1, 3 do
                headCell(header, rec, (c - 1) * 3 + r, texture, col[1], col[2], v[r], v[r + 1], col[3], col[4], col[5], col[6], y[r], y[r + 1])
            end
        end
        if material.fold then
            local fold = rec.fold
            if not fold then
                fold = header:CreateTexture(nil, "BACKGROUND", nil, 2)
                rec.fold = fold
            end
            fold:SetTexture(material.fold)
            fold:SetTexCoord(0, 1, 0, rows / 32)
            fold:SetDrawLayer("BACKGROUND", 2)
            fold:ClearAllPoints()
            fold:SetPoint("CENTER", header, "CENTER", 0, lift) -- as the page parts: centred on the band
            fold:SetSize(16 * u, height)
            fold:Show()
        end
        if material.ribbon then
            local ribbon = rec.ribbon
            ribbon:SetTexture(material.ribbon)
            ribbon:ClearAllPoints()
            ribbon:SetPoint("TOP", rec.fold or header, "TOP", 17 * u, 0) -- from the top edge of the page
            ribbon:SetSize(14 * u, 28 * u)
            ribbon:SetDrawLayer("BACKGROUND", 3)
            ribbon:Show()
        end
        if type(header.Text) == "table" then
            if material.ink then
                paint(header.Text, material.ink[1], material.ink[2], material.ink[3])
            elseif material.base then
                local r, g, b = D.color("text")
                if type(r) == "number" and contrast({ r, g, b }, material.base) < TEXT_CONTRAST then
                    paint(header.Text, 0.93, 0.95, 0.94)
                end
            end
        end
        return
    end
    local band = rec.band
    band:SetColorTexture(line[1], line[2], line[3], line[4])
    band:ClearAllPoints()
    band:SetPoint("BOTTOMLEFT", header, "BOTTOMLEFT", 0, 2)
    band:SetPoint("BOTTOMRIGHT", header, "BOTTOMRIGHT", 0, 2)
    band:SetHeight(Kit.Px(header, math.min(spec.height or 1, 2)))
    band:Show()
end

-- Dash colour: the family edge material (a dark edge takes the head colour); minimal has no dashes.
local function familyDash(dash, view)
    if type(dash) ~= "table" then
        return false
    end
    local VD = ns.VisualDesigns
    if view and view.family == "minimal" then
        Kit.HideArt(dash)
        return true
    end
    Kit.RestoreArt(dash)
    local border = view and view.family ~= "modern" and VD.Style(view, "border", "normal")
    if not border or not border.edge then
        return false
    end
    local c = border.edge
    if luminance(c) < 0.2 then
        local head = VD.Style(view, "header", "normal")
        c = head and head.fill or c
    end
    paint(dash, c[1], c[2], c[3])
    return true
end

-- Plate of the family on the own background panel (it replaces the plain panel edge); off = the panel is not drawn, the
-- background is the client's or the panel belongs to the smart column.
local function familyPanel(host, off)
    local view = (not off) and family() or nil
    local VD = ns.VisualDesigns
    local border = view and VD.Style(view, "border", "normal")
    local panel = host.zuiPanel
    if host.zuiDeco then
        host.zuiDeco:Hide()
    end
    if not panel then
        return
    end
    panel:SetFamilyEdge(nil)
    panel:SetFamilyPlate((view and not border.native) and border or nil, {})
end

local function paintLine(line, objective)
    local text = line.Text
    if type(text) == "table" then
        local r, g, b
        if objective ~= nil and not failedStyle(text.colorStyle) then
            r, g, b = progressColor(objective)
        end
        if r then
            paint(text, r, g, b)
        else
            paint(text, lineColor(text.colorStyle))
        end
    end
    if type(line.Dash) == "table" then
        paint(line.Dash, D.color("muted"))
        familyDash(line.Dash, family())
    end
end

-- Titles in the accent colour (the text colour while the mouse is over the title), objectives in the text colour,
-- finished ones in the success colour.
local function paintBlock(block)
    local title = block.HeaderText
    if type(title) == "table" then
        paint(title, D.color(block.isHighlighted == true and "text" or "accent"))
    end
    if type(block.usedLines) == "table" then
        local objectives = objectivesOf(block)
        for key, line in pairs(block.usedLines) do
            if type(line) == "table" then
                paintLine(line, objectives and plain(key) and objectives[key] or nil)
            end
        end
    end
end

-- Fonts ---------------------------------------------------------------------------------------------------------------

-- The two shared font objects of the tracker (ObjectiveTrackerFonts.xml): lines and dashes use the line font, module and
-- container headers the header font. The size stays the player's choice (ObjectiveTrackerManager:SetTextSize).
local function fonts()
    Kit.SetFont(_G.ObjectiveTrackerLineFont, "body")
    Kit.SetFont(_G.ObjectiveTrackerHeaderFont, "strong")
end

-- The title is a font string of its own (a bold font), at the size of the line font: it follows the player's choice.
local wrapKept = setmetatable({}, { __mode = "k" }) -- title -> word wrap before the family took it
local function blockFont(block)
    local title, line = block.HeaderText, _G.ObjectiveTrackerLineFont
    if type(title) == "table" then
        local size = type(line) == "table" and type(line.GetFont) == "function" and select(2, line:GetFont())
        Kit.SetFont(title, "strong", type(size) == "number" and size or nil)
        -- a family wraps a long title inside the room it has (the client lays the block out by the height it reports)
        if type(title.SetWordWrap) == "function" then
            if family() then
                if wrapKept[title] == nil then
                    wrapKept[title] = type(title.CanWordWrap) == "function" and title:CanWordWrap() or false
                end
                title:SetWordWrap(true)
            elseif wrapKept[title] ~= nil then
                title:SetWordWrap(wrapKept[title])
                wrapKept[title] = nil
            end
        end
    end
end

-- Headers ---------------------------------------------------------------------------------------------------------------

-- A module or container header: its art (also the glow and the shine, which the client animates through alpha) is
-- transparent, the text takes the text colour and a hairline closes the header.
local function styleHeader(header)
    if type(header) ~= "table" then
        return
    end
    for _, key in ipairs({ "Background", "Shine", "Glow" }) do
        Kit.HideArt(header[key], true)
    end
    if type(header.Text) == "table" then
        paint(header.Text, D.color("text"))
    end
    if headers[header] then
        headers[header]:Show() -- hidden when the area was switched off
    else
        if C.inCombat() then
            return defer()
        end
        headers[header] = Kit.Line(header, "ARTWORK", 1, function(texture, px)
            texture:ClearAllPoints()
            texture:SetPoint("BOTTOMLEFT", header, "BOTTOMLEFT", 0, 2)
            texture:SetPoint("BOTTOMRIGHT", header, "BOTTOMRIGHT", 0, 2)
            texture:SetHeight(px)
        end, "line")
    end
    local container = _G.ObjectiveTrackerFrame
    familyHeader(header, family(), type(container) == "table" and header == container.Header and headerOff(container))
end

-- Progress bars --------------------------------------------------------------------------------------------------------

local function regionsOf(bar)
    if type(bar.GetRegions) ~= "function" then
        return {}
    end
    return { bar:GetRegions() }
end

-- The unnamed background of the bar (a dark blue colour texture) is the one texture that is neither the fill nor one of
-- the keyed border parts.
local function hideBarBackground(bar)
    local fill = type(bar.GetStatusBarTexture) == "function" and bar:GetStatusBarTexture()
    local keyed = {}
    for _, key in ipairs(BAR_ART) do
        keyed[bar[key] or false] = true
    end
    for _, region in ipairs(regionsOf(bar)) do
        if region ~= fill and not keyed[region] and type(region.GetObjectType) == "function"
            and region:GetObjectType() == "Texture" then
            Kit.HideArt(region)
        end
    end
end

-- Compact plate on the bar's panel (the accent of the bar stays), scale marks at 25/50/75 % (tactical): positions from the width only.
local function familyBar(progress, bar)
    local host = bars[progress]
    local VD = ns.VisualDesigns
    if not host then
        return
    end
    local view = family()
    local border = view and view.family ~= "modern" and VD.Style(view, "border", "normal")
    local compact = border and VD.Style(view, "borderCompact", "compact")
    local panel = host.zuiPanel
    if panel then
        panel:SetFamilyEdge(nil)
        panel:SetFamilyPlate(compact, {})
    end
    if border and border.segments then
        local deco = D.FamilyDeco(host)
        deco:Begin()
        local width = bar:GetWidth()
        deco:Segments(bar, border.segments, border, type(width) == "number" and not C.secret(width) and width or nil)
    elseif host.zuiDeco then
        host.zuiDeco:Hide()
    end
end

local function styleBar(progress)
    local bar = progress.Bar
    if type(bar) ~= "table" or progress.template ~= BAR_TEMPLATE then
        return
    end
    local theme = ns.Theme
    for _, key in ipairs(BAR_ART) do
        Kit.HideArt(bar[key])
    end
    hideBarBackground(bar)
    bar:SetStatusBarTexture(D.tex[theme.barTexture] or D.tex.BarSoft)
    bar:SetStatusBarColor(D.color("accent"))
    if type(bar.Label) == "table" then
        Kit.SetFont(bar.Label, "strong")
    end
    if bars[progress] then
        bars[progress]:Show() -- hidden when the area was switched off
    else
        if C.inCombat() then
            return defer()
        end
        -- the bar keeps Blizzard's size (frames of the client are never resized); the look comes from the texture, the
        -- colours and the panel behind it
        bars[progress] = Kit.Host(progress, { relative = bar, pad = Kit.Px(progress, 1), surface = "bg", level = 0 })
    end
    familyBar(progress, bar)
end

-- Modules ------------------------------------------------------------------------------------------------------------------

local function hookBlock(block)
    if SK.Once(hooked, block) and type(block.UpdateHighlight) == "function" then
        SK.Hook(AREA, block, "UpdateHighlight", function(self)
            paintBlock(self)
        end)
    end
end

local function styleBlock(block)
    if type(block) ~= "table" then
        return
    end
    hookBlock(block)
    blockFont(block)
    blocks[block] = true
    paintBlock(block)
end

local function eachBlock(module, fn)
    if type(module.usedBlocks) ~= "table" then
        return
    end
    for _, list in pairs(module.usedBlocks) do
        if type(list) == "table" then
            for _, block in pairs(list) do
                fn(block)
            end
        end
    end
end

local function eachBar(module, fn)
    if type(module.usedProgressBars) ~= "table" then
        return
    end
    for _, progress in pairs(module.usedProgressBars) do
        if type(progress) == "table" then
            fn(progress)
        end
    end
end

local function modules()
    local list = {}
    for _, name in ipairs(MODULES) do
        local module = _G[name]
        if type(module) == "table" then
            list[#list + 1] = module
        end
    end
    return list
end

-- Shared with TrackerHint.lua.
SK.TrackerCollapsed = collapsed
SK.TrackerModules = modules

-- Post-hook of ObjectiveTrackerManager:SetTextSize: the shared font objects have a new size, so do the titles.
local function refreshFonts()
    fonts()
    for _, module in ipairs(modules()) do
        eachBlock(module, blockFont)
    end
end

-- Post-hook of EndLayout: the layout is done, text and colours are final.
local function onLayout(module)
    styleHeader(module.Header)
    eachBlock(module, styleBlock)
    eachBar(module, styleBar)
    if SK.Hint then
        SK.Hint.Request() -- the blocks of this layout are the ones that fit
    end
end

-- Post-hook of GetBlock: before the client puts text into the block, so it is measured with the design font.
local function onGetBlock(module, id, template)
    if type(module.GetExistingBlock) ~= "function" then
        return
    end
    local block = module:GetExistingBlock(id, template)
    if type(block) == "table" then
        styleBlock(block)
    end
end

-- Header "All Objectives" ----------------------------------------------------------------------------------------------

-- Alpha 0 and no mouse on the header and its two buttons (the pattern of Modules/Minimap/Blizzard.lua): the alpha and the
-- mouse state found are remembered and put back; nothing is hidden or written onto the frames.
local headerSaved = setmetatable({}, { __mode = "k" })
local headerIsOff = false
local wasCollapsed = false
local background -- the panel (below)

local function setAlpha(object, alpha)
    object:SetAlpha(alpha)
    return true
end

local function setMouse(object, on)
    object:EnableMouse(on)
    return true
end

local function hideHeaderPart(object, hidden, name)
    if type(object) ~= "table" or type(object.SetAlpha) ~= "function" then
        return
    end
    local rec = headerSaved[object]
    if not rec then
        rec = { alpha = 1 }
        headerSaved[object] = rec
        if type(object.GetAlpha) == "function" then
            rec.alpha = object:GetAlpha()
        end
        if type(object.IsMouseEnabled) == "function" then
            rec.mouse = object:IsMouseEnabled()
        end
    end
    if (rec.hidden == true) == hidden then
        return
    end
    rec.hidden = hidden
    C.guard(name, setAlpha, object, hidden and 0 or rec.alpha)
    if rec.mouse ~= nil and type(object.EnableMouse) == "function" then
        C.guard(name, setMouse, object, (not hidden) and rec.mouse or false)
    end
end

-- Brings the header and the visible box in line with the option; the layout item follows when the state changed.
local function applyHeader(container)
    local header = container.Header
    if type(header) ~= "table" then
        return
    end
    local off = headerOff(container)
    local key = SK.Key(AREA) .. ".header"
    hideHeaderPart(header, off, key)
    hideHeaderPart(header.MinimizeButton, off, key .. ".minimize")
    hideHeaderPart(header.FilterButton, off, key .. ".filter")
    if famHeaders[header] then
        familyHeader(header, family(), off)
    end
    local isCollapsed = collapsed(container)
    if off ~= headerIsOff or isCollapsed ~= wasCollapsed then
        headerIsOff, wasCollapsed = off, isCollapsed
        SK.trackerSystem.Relayout() -- reports what the tracker occupies again: the column closes up under a collapsed one
        background(container) -- the own panel starts at the top of the visible box and ends under a collapsed header
    end
end

-- The option, the collapsed state or the area's switch changed.
function SK.TrackerHeader()
    local container = _G.ObjectiveTrackerFrame
    if type(container) == "table" then
        E.AfterCombat("zui_skins_tracker_header", function()
            C.guard(SK.Key(AREA) .. ".header", applyHeader, container)
        end)
    end
end

-- Background ---------------------------------------------------------------------------------------------------------

-- Which panel the tracker shows: the client's ("client": its nine-slice, whose opacity the player sets in the tracker
-- options), an own one ("own", with its opacity), or none ("none"). A member of the smart column shows the own panel with the
-- opacity of the column (0 = none); anything else follows the background option. The area's switch comes first.
local function panelPlan()
    local cfg = SK.Switch(AREA)
    if not cfg then
        return "client"
    end
    local Stack = ns.Stack
    if Stack and Stack.IsMember("tracker") then
        local smart = Stack.Cfg()
        local opacity = smart and smart.opacity
        opacity = plain(opacity) and math.max(0, math.min(100, opacity)) or 100
        if opacity <= 0 then
            return "none"
        end
        return "own", opacity / 100
    end
    if cfg.trackerBackground == true then
        return "own", 1
    end
    return "client"
end

function background(container)
    local nine = container.NineSlice
    if type(nine) ~= "table" then
        return
    end
    local plan, alpha = panelPlan()
    if plan == "client" then
        if own.container then
            own.container:Hide()
            familyPanel(own.container, true)
        end
        if Kit.RestoreArt(nine) then
            local manager = _G.ObjectiveTrackerManager
            if type(manager) == "table" and type(manager.backgroundAlpha) == "number" then
                nine:SetAlpha(manager.backgroundAlpha)
            end
        end
        return
    end
    if plan == "own" then
        if not own.container then
            own.container = Kit.Host(container, { relative = nine, surface = "bg", level = 0 })
        end
        -- the panel starts at the top of the visible box (below the header while that is out of sight)
        local top = -topMargin(container) / Kit.Scale(container)
        if own.top ~= top and (own.top ~= nil or top ~= 0) then
            own.top = top
            own.container:SetPoint("TOPLEFT", nine, "TOPLEFT", 0, top)
        end
        -- collapsed: the panel ends under the header (the nine-slice keeps the height of the hidden modules)
        local bottom = collapsed(container) and -collapsedHeight(container) / Kit.Scale(container) or false
        if own.bottom ~= bottom and (own.bottom ~= nil or bottom ~= false) then
            own.bottom = bottom
            if bottom then
                own.container:SetPoint("BOTTOMRIGHT", nine, "TOPRIGHT", 0, bottom)
            else
                own.container:SetPoint("BOTTOMRIGHT", nine, "BOTTOMRIGHT", 0, 0)
            end
        end
        own.container:SetAlpha(alpha)
        own.container:Show()
        -- the smart column owns the panel of its members: the family only decorates a panel of the player's own choice
        familyPanel(own.container, ns.Stack ~= nil and ns.Stack.IsMember("tracker") == true)
    elseif own.container then
        own.container:Hide()
        familyPanel(own.container, true)
    end
    Kit.HideArt(nine)
end

local function onBackgroundAlpha(container)
    if type(container.NineSlice) == "table" and panelPlan() ~= "client" then
        Kit.HideArt(container.NineSlice)
    end
end

-- Area --------------------------------------------------------------------------------------------------------------------

-- the content changed its height: the hit rectangle follows (one function for every size change)
local function trimLater() trimHit() end
local function onNineSize()
    E.AfterCombat("zui_skins_tracker_hit", trimLater)
end

local function install()
    local container = _G.ObjectiveTrackerFrame
    if type(container) ~= "table" or type(_G.ObjectiveTrackerManager) ~= "table" then
        error(ns.L("Dem Client fehlt der Questtracker.", "The client lacks the quest tracker."))
    end
    for _, module in ipairs(modules()) do
        if SK.Once(hooked, module) then
            SK.Hook(AREA, module, "EndLayout", onLayout)
            SK.Hook(AREA, module, "GetBlock", onGetBlock)
        end
    end
    if SK.Once(hooked, container) then
        SK.Hook(AREA, container, "SetBackgroundAlpha", onBackgroundAlpha)
        if type(container.SetCollapsed) == "function" then
            SK.Hook(AREA, container, "SetCollapsed", SK.TrackerHeader)
        end
        -- an empty tracker hides itself and a new quest shows it: whether it is a member of the column changes with it
        for _, script in ipairs({ "OnShow", "OnHide" }) do
            C.guard(SK.Key(AREA) .. ".script." .. script, function()
                container:HookScript(script, function()
                    if SK.Active(AREA) then
                        SK.TrackerPanel()
                    end
                end)
                return true
            end)
        end
    end
    -- the content changed its height: the hit rectangle follows (after the pass of the layout item, out of combat)
    if type(container.NineSlice) == "table" and SK.Once(hooked, container.NineSlice) then
        C.guard(SK.Key(AREA) .. ".script.OnSizeChanged", function()
            container.NineSlice:HookScript("OnSizeChanged", onNineSize)
            return true
        end)
    end
    if SK.Once(hooked, _G.ObjectiveTrackerManager) then
        SK.Hook(AREA, _G.ObjectiveTrackerManager, "SetTextSize", refreshFonts)
    end
    if SK.Hint then
        SK.Hint.Install()
    end
    if SK.Sort then
        SK.Sort.Install()
    end
end

-- Styles what exists now. Making own frames (hairlines, panels) happens out of combat; colours and fonts at any time.
function apply()
    local container = _G.ObjectiveTrackerFrame
    famCache.id = false -- the design is read again once per pass
    fonts()
    styleHeader(container.Header)
    for _, module in ipairs(modules()) do
        onLayout(module)
    end
    applyHeader(container)
    background(container)
    trimHit()
    if SK.Hint then
        SK.Hint.Request(true)
    end
    if SK.Sort then
        SK.Sort.Sync()
    end
    if SK.Sounds then
        SK.Sounds.Sync()
    end
    if SK.Auto then
        SK.Auto.Sync()
    end
end

local function restore()
    local container = _G.ObjectiveTrackerFrame
    if type(container) == "table" then
        applyHeader(container)
        background(container)
        trimHit(true)
        if SK.Hint then
            SK.Hint.Restore()
        end
        if SK.Sort then
            SK.Sort.Restore()
        end
        if SK.Sounds then
            SK.Sounds.Restore()
        end
        if SK.Auto then
            SK.Auto.Restore()
        end
        famCache.id = false
        for _, rec in pairs(famHeaders) do
            hideHead(rec)
        end
        for progress, host in pairs(bars) do
            if host.zuiPanel then
                host.zuiPanel:SetFamilyPlate(nil)
                host.zuiPanel:SetFamilyEdge(nil)
            end
            if host.zuiDeco then
                host.zuiDeco:Hide()
            end
        end
        if own.container then
            familyPanel(own.container, true)
        end
        for header, line in pairs(headers) do
            for _, key in ipairs({ "Background", "Shine", "Glow" }) do
                Kit.RestoreArt(header[key])
            end
            line:Hide()
        end
        for progress, host in pairs(bars) do
            local bar = progress.Bar
            if type(bar) == "table" then
                for _, key in ipairs(BAR_ART) do
                    Kit.RestoreArt(bar[key])
                end
                for _, region in ipairs(regionsOf(bar)) do
                    Kit.RestoreArt(region)
                end
            end
            host:Hide()
        end
        for block in pairs(blocks) do
            Kit.RestoreFont(block.HeaderText)
            if type(block.usedLines) == "table" then
                for _, line in pairs(block.usedLines) do
                    if type(line) == "table" then
                        Kit.RestoreArt(line.Dash)
                    end
                end
            end
        end
    end
    Kit.RestoreFont(_G.ObjectiveTrackerLineFont)
    Kit.RestoreFont(_G.ObjectiveTrackerHeaderFont)
end

SK.Register(AREA, {
    Install = install,
    Apply = defer,
    Restore = restore,
})

-- The background option: only the background follows it.
function SK.TrackerBackground()
    local container = _G.ObjectiveTrackerFrame
    if type(container) == "table" then
        E.AfterCombat("zui_skins_tracker_bg", function()
            SK.Run(AREA, background, container)
        end)
    end
end

-- Whether the tracker belongs to the column changed (the layout, Smart Layout, the tracker shown or hidden): one pass in
-- the next frame, after the layout item has reported what the tracker occupies.
function SK.TrackerPanel()
    E.NextFrame("zui_skins_tracker_panel", function()
        SK.TrackerBackground()
        if SK.Hint and SK.Active(AREA) then
            SK.Hint.Request()
        end
        -- the sides of the box count only in the column: the item measures again when that changed
        local Stack = ns.Stack
        local chosen = Stack ~= nil and Stack.Chosen("tracker") == true
        if chosen ~= sideChosen then
            sideChosen = chosen
            SK.trackerSystem.Relayout()
        end
    end)
end
