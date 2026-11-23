local ADDON, ns = ...

local C, D, E, NP = ns.C, ns.D, ns.E, ns.NP

local L = ns.L
local secret = C.secret
local ALPHA_ON, ALPHA_OFF = C.ALPHA_ON, C.ALPHA_OFF
local Kit = NP.Kit
local define, yes, newFrame, newText, newIcon, styleText, tone = Kit.define, Kit.yes, Kit.newFrame, Kit.newText, Kit.newIcon,
    Kit.styleText, Kit.tone
local SIZES, JUSTIFY, LEVEL_MARK = Kit.SIZES, Kit.JUSTIFY, Kit.LEVEL_MARK

-- The widget kinds of status and information: the guild of a player, the quest objective of a unit, the combat and PvP flags and
-- the role in the own group. They are registered through the same helper as Widgets/Combat.lua (lazy element, placed at its rect,
-- Bind / Unbind / Update inside the guard of the kind). No logic depends on the game language: ids, enums and plain flags only,
-- a text of the client is never read in Lua, it goes straight into a font string. A value from the client is only used in Lua
-- when C.secret says it is plain; a secret flag goes to SetAlphaFromBoolean, a secret text to SetText / SetFormattedText.

local QUEST_KEY = "zui_plates_status_quest"

-- Guild name ---------------------------------------------------------------------------------------------------------------------

-- Players only. "<Guild>" (or the plain name), in the muted colour; no guild, no player or no answer: empty.
define("guildName", {
    title = L("Gildenname", "Guild name"),
    defaults = { width = 100, height = 12, placement = { mode = "fixed" }, bounds = {} },
    schema = {
        fontSize = SIZES,
        justify = JUSTIFY,
        brackets = { type = "boolean", default = true },
    },
    events = { "UNIT_NAME_UPDATE" },
    make = function(P)
        local el = newFrame(P, LEVEL_MARK)
        el.text = newText(el, "CENTER")
        return el
    end,
    style = function(P, el, inst)
        styleText(el, inst.options)
        el.zBrackets = inst.options.brackets
        el.text:SetText("")
        tone(el, "muted")
    end,
    update = function(P, el)
        local text, unit = el.text, P.unit
        -- (P.isPlayer: set once at Bind from a plain answer of UnitIsPlayer, false for a secret one)
        local info = GetGuildInfo
        if type(info) ~= "function" or not P.isPlayer then
            text:SetText("")
            return
        end
        local guild = info(unit)
        -- (type() and an equality test of a plain value only: a secret name is never looked at)
        if type(guild) ~= "string" or (not secret(guild) and guild == "") then
            text:SetText("")
        elseif el.zBrackets then
            text:SetFormattedText("<%s>", guild)
        else
            text:SetText(guild)
        end
    end,
    clear = function(el)
        el.text:SetText("")
    end,
    preview = function(P, el, inst, sample)
        local guild = sample and sample.guild
        if type(guild) ~= "string" or guild == "" then
            el.text:SetText("")
        elseif inst.options.brackets then
            el.text:SetFormattedText("<%s>", guild)
        else
            el.text:SetText(guild)
        end
    end,
})

-- Quest progress -----------------------------------------------------------------------------------------------------------------

-- Elements that follow the quest log: element -> plate, set by the full update, dropped by clear.
local questBound = {}

-- The first unfinished quest objective line of the unit's tooltip. Which line it is is told by the line TYPE the client gives
-- (Enum.TooltipDataLineType.QuestObjective) and by a plain "completed" flag of the line, never by its text. The text goes straight
-- into the font string. Without the enum, the tooltip data, the quest relation or a plain line nothing is shown.
local function readQuest(P, el)
    local text = el.text
    local relation = C_QuestLog and C_QuestLog.UnitIsRelatedToActiveQuest
    if type(relation) ~= "function" or not yes(relation(P.unit)) then
        text:SetText("")
        return
    end
    local lineTypes = Enum and Enum.TooltipDataLineType
    local objective = lineTypes and lineTypes.QuestObjective
    local info = C_TooltipInfo
    if objective == nil or type(info) ~= "table" or type(info.GetUnit) ~= "function" then
        text:SetText("")
        return
    end
    local data = info.GetUnit(P.unit)
    if secret(data) or type(data) ~= "table" then
        text:SetText("")
        return
    end
    local lines = data.lines
    if secret(lines) or type(lines) ~= "table" then
        text:SetText("")
        return
    end
    for i = 1, #lines do
        local line = lines[i]
        if not secret(line) and type(line) == "table" then
            local kind, done = line.type, line.completed
            -- only a PLAINLY false flag counts as unfinished: nil, secret or anything else is not shown
            if not secret(kind) and kind == objective and not secret(done) and done == false and type(line.leftText) == "string" then
                text:SetText(line.leftText)
                return
            end
        end
    end
    text:SetText("")
end

-- One pass over the bound elements for any number of QUEST_LOG_UPDATE of a frame. A kind that raises is switched off like anywhere else.
local function questPass()
    local key = "plates.kind.questProgress"
    for el, P in pairs(questBound) do
        if not (P.bound and P.unit) then
            questBound[el] = nil
        elseif not C.broken[key] then
            C.guard(key, readQuest, P, el)
            if C.broken[key] and NP.KindTripped then
                NP.KindTripped()
            end
        end
    end
end

define("questProgress", {
    title = L("Quest-Fortschritt", "Quest progress"),
    defaults = { width = 110, height = 12, placement = { mode = "fixed" }, bounds = {} },
    schema = {
        fontSize = SIZES,
        justify = JUSTIFY,
    },
    globalEvents = { "QUEST_LOG_UPDATE" },
    make = function(P)
        local el = newFrame(P, LEVEL_MARK)
        el.text = newText(el, "CENTER")
        return el
    end,
    style = function(P, el, inst)
        styleText(el, inst.options)
        el.text:SetText("")
        tone(el, "text")
    end,
    update = function(P, el, inst, event)
        questBound[el] = P
        if event == "QUEST_LOG_UPDATE" then
            E.NextFrame(QUEST_KEY, questPass)
        else
            readQuest(P, el)
        end
    end,
    clear = function(el)
        questBound[el] = nil
        el.text:SetText("")
    end,
    preview = function(P, el, inst, sample)
        local line = sample and sample.questProgress
        el.text:SetText(type(line) == "string" and line or "")
    end,
})

-- Status icons -------------------------------------------------------------------------------------------------------------------

local FLAGS = {
    { key = "combat", token = "danger", get = function() return UnitAffectingCombat end },
    { key = "pvp", token = "warning", get = function() return UnitIsPVP end },
}
local GAP = 2

-- The alpha of an icon follows its flag: a plain answer sets it, a secret one goes to SetAlphaFromBoolean (without that sink the
-- icon stays hidden). The alpha is never read.
local function paintFlag(tex, flag)
    if secret(flag) then
        if C.has.alphaFromBoolean then
            tex:SetAlphaFromBoolean(flag, ALPHA_ON, ALPHA_OFF)
        else
            tex:SetAlpha(ALPHA_OFF)
        end
    else
        tex:SetAlpha(flag == true and ALPHA_ON or ALPHA_OFF)
    end
end

define("statusIcons", {
    title = L("Statussymbole", "Status icons"),
    defaults = { width = 30, height = 14, placement = { mode = "fixed" }, bounds = {} },
    schema = {
        combat = { type = "boolean", default = true },
        pvp = { type = "boolean", default = true },
        iconSize = { type = "number", default = 12, min = 6, max = 32 },
    },
    events = { "UNIT_FLAGS", "UNIT_FACTION" },
    make = function(P)
        local el = newFrame(P, LEVEL_MARK)
        for _, flag in ipairs(FLAGS) do
            el[flag.key] = newIcon(el, flag.key, flag.token)
        end
        return el
    end,
    -- the slots follow the options, not the flags: a secret flag cannot close a gap
    style = function(P, el, inst)
        local o = inst.options
        local size, slot = o.iconSize, 0
        for _, flag in ipairs(FLAGS) do
            local tex = el[flag.key]
            if o[flag.key] then
                tex:ClearAllPoints()
                tex:SetSize(size, size)
                tex:SetPoint("LEFT", el, "LEFT", slot * (size + GAP), 0)
                tex:SetVertexColor(D.color(flag.token))
                tex:SetAlpha(ALPHA_OFF)
                tex:Show()
                slot = slot + 1
            else
                tex:Hide()
            end
        end
    end,
    update = function(P, el, inst)
        local o = inst.options
        for _, flag in ipairs(FLAGS) do
            if o[flag.key] then
                local fn, value = flag.get(), false
                if type(fn) == "function" then
                    value = fn(P.unit)
                end
                paintFlag(el[flag.key], value)
            end
        end
    end,
    clear = function(el)
        for _, flag in ipairs(FLAGS) do
            el[flag.key]:SetAlpha(ALPHA_OFF)
        end
    end,
    preview = function(P, el, inst, sample)
        for _, flag in ipairs(FLAGS) do
            el[flag.key]:SetAlpha((sample and sample[flag.key] == true) and ALPHA_ON or ALPHA_OFF)
        end
    end,
})

-- Role icon ----------------------------------------------------------------------------------------------------------------------

local ROLE_ICON = { TANK = "tank", HEALER = "healer", DAMAGER = "damage" }

local function drawRole(el, role)
    if role == el.zRole then
        return
    end
    el.zRole = role
    local icon = el.icon
    if role then
        D.setIcon(icon, ROLE_ICON[role])
        icon:SetVertexColor(D.color(role))
        icon:Show()
    else
        icon:Hide()
    end
end

-- A player of the own group with an assigned role. The role is secret for anybody else: then (and for NONE) nothing is shown.
define("roleIcon", {
    title = L("Rollensymbol", "Role icon"),
    defaults = { width = 14, height = 14, placement = { mode = "fixed" }, bounds = {} },
    schema = {},
    globalEvents = { "PLAYER_ROLES_ASSIGNED", "GROUP_ROSTER_UPDATE" },
    make = function(P)
        local el = newFrame(P, LEVEL_MARK)
        el.icon = newIcon(el, "damage")
        return el
    end,
    style = function(P, el)
        -- hidden directly: drawRole would return early for a cached nil while the icon of a former role is still shown
        el.zRole = nil
        el.icon:Hide()
    end,
    update = function(P, el)
        local unit = P.unit
        local roles = UnitGroupRolesAssigned
        if type(roles) ~= "function" or not P.isPlayer then
            drawRole(el, nil)
            return
        end
        local role = roles(unit)
        if secret(role) or ROLE_ICON[role] == nil then
            drawRole(el, nil)
        else
            drawRole(el, role)
        end
    end,
    clear = function(el)
        drawRole(el, nil)
    end,
    preview = function(P, el, inst, sample)
        local role = sample and sample.role
        drawRole(el, ROLE_ICON[role] and role or nil)
    end,
})
