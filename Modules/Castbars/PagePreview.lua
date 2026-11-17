local ADDON, ns = ...

local L, Schema, D, Cast, CB = ns.L, ns.Schema, ns.D, ns.Cast, ns.CB

-- The preview strip of the castbar pages: a second bar made by Cast.Create, never bound to a unit (no events), showing an
-- example spell with the settings of the bar. It reads no game data.

local ROOT = "modules.castbars."
local ICONS = "Interface\Icons\\"
local PREVIEW_KEY = { player = "player", target = "target", focus = "focus", pet = "pet", boss = "boss1" }
local BOSS_WIDTH = 200 -- the boss bar takes the width of its frame, it has no setting
local MARGIN = 8

-- name, icon, progress per kind of cast
local function spells()
    return {
        cast = { name = L("Feuerball", "Fireball"), icon = ICONS .. "Spell_Fire_FlameBolt", duration = 3, progress = 0.55,
            interruptible = true },
        channel = { name = L("Arkane Geschosse", "Arcane Missiles"), icon = ICONS .. "Spell_Nature_StarFall", duration = 5,
            progress = 0.4, interruptible = true },
        shielded = { name = L("Schattenblitz", "Shadow Bolt"), icon = ICONS .. "Spell_Shadow_ShadowBolt", duration = 3,
            progress = 0.6, interruptible = false },
    }
end

local function spec(key)
    local function cfgOf()
        local m = ns.Castbars -- the module file loads after the pages
        return m and m.db and m.db[key]
    end
    return {
        height = 90,
        states = {
            { "cast", L("Zauber", "Cast") },
            { "channel", L("Kanalisiert", "Channel") },
            { "shielded", L("Nicht unterbrechbar", "Uninterruptible") },
        },
        build = function(stage)
            local cfg = cfgOf()
            assert(cfg, "castbar settings are not loaded")
            local bar = Cast.Create(stage.canvas, cfg, { owner = "castbars.preview" })
            bar.unit = key == "player" and "player" or nil -- only the look of the player bar differs ("auto")
            stage.bar, stage.spells = bar, spells()
        end,
        update = function(stage, state)
            local cfg = cfgOf()
            local bar = stage.bar
            if not cfg then
                bar:Hide()
                return
            end
            local w, h = cfg.width or BOSS_WIDTH, cfg.height
            local canvas = stage:Fit(w + 2 * MARGIN, h + 2 * MARGIN)
            bar:ClearAllPoints()
            bar:SetPoint("CENTER", canvas, "CENTER", 0, 0)
            Cast.Style(bar, cfg)
            Cast.SetSize(bar, w, h)
            local kind = state or "cast"
            local fake = stage.spells[kind]
            Cast.SetPreview(bar, fake)
            if kind == "channel" then
                local c = bar.zuiColors and bar.zuiColors.ch
                if c then
                    D.barColor(bar.zuiBar, c[1], c[2], c[3])
                end
            end
        end,
        parts = function(stage)
            local bar = stage.bar
            local base = ROOT .. key .. "."
            return {
                { frame = bar.zuiIcon, path = base .. "icon" },
                { frame = bar.zuiName, path = base .. "showName" },
                { frame = bar.zuiTime, path = base .. "showTime" },
                { frame = bar.zuiShield, path = base .. "showShield" },
            }
        end,
    }
end

for _, key in ipairs(CB.KEYS) do
    if Schema.GetPage("castbars." .. key) then
        Schema.Preview("castbars." .. key, spec(key))
    end
end
