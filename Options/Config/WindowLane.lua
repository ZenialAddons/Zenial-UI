local ADDON, ns = ...

local D, DB, L, Schema, Controls = ns.D, ns.DB, ns.L, ns.Schema, ns.Controls
local Config = ns.Config

-- "Edit for": the settings window edits the default, or the adjustments of one role or situation. The choice is a
-- select in the scope bar under the header (and the rows of tabs); it stands there on every settings page, outside the
-- scrolling content, and says "You are changing the default" while no lane is chosen. While a lane is chosen the strip next to the select says so
-- and a link "Done" returns to the default. It applies to the whole window until it is changed or the window closes, and is never stored.

local SCOPE_H, STRIP_H = 28, 40 -- height of the scope bar; with a lane it holds two lines of text
Config.SCOPE_H, Config.LANE_STRIP_H = SCOPE_H, STRIP_H
local SELECT_W, SELECT_LANE_W, LIST_W = 180, 250, 220 -- the box is narrower at "Default"; the list is wide enough for every entry
local SIDE_W, HEADER_H = 220, 64

-- nil, or { kind = "roles" | "situations", key } as the player chose it; Controls.lane is what the rows follow now (nil on
-- search results and on the pages that are built in code).
Config.lane = nil

local function window()
    return Config.W
end

-- Choice ---------------------------------------------------------------------------------------------------------------------

local SITUATIONS = { "solo", "party", "dungeon", "raid", "pvp" }

-- The roles that have a place in the window: those the class can take (none when it has only one), and every role the
-- profile holds adjustments for, so that they stay visible and removable. Also the role of the chosen lane.
function Config.LaneRoles()
    local possible = ns.Situation.PossibleRoles()
    local out = {}
    for _, role in ipairs({ "TANK", "HEALER", "DAMAGER" }) do
        local lane = Config.lane
        local chosen = lane and lane.kind == "roles" and lane.key == role
        local listed = chosen or DB.Adjust.Count("roles", role) > 0
        if not listed and #possible > 1 then
            for i = 1, #possible do
                listed = listed or possible[i] == role
            end
        end
        if listed then
            out[#out + 1] = role
        end
    end
    return out
end

-- The entries of the select: Default, the roles (see LaneRoles), the situations.
function Config.LaneValues()
    local values = { { "std", L("Standard", "Default") } }
    local roles = Config.LaneRoles()
    for i = 1, #roles do
        values[#values + 1] = { "roles:" .. roles[i], string.format(L("Rolle: %s", "Role: %s"),
            Controls.LaneName("roles", roles[i])) }
    end
    for i = 1, #SITUATIONS do
        values[#values + 1] = { "situations:" .. SITUATIONS[i], string.format(L("Situation: %s", "Situation: %s"),
            Controls.LaneName("situations", SITUATIONS[i])) }
    end
    return values
end

local function laneValue()
    local lane = Config.lane
    return lane and (lane.kind .. ":" .. lane.key) or "std"
end

-- kind nil: the default.
function Config.SetLane(kind, key)
    Config.lane = kind and { kind = kind, key = key } or nil
    local W = window()
    if W and W.frame:IsShown() then
        Config.Render(true)
    end
end

-- Chooses a lane and shows a page ("Edit adjustments").
function Config.EditLane(kind, key, pageId)
    Config.lane = { kind = kind, key = key }
    local W = window()
    if not (pageId and Config.Select(pageId)) and W and W.frame:IsShown() then
        Config.Render(true)
    end
end

function Config.ResetLane()
    Config.lane = nil
    Controls.lane = nil
end

local function stripText()
    local lane = Config.lane
    local name = Controls.LaneName(lane.kind, lane.key)
    if lane.kind == "roles" then
        return string.format(L("Du änderst Werte nur für die Rolle %s. Alles andere bleibt wie im Standard.",
            "You are changing values for the role %s only. Everything else stays as in the default."), name)
    end
    return string.format(L("Du änderst Werte nur für die Situation %s. Alles andere bleibt wie im Standard.",
        "You are changing values for the situation %s only. Everything else stays as in the default."), name)
end

-- Scope bar -----------------------------------------------------------------------------------------------------------------

function Config.BuildLane(W, frame, header)
    local Kit = Config.Kit
    local bar = CreateFrame("Frame", nil, frame)
    bar:SetPoint("TOPLEFT", frame, "TOPLEFT", SIDE_W + 1, -HEADER_H - 1)
    bar:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, -HEADER_H - 1)
    bar:SetHeight(SCOPE_H)
    bar:Hide()
    bar.bg = bar:CreateTexture(nil, "BACKGROUND")
    bar.bg:SetAllPoints(bar)
    bar.line = bar:CreateTexture(nil, "BORDER")
    bar.line:SetHeight(1)
    bar.line:SetPoint("BOTTOMLEFT", bar, "BOTTOMLEFT", 0, 0)
    bar.line:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", 0, 0)
    W.scopeBar = bar

    local sel = Kit.Select(bar, SELECT_W)
    sel.selectWidth = LIST_W
    sel.frame:SetPoint("LEFT", bar, "LEFT", 24, 0)
    sel.frame.zuiGold = true
    W.laneSelect = sel

    -- no lane: what the window changes
    bar.hint = D.text(bar, "body", "small")
    bar.hint:SetJustifyH("LEFT")
    bar.hint:SetWordWrap(false)
    bar.hint:SetPoint("LEFT", sel.frame, "RIGHT", 14, 0)
    bar.hint:SetPoint("RIGHT", bar, "RIGHT", -24, 0)
    bar.hint:SetText(L("Du änderst den Standard.", "You are changing the default."))

    -- a lane: the strip beside the select
    local strip = CreateFrame("Frame", nil, bar)
    strip:SetPoint("TOPLEFT", sel.frame, "TOPRIGHT", 14, 6)
    strip:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", 0, 0)
    strip:Hide()
    strip.text = D.text(strip, "body", "small")
    strip.text:SetJustifyH("LEFT")
    strip.text:SetJustifyV("MIDDLE")
    strip.text:SetWordWrap(true)
    if strip.text.SetMaxLines then
        strip.text:SetMaxLines(2)
    end
    strip.done = Controls.Link(strip, function()
        Config.SetLane(nil)
    end)
    strip.done:Set(L("Fertig", "Done"))
    strip.done.frame:SetPoint("RIGHT", strip, "RIGHT", -24, 0)
    strip.text:SetPoint("LEFT", strip, "LEFT", 0, 0)
    strip.text:SetPoint("RIGHT", strip.done.frame, "LEFT", -16, 0)
    strip.text:SetHeight(SCOPE_H)
    local function paint()
        local lane = strip:IsShown()
        local r, g, b = D.color("raised")
        bar.bg:SetColorTexture(r, g, b, lane and 0.7 or 0.35)
        if lane then
            bar.line:SetColorTexture(D.color("accent"))
        else
            bar.line:SetColorTexture(D.color("line"))
        end
        strip.text:SetTextColor(D.color("text"))
        bar.hint:SetTextColor(D.color("muted"))
    end
    bar.paint = paint
    paint()
    D.register(bar, Controls.Deferred(bar, function()
        paint()
    end))
    W.laneStrip = strip
    sel.frame:HookScript("OnLeave", function()
        if sel.frame.zuiGold then
            Controls.StyleField(sel.frame, nil)
        end
    end)
end

-- The scope bar stands under the tab row and the pill row (`offset` is their height).
function Config.PlaceScope(offset)
    local W = window()
    local bar = W and W.scopeBar
    if not bar then
        return
    end
    bar:ClearAllPoints()
    bar:SetPoint("TOPLEFT", bar:GetParent(), "TOPLEFT", SIDE_W + 1, -HEADER_H - 1 - (offset or 0))
    bar:SetPoint("TOPRIGHT", bar:GetParent(), "TOPRIGHT", 0, -HEADER_H - 1 - (offset or 0))
    bar:SetHeight(W.scopeH and W.scopeH > 0 and W.scopeH or SCOPE_H)
end

-- Called on every render of the window: decides what the rows follow and shows the select and the strip as that needs.
function Config.ApplyLane()
    local W = window()
    local sel, strip, bar = W.laneSelect, W.laneStrip, W.scopeBar
    if not sel then
        return
    end
    local schemaPage = not W.searching and not Config.custom[Config.GetPage()] and not Config.HeadModuleOff()
    local lane = schemaPage and Config.lane or nil
    Controls.lane = lane
    bar:SetShown(schemaPage)
    sel.frame:SetShown(schemaPage)
    if schemaPage then
        local values = Config.LaneValues()
        sel:Configure({ values = values, current = laneValue(), onPick = function(value)
            local kind, key = string.match(value, "^(%a+):(%w+)$")
            Config.SetLane(kind, key)
        end })
        sel.text:SetText(L("Bearbeiten für: ", "Edit for: ") .. ns.Controls.Select.Label(values, laneValue()))
        sel.frame.zuiGold = lane ~= nil
        sel.frame:SetWidth(lane and SELECT_LANE_W or SELECT_W)
        Controls.StyleField(sel.frame, nil)
    end
    strip:SetShown(lane ~= nil)
    bar.hint:SetShown(schemaPage and lane == nil)
    if lane then
        strip.text:SetText(stripText())
    end
    W.stripOn = lane ~= nil
    W.scopeH = schemaPage and (lane and STRIP_H or SCOPE_H) or 0
    bar.paint()
    -- the preview strip stands under the scope bar, the content under both
    Config.ApplyPreview()
    -- the title stops before the layout button
    W.headRight = W.scaleBox or W.editor.frame
    Config.LayoutHeadModule()
end

-- The adjustments of the chosen lane on a page -----------------------------------------------------------------------------------------

-- The settings of the page that hold an adjustment of the chosen lane: { path, ... }. A row hidden by a rule counts too.
local function adjusted(pageId)
    local lane = Controls.lane
    local out, seen = {}, {}
    if not lane then
        return out
    end
    local list = Schema.Controls(pageId)
    for i = 1, #list do
        local ctl = list[i]
        if ctl.path and not ctl.noSearch and not seen[ctl.path] and Controls.CanAdjust(ctl)
            and DB.Adjust.Get(lane.kind, lane.key, ctl.path) ~= nil then
            seen[ctl.path] = true
            out[#out + 1] = ctl.path
        end
    end
    return out
end

function Config.LaneCount(pageId)
    return #adjusted(pageId)
end

-- The footer text while a lane is chosen: "Rolle Heiler: 3 Anpassungen auf dieser Seite".
function Config.LaneCountText(pageId, entry)
    local lane = Controls.lane
    local n = Config.LaneCount(pageId)
    local what = n == 1 and L("1 Anpassung", "1 adjustment") or string.format(L("%d Anpassungen", "%d adjustments"), n)
    if entry and entry ~= "" then
        return string.format(L("%s: %s bei „%s“", "%s: %s for “%s”"), Controls.LanePhrase(lane.kind, lane.key), what, entry)
    end
    return string.format(L("%s: %s auf dieser Seite", "%s: %s on this page"), Controls.LanePhrase(lane.kind, lane.key), what)
end

-- "Remove adjustments of this page": only the chosen lane, only this page.
function Config.LaneResetPage(pageId)
    local lane = Controls.lane
    local paths = adjusted(pageId)
    for i = 1, #paths do
        DB.Adjust.Set(lane.kind, lane.key, paths[i], nil)
    end
    return #paths
end

-- Live updates ------------------------------------------------------------------------------------------------------------------------------

-- An adjustment was written or removed (in any lane): the row of the path, the links and the footer read again.
function Config.OnAdjust(kind, key, path)
    local W = window()
    if not W or not W.frame:IsShown() then
        return
    end
    Config.OnSetting(path)
    Config.UpdateCount()
end

-- The role or the situation in force changed: the marks of the rows (a diamond is strong while its lane is in force).
function Config.OnLaneSwitch()
    local W = window()
    if not W or not W.frame:IsShown() or W.searching or W.active then
        return
    end
    for i = 1, #W.rows do
        W.rows[i]:UpdateLane()
    end
    Config.RowExtras.RefreshAll()
end
