local ADDON, ns = ...

local L, Schema = ns.L, ns.Schema
local Bags = ns.Bags

-- Settings page of the bags module: the module switch is the card at the top of the page (Config), then the size of both
-- windows and what the slots show. The addition "Beta" went on 2026-11-28 after the owner's game test (BAGS-DESIGN.md 10.1).
-- Every default under modules.bags (but the saved views) has exactly one control.
Schema.Page({ id = "bags", order = 350, icon = "bags", module = "bags",
    title = L("Taschen", "Bags"),
    desc = L("Alle Taschen und die Bank in je einem Fenster im gewählten Design.",
        "All bags and the bank in one window each, in the chosen design.") })

Schema.Add("bags", {
    { type = "text",
        text = function()
            return L("Die Position von Taschen und Bank stellst du im Layout-Editor von ZENIAL UI ein.",
                "Set the position of the bags and the bank in ZENIAL UI's layout editor.")
        end },
    { type = "header", label = L("Fenster", "Windows") },
    { type = "slider", path = "modules.bags.columns", min = Bags.COLUMNS.min, max = Bags.COLUMNS.max, step = 1,
        label = L("Spalten", "Columns") },
    { type = "slider", path = "modules.bags.slotSize", min = Bags.SLOT.min, max = Bags.SLOT.max, step = 1, unit = "px",
        label = L("Feldgröße", "Slot size") },
    { type = "header", label = L("Felder", "Slots") },
    { type = "toggle", path = "modules.bags.showItemLevel",
        label = L("Itemlevel anzeigen", "Show item level"),
        desc = L("Auf Waffen und Rüstung.", "On weapons and armor.") },
    { type = "toggle", path = "modules.bags.markNew",
        label = L("Neue Gegenstände markieren", "Mark new items"),
        desc = L("Mit der Maus darüber verschwindet die Markierung.", "The mark goes away when you hover the item.") },
    { type = "select", path = "modules.bags.newClear",
        label = L("Neu-Markierung entfernen", "Remove new mark"),
        values = {
            { "hover", L("Beim Überfahren", "On hover") },
            { "close", L("Beim Schließen", "On close") },
        } },
})

-- The example band over the rows: a small piece of the window (two rows of slots) with the columns, the slot size, the item
-- level number and the "new" mark of the settings. The slots are plain frames of the design system (the real ones are
-- Blizzard's protected item buttons): flat field, cropped icon, quality edge, the item level text of D.itemLevel and the
-- template's own "new" glow texture (still). Sample items by file id. Module off: dimmed.
local DB, D = ns.DB, ns.D
local Buttons, Window = Bags.Buttons, Bags.Window
local MARGIN, DIM_OFF, ROWS, MAX_SLOTS = 8, 0.35, 2, 32

-- icon file, quality (0 poor .. 4 epic), item level (nil: none, as on potions), count, new
local SAMPLES = {
    { 135274, 4, 62 },
    { 134414, 1 },
    { 132735, 2, 45, nil, true },
    { 134830, 1, nil, 5 },
    { 135349, 3, 51 },
    { 132889, 0 },
    { 134400, 1, nil, 20, true },
    { 132724, 3, 48 },
}

local function qualityColor(quality)
    local entry = _G.ITEM_QUALITY_COLORS and _G.ITEM_QUALITY_COLORS[quality]
    if type(entry) == "table" and entry.r then
        return entry.r, entry.g, entry.b
    end
    return D.color("muted")
end

local function slotFor(stage, i)
    local slot = stage.slots[i]
    if slot then
        return slot
    end
    slot = D.icon(stage.canvas, 37)
    local overlay, ilvl = D.itemLevel(slot)
    slot.ilvl = ilvl
    slot.glow = slot:CreateTexture(nil, "OVERLAY")
    slot.glow:SetBlendMode("ADD")
    slot.glow:SetPoint("TOPLEFT", slot, "TOPLEFT", -4, 4)
    slot.glow:SetPoint("BOTTOMRIGHT", slot, "BOTTOMRIGHT", 4, -4)
    stage.slots[i] = slot
    return slot
end

Schema.Preview("bags", {
    height = 120,
    build = function(stage)
        stage.slots = {}
    end,
    update = function(stage)
        local columns = Window.Columns()
        local size, gap = Buttons.Size(), Window.GAP
        local count = math.min(MAX_SLOTS, columns * ROWS)
        local step = size + gap
        local w, h = columns * step - gap, ROWS * step - gap
        local canvas = stage:Fit(w + 2 * MARGIN, h + 2 * MARGIN)
        local showLevel = DB.Get("modules.bags.showItemLevel") ~= false
        local markNew = DB.Get("modules.bags.markNew") ~= false
        for i = 1, math.max(count, #stage.slots) do
            local slot = stage.slots[i]
            if i > count then
                if slot then
                    slot:Hide()
                end
            else
                slot = slotFor(stage, i)
                slot:SetSize2(size)
                slot:ClearAllPoints()
                local col, row = (i - 1) % columns, math.floor((i - 1) / columns)
                slot:SetPoint("TOPLEFT", canvas, "TOPLEFT", MARGIN + col * step, -MARGIN - row * step)
                local sample = SAMPLES[i]
                if sample then
                    local r, g, b = qualityColor(sample[2])
                    slot.tex:SetTexture(sample[1])
                    if sample[2] >= 2 then
                        for _, line in pairs(slot.border) do
                            line:SetColorTexture(r, g, b, 1)
                        end
                    else
                        for _, line in pairs(slot.border) do
                            line:SetColorTexture(D.color("line"))
                        end
                    end
                    slot.ilvl:SetText(showLevel and sample[3] and tostring(sample[3]) or "")
                    slot.count:SetText(sample[4] and tostring(sample[4]) or "")
                    local atlases = _G.NEW_ITEM_ATLAS_BY_QUALITY
                    if sample[5] and markNew then
                        slot.glow:SetAtlas(type(atlases) == "table" and atlases[sample[2]] or "bags-glow-white")
                        slot.glow:Show()
                    else
                        slot.glow:Hide()
                    end
                else
                    slot.tex:SetColorTexture(D.color("raised"))
                    for _, line in pairs(slot.border) do
                        line:SetColorTexture(D.color("line"))
                    end
                    slot.ilvl:SetText("")
                    slot.count:SetText("")
                    slot.glow:Hide()
                end
                slot:Show()
            end
        end
        canvas:SetAlpha(DB.Get("modules.bags.enabled") == true and 1 or DIM_OFF)
    end,
})
