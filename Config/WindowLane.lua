local ADDON, ns = ...

local D, DB, L, Schema, Controls = ns.D, ns.DB, ns.L, ns.Schema, ns.Controls
local Config = ns.Config

-- "Edit for": the settings window edits the default, or the adjustments of one role or situation. The choice is a
-- select in the header; while a lane is chosen a strip under the header says so and a link "Done" returns to the default.
-- It applies to the whole window until it is changed or the window closes, and is never stored.

local STRIP_H = 28
Config.LANE_STRIP_H = STRIP_H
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

-- Header and strip -------------------------------------------------------------------------------------------------------------

function Config.BuildLane(W, frame, header)
    local Kit = Config.Kit
    local sel = Kit.Select(header, SELECT_W)
    sel.selectWidth = LIST_W
    sel.frame:SetPoint("RIGHT", W.editor.frame, "LEFT", -10, 0)
    sel.frame.zuiGold = true
    W.laneSelect = sel

    local strip = CreateFrame("Frame", nil, frame)
    strip:SetPoint("TOPLEFT", frame, "TOPLEFT", SIDE_W + 1, -HEADER_H - 1)
    strip:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, -HEADER_H - 1)
    strip:SetHeight(STRIP_H)
    strip:Hide()
    strip.bg = strip:CreateTexture(nil, "BACKGROUND")
    strip.bg:SetAllPoints(strip)
    strip.line = strip:CreateTexture(nil, "BORDER")
    strip.line:SetHeight(1)
    strip.line:SetPoint("BOTTOMLEFT", strip, "BOTTOMLEFT", 0, 0)
    strip.line:SetPoint("BOTTOMRIGHT", strip, "BOTTOMRIGHT", 0, 0)
    strip.text = D.text(strip, "body", "small")
    strip.text:SetJustifyH("LEFT")
    strip.text:SetWordWrap(false)
    strip.text:SetPoint("LEFT", strip, "LEFT", 24, 0)
    strip.done = Controls.Link(strip, function()
        Config.SetLane(nil)
    end)
    strip.done:Set(L("Fertig", "Done"))
    strip.done.frame:SetPoint("RIGHT", strip, "RIGHT", -24, 0)
    strip.text:SetPoint("RIGHT", strip.done.frame, "LEFT", -16, 0)
    local function paint()
        local r, g, b = D.color("raised")
        strip.bg:SetColorTexture(r, g, b, 0.7)
        strip.line:SetColorTexture(D.color("accent"))
        strip.text:SetTextColor(D.color("text"))
    end
    paint()
    D.register(strip, Controls.Deferred(strip, function()
        paint()
    end))
    W.laneStrip = strip
    sel.frame:HookScript("OnLeave", function()
        if sel.frame.zuiGold then
            Controls.StyleField(sel.frame, nil)
        end
    end)
end

-- The lane strip stands under the tab row and the pill row (`offset` is their height).
function Config.PlaceLaneStrip(offset)
    local strip = window().laneStrip
    if not strip then
        return
    end
    strip:ClearAllPoints()
    strip:SetPoint("TOPLEFT", strip:GetParent(), "TOPLEFT", SIDE_W + 1, -HEADER_H - 1 - (offset or 0))
    strip:SetPoint("TOPRIGHT", strip:GetParent(), "TOPRIGHT", 0, -HEADER_H - 1 - (offset or 0))
end

-- Called on every render of the window: decides what the rows follow and shows the select and the strip as that needs.
function Config.ApplyLane()
    local W = window()
    local sel, strip = W.laneSelect, W.laneStrip
    if not sel then
        return
    end
    local schemaPage = not W.searching and not Config.custom[Config.GetPage()]
    local lane = schemaPage and Config.lane or nil
    Controls.lane = lane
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
    if lane then
        strip.text:SetText(stripText())
    end
    W.stripOn = lane ~= nil
    -- the preview strip stands under the lane strip, the content under both
    Config.ApplyPreview()
    -- the title stops before the select, or before the layout button when there is none
    local right = schemaPage and sel.frame or W.editor.frame
    W.title:ClearAllPoints()
    W.title:SetPoint("TOPLEFT", W.header, "TOPLEFT", SIDE_W + 24, -10)
    W.title:SetPoint("TOPRIGHT", right, "TOPLEFT", -12, 14)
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
end
