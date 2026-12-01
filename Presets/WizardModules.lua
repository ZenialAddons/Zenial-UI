local ADDON, ns = ...

local L, Setup = ns.L, ns.Setup
local Kit, Cards = ns.Config.Kit, ns.SetupCards

-- Step "Module" of the setup wizard: one card per registered module with a switch, grouped into "Combat" (modules of
-- the group "combat") and "Interface" (every other group). The cards come from Modules.List(), so a module added
-- later appears on its own. The cards sit in a scroll area (the existing one of the settings window), so the window keeps
-- its size however many modules there are. A click on a card or its switch changes only Setup.choice.modules, never
-- the database.

local COLUMNS, CARD_W, CARD_H, GAP_X, GAP_Y = 3, 256, 76, 12, 10
local HEADING_H = 26
local TOP = 58 -- below the heading of the step

local function choice()
    return Setup.choice
end

-- The switch of a module in the pending choice; a module the choice does not name yet shows its default.
local function isOn(m)
    local c = choice()
    local value = c and c.modules and c.modules[m.id]
    if value == nil then
        return m.default == true
    end
    return value == true
end

-- The pending choice with one entry changed; the old table stays as it was (Setup.base compares against it).
local function toggle(m)
    local c = choice()
    local copy = {}
    for id, value in pairs(c.modules or {}) do
        copy[id] = value
    end
    copy[m.id] = not isOn(m)
    Setup.Choose("modules", copy)
end

local function groupOf(m)
    return m.group == "combat" and "combat" or "interface"
end

local function modulesStep(parent)
    Cards.Heading(parent, L("Module", "Modules"),
        L("Ausgeschaltete Module lassen die Blizzard-Oberfläche an ihrer Stelle unverändert.",
            "Modules that are off leave the Blizzard interface as it is."))
    local step = { frame = parent, cards = {}, switches = {}, headings = {}, extra = 0, layout = {} }
    local scroll = ns.Config.NewScroll(parent)
    scroll.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -TOP)
    scroll.frame:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 0)
    step.scroll = scroll
    local child = scroll.child
    step.headings.combat = Cards.Line(child, 0, 0, 400, "strong", "label", "text")
    step.headings.combat:SetText(L("Kampf", "Combat"))
    step.headings.interface = Cards.Line(child, 0, 0, 400, "strong", "label", "text")
    step.headings.interface:SetText(L("Oberfläche", "Interface"))

    local function addCard(m)
        local card = Cards.New(child, { id = m.id, w = CARD_W, h = CARD_H, onClick = function()
            toggle(m)
        end })
        local switch = Kit.Switch(card.frame)
        switch.frame:SetPoint("TOPRIGHT", card.frame, "TOPRIGHT", -10, -10)
        card.title:ClearAllPoints()
        card.title:SetPoint("TOPLEFT", card.frame, "TOPLEFT", 12, -12)
        card.title:SetPoint("TOPRIGHT", card.frame, "TOPRIGHT", -(12 + switch.frame:GetWidth() + 8), -12)
        card.desc:ClearAllPoints()
        card.desc:SetPoint("TOPLEFT", card.frame, "TOPLEFT", 12, -34)
        card.desc:SetPoint("TOPRIGHT", card.frame, "TOPRIGHT", -12, -34)
        step.cards[m.id], step.switches[m.id] = card, switch
        return card
    end

    -- places headings and cards from Modules.List(); runs again when modules were registered since
    local function arrange()
        local groups = { combat = {}, interface = {} }
        for _, m in ipairs(ns.Modules.List()) do
            if not step.cards[m.id] then
                addCard(m)
            end
            local g = groups[groupOf(m)]
            g[#g + 1] = m
        end
        local y = 0
        step.layout = {}
        for _, key in ipairs({ "combat", "interface" }) do
            local list = groups[key]
            local heading = step.headings[key]
            heading:SetShown(#list > 0)
            if #list > 0 then
                heading:ClearAllPoints()
                heading:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -y)
                step.layout[key] = { x = 0, y = y, w = 400, h = HEADING_H - 8 }
                y = y + HEADING_H
                for i, m in ipairs(list) do
                    local col, row = (i - 1) % COLUMNS, math.floor((i - 1) / COLUMNS)
                    local x, cy = col * (CARD_W + GAP_X), y + row * (CARD_H + GAP_Y)
                    local card = step.cards[m.id]
                    card.frame:ClearAllPoints()
                    card.frame:SetPoint("TOPLEFT", child, "TOPLEFT", x, -cy)
                    step.layout[m.id] = { x = x, y = cy, w = CARD_W, h = CARD_H }
                end
                y = y + math.ceil(#list / COLUMNS) * (CARD_H + GAP_Y) + 6
            end
        end
        step.contentHeight = math.max(1, y - GAP_Y)
        scroll:SetContentHeight(step.contentHeight)
        step.arranged = #ns.Modules.List()
    end
    step.Arrange = arrange

    -- arriving at the step again starts at the top; a refresh after a click keeps the place
    function step:OnShow()
        scroll:SetScroll(0)
    end

    function step:Refresh()
        if step.arranged ~= #ns.Modules.List() then
            arrange()
        end
        for _, m in ipairs(ns.Modules.List()) do
            local on = isOn(m)
            local card, switch = self.cards[m.id], self.switches[m.id]
            card:SetText(m.title, m.wizard or m.desc)
            card:SetSelected(on)
            switch:Configure({ on = on, onChange = function()
                toggle(m)
            end })
        end
    end
    return step
end

Setup.RegisterStep({ id = "modules", order = 40, build = modulesStep,
    title = function() return L("Module", "Modules") end })
