local ADDON, ns = ...

local L, Schema, UF = ns.L, ns.Schema, ns.UF
local M = ns.UnitFrames

-- The preview strip of the unit frame pages: a second, plain (not secure) frame made by UF.Adopt, fed with the fake unit
-- of ns.Preview and the settings of the unit. It reads no game data and creates nothing protected.

local ROOT = "modules.unitframes."
-- the elements of the real frames (Module.lua)
local ELEMENTS = { "health", "power", "classification", "name", "status", "portrait", "threat", "threattext", "raidtarget", "role", "healprediction",
    "dotforecast", "lowhealth", "highlight", "combo" }
local PREVIEW_KEY = { player = "player", target = "target", targettarget = "targettarget", focus = "focus",
    focustarget = "focustarget", pet = "pet", boss = "boss1" }
-- the units that can be a member of the group in the preview data (a friendly unit)
local GROUP = { player = true, targettarget = true, focustarget = true }
local MARGIN_X, MARGIN_TOP, MARGIN_BOTTOM = 12, 14, 8

local function copy(source)
    local out = {}
    for k, v in pairs(source) do
        out[k] = v
    end
    return out
end

-- The own name and class (never secret), else the example.
local function ownIdentity(fake)
    local name = UnitName and UnitName("player")
    local class = UnitClass and select(2, UnitClass("player"))
    if type(name) == "string" and name ~= "" then
        fake.name = name
    end
    if type(class) == "string" and class ~= "" then
        fake.class = class
    end
end

-- The fake unit of one state, built once per state.
local function variant(stage, unit, state)
    local key = state or "-"
    local fake = stage.fakes[key]
    if not fake then
        local base = ns.Preview.Unit(PREVIEW_KEY[unit])
        fake = copy(base)
        fake.threat = state == "combat" and 3 or 0
        -- the sample of the combat symbol (own frame only) and of the group leader symbol (not for pet and bosses); the
        -- status element shows them only while the settings are on
        fake.combat = unit == "player"
        fake.leader = unit ~= "pet" and unit ~= "boss"
        if state == "low" then
            fake.health = 0.18
        end
        if GROUP[unit] then
            fake.role = (state == "group") and (base.role ~= "NONE" and base.role or "DAMAGER") or "NONE"
        end
        stage.fakes[key] = fake
    end
    if unit == "player" then
        ownIdentity(fake)
    end
    return fake
end

local function states(unit)
    local list = {
        { "combat", L("Im Kampf", "In combat") },
        { "low", L("Wenig Leben", "Low health") },
    }
    if GROUP[unit] then
        list[#list + 1] = { "group", L("In Gruppe", "In a group") }
    end
    return list
end

local function spec(unit)
    local function cfgOf()
        return M.db and M.db[unit]
    end
    return {
        height = 96,
        states = states(unit),
        build = function(stage)
            local cfg = cfgOf()
            assert(cfg, "unit frame settings are not loaded")
            local frame = CreateFrame("Button", nil, stage.canvas)
            frame:Hide()
            UF.Adopt(frame, PREVIEW_KEY[unit], nil, cfg, ELEMENTS, "unitframes.preview")
            stage.unitFrame, stage.fakes = frame, {}
        end,
        update = function(stage, state)
            local cfg = cfgOf()
            local frame = stage.unitFrame
            if not cfg then
                frame:Hide()
                return
            end
            local w, h = cfg.width, cfg.height
            local canvas = stage:Fit(w + 2 * MARGIN_X, h + MARGIN_TOP + MARGIN_BOTTOM)
            frame.zuiW, frame.zuiH = w, h
            frame:SetSize(w, h)
            frame:ClearAllPoints()
            frame:SetPoint("CENTER", canvas, "CENTER", 0, (MARGIN_BOTTOM - MARGIN_TOP) / 2)
            local fake = variant(stage, unit, state)
            UF.SetPreview(frame, fake)
            UF.Restyle(frame, cfg)
        end,
        parts = function(stage)
            local frame = stage.unitFrame
            return {
                { frame = frame.zuiHealth, path = ROOT .. unit .. ".health.color" },
                { frame = frame.zuiName, path = ROOT .. unit .. ".name.enabled" },
                { frame = frame.zuiPower, path = ROOT .. unit .. ".power.enabled" },
                { frame = frame.zuiPortrait, path = ROOT .. unit .. ".portrait" },
            }
        end,
    }
end

for unit in pairs(PREVIEW_KEY) do
    if Schema.GetPage("unitframes." .. unit) then
        Schema.Preview("unitframes." .. unit, spec(unit))
    end
end
