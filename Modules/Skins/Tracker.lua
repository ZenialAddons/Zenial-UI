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

-- Progress in colour (setting trackerColors, off): the counter of an objective goes from danger over warning to success with its
-- share, a finished objective is dimmed (muted). The objectives come from C_QuestLog.GetQuestObjectives (readable in combat too); a line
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

local headOpts = {} -- reused: the pass allocates nothing
local function familyHeader(header, view, hidden)
    headOpts.text, headOpts.hidden, headOpts.noCreate = header.Text, hidden, C.inCombat()
    headOpts.fontObject = _G.ObjectiveTrackerHeaderFont
    if Kit.FamilyHead(header, view, headOpts) == "defer" then
        return defer()
    end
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
-- background is the client's or the panel belongs to the smart column. The tracker is a reading surface (Kit.ReadingSpec, issue
-- #62): the thin edge of the family and an almost neutral body, so the head, the quest titles and the progress come first.
local function familyPanel(host, off)
    local view = (not off) and family() or nil
    local border = view and Kit.ReadingSpec(view, "bg")
    local panel = host.zuiPanel
    if host.zuiDeco then
        host.zuiDeco:Hide()
    end
    if not panel then
        return
    end
    panel:SetFamilyEdge(nil)
    panel:SetFamilyPlate((border and not border.native) and border or nil, {})
end

-- Only the counter of an open objective ("3/8") takes the progress colour: a colour escape round it, the rest of the line keeps
-- the client's colour. The client writes the text anew on every layout; the own text is known by comparison and never wrapped
-- twice, and the plain text comes back when the counter is no longer coloured. A line without the counter in its text, a secret
-- text and an objective whose numbers cannot be read stay as the client wrote them.
local function shownText(line, fs)
    local current = type(fs.GetText) == "function" and fs:GetText() or nil
    if type(current) ~= "string" or C.secret(current) then
        return nil
    end
    if current == line.zuiTintText then
        return line.zuiBaseText, current
    end
    return current, current
end

local function untint(line, fs)
    local tint = line.zuiTintText
    if tint == nil then
        return
    end
    local base, current = shownText(line, fs)
    if current == tint then
        fs:SetText(base)
    end
    line.zuiTintText, line.zuiBaseText = nil, nil
end

local function channel(v)
    v = math.floor(v * 255 + 0.5)
    return v < 0 and 0 or (v > 255 and 255 or v)
end

local function tintCounter(line, fs, objective, r, g, b)
    local base, current = shownText(line, fs)
    local counter = base and tostring(objective.numFulfilled) .. "/" .. tostring(objective.numRequired)
    local from, to
    if counter then
        from, to = string.find(base, counter, 1, true)
    end
    if not from then
        untint(line, fs)
        return
    end
    local tinted = string.format("%s|cff%02x%02x%02x%s|r%s", base:sub(1, from - 1), channel(r), channel(g), channel(b), counter,
        base:sub(to + 1))
    line.zuiBaseText, line.zuiTintText = base, tinted
    if current ~= tinted then
        fs:SetText(tinted)
    end
end

local function paintLine(line, objective)
    local text = line.Text
    if type(text) == "table" then
        local r, g, b
        if objective ~= nil and not failedStyle(text.colorStyle) then
            r, g, b = progressColor(objective)
        end
        if r and objective.finished ~= true then
            paint(text, lineColor(text.colorStyle))
            tintCounter(line, text, objective, r, g, b)
        elseif r then
            -- finished: the whole line dimmed
            untint(line, text)
            paint(text, r, g, b)
        else
            untint(line, text)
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

-- The quiet form of the progress (always, no change by combat): the full accent bar of the client was the brightest spot of the HUD.
-- The client's fill keeps its value and size but gives up its colour (alpha 0); a line of BAR_LINE px in a softened accent at the
-- bottom of the bar follows it (anchored to the fill, so the value of the client moves it), over a hairline of the whole width; the
-- percentage of the client stays in the middle, on the quiet ground. Only own textures on the own host and the colour of the fill
-- (as before): nothing of the client is moved or resized. The colour the client gave the fill comes back on Restore.
-- Line and hairline lie inside the rim of the compact plate of the family, never on it: BAR_RIM is the depth of that rim in px from
-- the outer edge of the host (read from Media/Families/Plate<Family>Compact.tga; the plain outline without a plate is 1 px, the
-- minimal plate draws no rim), BAR_RIM_SIDE the depth at the ends where the corner of the plate bends further in (the round corners
-- of classic and sweet, the cut corner of tactical). The host lies BAR_PAD px round the bar (Kit.Host, pad), so the line sits
-- rim - pad px above the bottom of the bar and side - pad px in from its ends (the end of the line keeps that distance from the end
-- of the fill, so at 100 % it meets the end of the hairline; below a few px of fill the line has no length). The line reads on the
-- ground of the plate (its body, else the surface of the panel) at BAR_CONTRAST (WCAG) or more: the softened accent, else that colour
-- stepped away from the ground (lighter on a dark plate, darker on a light one). The hairline keeps the line colour of the theme
-- while that stands off the ground; on a plate it melts into, it takes the line colour sunk toward the ground (quiet, but there).
local BAR_LINE, BAR_TRACK, BAR_SOFT, BAR_PAD = 3, 1, 0.4, 1
local BAR_CONTRAST, BAR_TRACK_MIN, BAR_TRACK_SINK = 3, 1.25, 0.6
local BAR_RIM = { classic = 3, suess = 3, comic = 3, signature = 2, tactical = 2, alliance = 2, horde = 2, minimal = 1 }
local BAR_RIM_SIDE = { classic = 4, suess = 7, tactical = 5 }
local BAR_RIM_PLATE, BAR_RIM_PLAIN = 2, 1 -- a family not in the table / no plate
local barColors = setmetatable({}, { __mode = "k" }) -- the client's bar -> its colour before the first restyle

local function barLines(host, bar)
    local fill = type(bar.GetStatusBarTexture) == "function" and bar:GetStatusBarTexture() or nil
    if type(fill) ~= "table" then
        return
    end
    -- above the plate of the family (BORDER) and its body (BACKGROUND), below the percentage (on the client's bar); placed by
    -- placeLines
    local track = host:CreateTexture(nil, "OVERLAY", nil, 6)
    track:SetHeight(Kit.Px(host, BAR_TRACK))
    local line = host:CreateTexture(nil, "OVERLAY", nil, 7)
    line:SetHeight(Kit.Px(host, BAR_LINE))
    host.zuiTrack, host.zuiLine, host.zuiFill = track, line, fill
end

-- Places line and hairline inside the rim (rim / side: depth in px from the outer edge of the host). Anchors of own textures only,
-- and only when the rim changed (a design change); in combat that waits for the pass after it.
local function placeLines(host, bar, rim, side)
    local line, track, fill = host.zuiLine, host.zuiTrack, host.zuiFill
    if not line then
        return
    end
    local up, inset = rim - BAR_PAD, side - BAR_PAD
    up, inset = up > 0 and up or 0, inset > 0 and inset or 0
    if host.zuiLineUp == up and host.zuiLineIn == inset then
        return
    end
    if C.inCombat() then
        return defer()
    end
    host.zuiLineUp, host.zuiLineIn = up, inset
    local y, x = Kit.Px(host, up), Kit.Px(host, inset)
    track:ClearAllPoints()
    track:SetPoint("BOTTOMLEFT", bar, "BOTTOMLEFT", x, y)
    track:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", -x, y)
    line:ClearAllPoints()
    line:SetPoint("BOTTOMLEFT", fill, "BOTTOMLEFT", x, y)
    line:SetPoint("BOTTOMRIGHT", fill, "BOTTOMRIGHT", -x, y)
end

-- WCAG relative luminance and contrast
local function linear(v)
    return v <= 0.03928 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4
end

local function relLum(r, g, b)
    return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
end

local function ratio(x, y)
    if x < y then
        x, y = y, x
    end
    return (x + 0.05) / (y + 0.05)
end

-- The colour of the line on the ground (gr, gg, gb); no allocation (it runs on every layout).
local function lineTint(gr, gg, gb)
    local ground = relLum(gr, gg, gb)
    local r, g, b = mix("accent", "bg", BAR_SOFT)
    if ratio(relLum(r, g, b), ground) >= BAR_CONTRAST then
        return r, g, b
    end
    local to = ground < relLum(r, g, b) and 1 or 0
    local cr, cg, cb = r, g, b
    for step = 1, 10 do
        local t = step / 10
        cr, cg, cb = r + (to - r) * t, g + (to - g) * t, b + (to - b) * t
        if ratio(relLum(cr, cg, cb), ground) >= BAR_CONTRAST then
            break
        end
    end
    return cr, cg, cb
end

-- ground: the colour of the body of the plate, nil for the surface of the panel.
local function paintLines(host, ground)
    local line, track = host.zuiLine, host.zuiTrack
    if line then
        local gr, gg, gb
        if ground then
            gr, gg, gb = ground[1], ground[2], ground[3]
        else
            gr, gg, gb = D.color("bg")
        end
        local r, g, b = lineTint(gr, gg, gb)
        line:SetColorTexture(r, g, b, 1)
        local tr, tg, tb = D.color("line")
        if ratio(relLum(tr, tg, tb), relLum(gr, gg, gb)) < BAR_TRACK_MIN then
            tr, tg, tb = r + (gr - r) * BAR_TRACK_SINK, g + (gg - g) * BAR_TRACK_SINK, b + (gb - b) * BAR_TRACK_SINK
        end
        track:SetColorTexture(tr, tg, tb, 1)
    end
end

-- Compact plate on the bar's panel (the accent of the bar stays), scale marks at 25/50/75 % (tactical): positions from the width
-- only; line and hairline inside its rim, in colours that read on its body.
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
    local plate = compact and compact.plate
    local rim = plate and (BAR_RIM[view.family] or BAR_RIM_PLATE) or BAR_RIM_PLAIN
    placeLines(host, bar, rim, plate and BAR_RIM_SIDE[view.family] or rim)
    paintLines(host, plate and compact.body and compact.body.color or nil)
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
    if barColors[bar] == nil and type(bar.GetStatusBarColor) == "function" then
        local r, g, b, a = bar:GetStatusBarColor()
        barColors[bar] = (type(r) == "number" and not C.secret(r)) and { r, g, b, a or 1 } or false
    end
    bar:SetStatusBarTexture(D.tex[theme.barTexture] or D.tex.BarSoft)
    if type(bar.Label) == "table" then
        Kit.SetFont(bar.Label, "strong")
    end
    local host = bars[progress]
    if host then
        host:Show() -- hidden when the area was switched off
    else
        if C.inCombat() then
            bar:SetStatusBarColor(D.color("accent")) -- the full fill until the own line can be made
            return defer()
        end
        -- the bar keeps Blizzard's size (frames of the client are never resized); the look comes from the texture, the
        -- colours and the panel behind it
        host = Kit.Host(progress, { relative = bar, pad = Kit.Px(progress, BAR_PAD), surface = "bg", level = 0 })
        bars[progress] = host
        barLines(host, bar)
    end
    local r, g, b = D.color("accent")
    bar:SetStatusBarColor(r, g, b, host.zuiLine and 0 or 1)
    familyBar(progress, bar) -- also places and paints the line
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
    if Kit.HasFamilyHead(header) then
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

-- Recovery of a stopped tracker ---------------------------------------------------------------------------------------------

-- The client marks the tracker dirty and lays it out in the next frame; only the end of that pass clears the mark
-- (DirtiableMixin, Blizzard_SharedXML/MixinUtil.lua). A pass that breaks off (in combat, once addon values are involved:
-- ShouldShowMawBuffs reads the player's auras) leaves the mark set, and the tracker then never draws again until a reload. A mark
-- that is still set a look later is such a stop: out of combat the client's own pass runs once more, which also clears the mark.
local HEAL_KEY, HEAL_LOOK, HEAL_PAUSE = "zui_skins_tracker_heal", 1, 10
local suspect, healPause = false, 0

local function heal()
    local container = _G.ObjectiveTrackerFrame
    if healPause > 0 then
        healPause = healPause - 1
        return
    end
    if C.inCombat() or type(container) ~= "table" or C.secret(container.dirty) or container.dirty ~= true
        or type(container.dirtyCallback) ~= "function" then
        suspect = false
        return
    end
    if not suspect then
        suspect = true
        return
    end
    suspect = false
    if not pcall(container.dirtyCallback) then
        healPause = HEAL_PAUSE -- still refused: not every second again
    end
end

-- Dimmed in a fight ---------------------------------------------------------------------------------------------------------
-- With trackerCombatDim the tracker steps back in a fight while the step window of ZENIAL Quest shows the current step
-- (ZenialQuest.StepWindowShown). Only the alpha of the container changes: nothing is hidden, collapsed, moved, untracked or written
-- onto the client's frames, and the item buttons keep working. Under the mouse it is fully visible. Out of a fight no timer runs.
local DIM_KEY, DIM_LOOK, DIM_ALPHA = "zui_skins_tracker_dim", 0.25, 0.35
local dimFrom -- the alpha found before dimming; nil while the tracker is not dimmed

local function stepWindowShown()
    local quest = _G.ZenialQuest
    if type(quest) ~= "table" or type(quest.StepWindowShown) ~= "function" then
        return false
    end
    local ok, shown = pcall(quest.StepWindowShown)
    return ok and shown == true
end

local function dimLook()
    local container = _G.ObjectiveTrackerFrame
    if type(container) ~= "table" then
        return
    end
    local cfg = SK.Switch(AREA)
    local want = cfg ~= nil and cfg.trackerCombatDim == true and C.fighting() and stepWindowShown()
        and C.plain(container:IsMouseOver()) ~= true
    if want and dimFrom == nil then
        local alpha = container:GetAlpha()
        dimFrom = plain(alpha) and alpha or 1
        C.guard(SK.Key(AREA) .. ".dim", setAlpha, container, dimFrom * DIM_ALPHA)
    elseif not want and dimFrom ~= nil then
        local alpha = dimFrom
        dimFrom = nil
        C.guard(SK.Key(AREA) .. ".dim", setAlpha, container, alpha)
    end
end

-- The fight, the option or the switch of the area changed.
local function syncDim()
    local cfg = SK.Switch(AREA)
    if cfg and cfg.trackerCombatDim == true and C.fighting() then
        E.Every(DIM_KEY, DIM_LOOK, dimLook)
    else
        E.Cancel(DIM_KEY)
    end
    dimLook()
end
E.On("PLAYER_REGEN_DISABLED", syncDim, "skins.trackerdim")
E.On("PLAYER_REGEN_ENABLED", syncDim, "skins.trackerdim")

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
    E.Every(HEAL_KEY, HEAL_LOOK, heal)
    syncDim()
end

local function restore()
    E.Cancel(HEAL_KEY)
    syncDim()
    suspect, healPause = false, 0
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
        Kit.FamilyHeadAllOff()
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
                -- the fill shows again: the colour the client gave it, else the accent of the skin
                local c = barColors[bar]
                if c then
                    bar:SetStatusBarColor(c[1], c[2], c[3], c[4])
                else
                    bar:SetStatusBarColor(D.color("accent"))
                end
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
