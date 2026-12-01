local ADDON, ns = ...

local C, D, E, L, DB = ns.C, ns.D, ns.E, ns.L, ns.DB
local MM = ns.MM

local type, pairs, ipairs, next, pcall = type, pairs, ipairs, next, pcall
local lower, find, gsub = string.lower, string.find, string.gsub

-- "Collect addon buttons": the buttons other addons hang on the minimap (the Button children the mouse-over setting reads,
-- Buttons.lua, plus the buttons of LibDBIcon) are replaced by one small button of the own in the bottom right corner of the map. It opens a list
-- with the icon and name of each button.
-- The real buttons stay where their addon put them (they keep their scripts, parents and anchors): while they are collected
-- they get alpha 0 and no mouse, and a hook puts that back when the addon shows them or sets alpha or mouse again. Nothing
-- of the other addon is replaced or written: no function, no saved variable (LibDBIcon's "hide" stays as it is).
-- Every row of the list is an own proxy: a click is passed on to the real button (Button:Click), the tooltip comes from the
-- real button's own OnEnter script, run with the real button, because that is the only frame whose fields (dataObject, icon,
-- owner) the addon's script expects; the tooltip is moved next to the list afterwards. Shift + right-click on a row leaves a
-- button at the map for good (collectKeep, by frame name) or collects it again.
-- Everything that changes a foreign button runs out of combat (E.AfterCombat); only the alpha is put back at once.
-- Nothing is touched or hooked while the setting is off or the module does not run.
local SIZE = 18          -- the collector button
local ROW_H = 22
local ROW_W = 190
local GAP = 4
local PREFIX = "LibDBIcon10_"

local active = {}                                     -- button -> { alpha, mouse } while it is collected
local hooked = setmetatable({}, { __mode = "k" })
local ui = { rows = {}, collected = {}, kept = {} }
local busy = false
local libWatched = false

local function wanted()
    local cfg = MM.Cfg()
    return MM.state.started == true and cfg ~= nil and cfg.collectButtons == true
end

function MM.IsCollected(button)
    return active[button] ~= nil
end

local function keepMap()
    local cfg = MM.Cfg()
    local keep = cfg and cfg.collectKeep
    return type(keep) == "table" and keep or {}
end

local function nameOf(button)
    local name = type(button.GetName) == "function" and C.plain(button:GetName()) or nil
    if type(name) == "string" and name ~= "" then
        return name
    end
end

-- The text of the list: the label of the data object, else the frame name without LibDBIcon's prefix.
local function titleOf(button, name)
    local data = button.dataObject
    if type(data) == "table" then
        for _, key in ipairs({ "label", "text" }) do
            local value = C.plain(data[key])
            if type(value) == "string" and value ~= "" then
                return (gsub(gsub(value, "|c%x%x%x%x%x%x%x%x", ""), "|r", ""))
            end
        end
    end
    return (gsub(name, "^" .. PREFIX, ""))
end

local function eligible(button, name, parts)
    if type(button) ~= "table" or type(button.SetAlpha) ~= "function" or type(button.EnableMouse) ~= "function"
        or button == MM.frames.collector or MM.IsBlizzardPart(button, parts) then
        return false
    end
    -- pins by name or size (the Buttons of LibDBIcon are no pins), the same rule as the mouse-over setting (Buttons.lua)
    return not MM.IsMapPin(button)
end

local function libDBIcon()
    local stub = _G.LibStub
    if type(stub) ~= "table" and type(stub) ~= "function" then
        return nil
    end
    local ok, lib = pcall(stub, "LibDBIcon-1.0", true)
    return ok and type(lib) == "table" and lib or nil
end

-- All buttons to treat: Button children of the map and LibDBIcon's buttons, once each, named and not a pin.
local function candidates()
    local found, seen = {}, {}
    local parts = MM.BlizzardParts()
    local function add(button)
        if type(button) == "table" and not seen[button] then
            local name = nameOf(button)
            if name and eligible(button, name, parts) then
                seen[button] = true
                found[#found + 1] = { button = button, name = name, title = titleOf(button, name) }
            end
        end
    end
    for _, button in ipairs(MM.ListMapButtons and MM.ListMapButtons() or {}) do
        add(button)
    end
    local lib = libDBIcon()
    if lib then
        if type(lib.objects) == "table" then
            for _, button in pairs(lib.objects) do
                add(button)
            end
        elseif type(lib.GetButtonList) == "function" and type(lib.GetMinimapButton) == "function" then
            local ok, names = pcall(lib.GetButtonList, lib)
            for _, name in ipairs(ok and type(names) == "table" and names or {}) do
                local okButton, button = pcall(lib.GetMinimapButton, lib, (gsub(name, "^" .. PREFIX, "")))
                add(okButton and button or nil)
            end
        end
    end
    table.sort(found, function(a, b)
        local x, y = lower(a.title), lower(b.title)
        if x ~= y then
            return x < y
        end
        return a.name < b.name
    end)
    return found
end

-- Hooks: the other addon shows the button, sets its alpha or gives it the mouse again -> hidden again while it is collected.
-- Alpha goes back at once (it is no restricted call); the mouse only out of combat.
local function rehide(button)
    local rec = active[button]
    if not rec or busy then
        return
    end
    busy = true
    pcall(button.SetAlpha, button, 0)
    busy = false
end

local function remouse(button)
    if active[button] == nil then
        return
    end
    if C.inCombat() then
        E.AfterCombat("zui_minimap_collect", function()
            MM.SyncCollector()
        end)
        return
    end
    pcall(button.EnableMouse, button, false)
end

local function hook(button, name)
    if hooked[button] or type(_G.hooksecurefunc) ~= "function" then
        return
    end
    hooked[button] = true
    C.guard("minimap.collector.hook." .. name, function()
        _G.hooksecurefunc(button, "SetAlpha", rehide)
        _G.hooksecurefunc(button, "Show", rehide)
        _G.hooksecurefunc(button, "EnableMouse", function(self, flag)
            if flag then
                remouse(self)
            end
        end)
        if type(button.HookScript) == "function" then
            button:HookScript("OnShow", rehide)
        end
        return true
    end)
end

local function collect(entry)
    local button = entry.button
    if active[button] then
        -- already collected: what the other addon changed meanwhile (in combat) is put back
        pcall(button.SetAlpha, button, 0)
        pcall(button.EnableMouse, button, false)
        return
    end
    local alpha = MM.TakeOverButton and MM.TakeOverButton(button)
    if type(alpha) ~= "number" then
        local ok, value = pcall(button.GetAlpha, button)
        value = ok and C.plain(value) or nil
        alpha = type(value) == "number" and value or 1
    end
    local mouse = true
    if type(button.IsMouseEnabled) == "function" then
        local ok, value = pcall(button.IsMouseEnabled, button)
        mouse = not ok or value ~= false
    end
    active[button] = { alpha = alpha, mouse = mouse }
    hook(button, entry.name)
    pcall(button.SetAlpha, button, 0)
    pcall(button.EnableMouse, button, false)
end

local function uncollect(button)
    local rec = active[button]
    if not rec then
        return
    end
    active[button] = nil -- first: the hooks are inert from here on
    pcall(button.SetAlpha, button, rec.alpha)
    pcall(button.EnableMouse, button, rec.mouse)
end

-- The list --------------------------------------------------------------------------------------------------------------

-- The tooltip a button's own OnEnter showed: GameTooltip, or the tooltip LibDBIcon keeps for its buttons.
local function tooltipOwned(button)
    for _, tip in ipairs({ _G.GameTooltip, _G.LibDBIconTooltip }) do
        if type(tip) == "table" and type(tip.GetOwner) == "function" and tip:GetOwner() == button then
            return tip
        end
    end
end

local function enterRow(row)
    local real = row.real
    local script = real and type(real.GetScript) == "function" and real:GetScript("OnEnter")
    if type(script) ~= "function" then
        return
    end
    C.guard("minimap.collector.tooltip", script, real)
    -- the tooltip belongs to the real (invisible) button at the map edge: it moves next to the list
    local tip = tooltipOwned(real)
    if tip and ui.list then
        tip:ClearAllPoints()
        tip:SetPoint("TOPRIGHT", ui.list, "TOPLEFT", -GAP, 0)
    end
end

local function leaveRow(row)
    local real = row.real
    local script = real and type(real.GetScript) == "function" and real:GetScript("OnLeave")
    if type(script) == "function" then
        C.guard("minimap.collector.tooltipleave", script, real)
    elseif type(_G.GameTooltip) == "table" and tooltipOwned(real) then
        tooltipOwned(real):Hide()
    end
end

local function toggleKeep(name)
    local keep = {}
    for key, flag in pairs(keepMap()) do
        keep[key] = flag
    end
    keep[name] = keep[name] ~= true and true or nil
    DB.Set("modules.minimap.collectKeep", keep)
end

local function clickRow(row, mouseButton)
    local real = row.real
    if not real then
        return
    end
    if mouseButton == "RightButton" and type(_G.IsShiftKeyDown) == "function" and _G.IsShiftKeyDown() then
        toggleKeep(row.name) -- the setting changes -> MM.SyncButtons -> the list is built again
        return
    end
    if ui.list then
        ui.list:Hide()
    end
    if type(real.Click) == "function" then
        C.guard("minimap.collector.click", real.Click, real, mouseButton)
    else
        local data = real.dataObject
        if type(data) == "table" and type(data.OnClick) == "function" then
            C.guard("minimap.collector.click", data.OnClick, real, mouseButton)
        end
    end
end

-- The picture of the real button: its icon texture (LibDBIcon: button.icon), else the first texture of its normal texture,
-- else the icon of the data object.
local function copyIcon(tex, real)
    tex:SetTexCoord(0, 1, 0, 1)
    local source = real.icon or real.Icon
    if type(source) ~= "table" and type(real.GetNormalTexture) == "function" then
        local ok, normal = pcall(real.GetNormalTexture, real)
        source = ok and normal or nil
    end
    if type(source) == "table" then
        local atlas = type(source.GetAtlas) == "function" and C.plain(source:GetAtlas()) or nil
        if type(atlas) == "string" and atlas ~= "" then
            tex:SetAtlas(atlas)
            return
        end
        local file = type(source.GetTexture) == "function" and C.plain(source:GetTexture()) or nil
        if file ~= nil and file ~= "" then
            tex:SetTexture(file)
            if type(source.GetTexCoord) == "function" then
                local ok, a, b, c, d, e, f, g, h = pcall(source.GetTexCoord, source)
                if ok and type(h) == "number" then
                    tex:SetTexCoord(a, b, c, d, e, f, g, h)
                end
            end
            return
        end
    end
    local data = real.dataObject
    local icon = type(data) == "table" and C.plain(data.icon) or nil
    if icon ~= nil and icon ~= "" then
        tex:SetTexture(icon)
        return
    end
    D.setIcon(tex, "zenial")
end

local function makeRow(parent)
    local row = CreateFrame("Button", nil, parent)
    row:SetSize(ROW_W - 2 * GAP, ROW_H)
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row.hl = row:CreateTexture(nil, "HIGHLIGHT")
    row.hl:SetAllPoints(row)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(16, 16)
    row.icon:SetPoint("LEFT", row, "LEFT", 2, 0)
    row.text = D.text(row, "body", "small", "theme")
    row.text:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
    row.text:SetPoint("RIGHT", row, "RIGHT", -2, 0)
    row.text:SetJustifyH("LEFT")
    row.text:SetWordWrap(false)
    row:SetScript("OnClick", clickRow)
    row:SetScript("OnEnter", enterRow)
    row:SetScript("OnLeave", leaveRow)
    return row
end

local function style(row, entry, kept)
    row.real, row.name = entry.button, entry.name
    row.text:SetText(entry.title)
    local r, g, b = D.color("accent")
    row.hl:SetColorTexture(r, g, b, 0.18)
    if kept then
        row.text:SetTextColor(D.color("muted"))
    else
        row.text:SetTextColor(D.color("text"))
    end
    copyIcon(row.icon, entry.button)
    row.icon:SetAlpha(kept and 0.6 or 1)
end

local function shownEntries(list)
    local out = {}
    for _, entry in ipairs(list) do
        local ok, shown = pcall(entry.button.IsShown, entry.button)
        if ok and shown ~= false then
            out[#out + 1] = entry
        end
    end
    return out
end

-- The list is built again from what the last sync found.
local function layout()
    local list = ui.list
    if not list then
        return
    end
    local collected, kept = shownEntries(ui.collected), shownEntries(ui.kept)
    local used = 0
    local y = -GAP
    local function place(object, height)
        object:ClearAllPoints()
        object:SetPoint("TOPLEFT", list, "TOPLEFT", GAP, y)
        object:SetPoint("TOPRIGHT", list, "TOPRIGHT", -GAP, y)
        y = y - height
    end
    place(ui.title, 16)
    local function rows(entries, isKept)
        for _, entry in ipairs(entries) do
            used = used + 1
            local row = ui.rows[used]
            if not row then
                row = makeRow(list)
                ui.rows[used] = row
            end
            style(row, entry, isKept)
            place(row, ROW_H)
            row:Show()
        end
    end
    rows(collected, false)
    if #collected == 0 and #kept == 0 then
        ui.empty:SetText(L("Keine Addon-Knöpfe gefunden.", "No addon buttons found."))
        place(ui.empty, 18)
        ui.empty:Show()
    else
        ui.empty:Hide()
    end
    if #kept > 0 then
        ui.keptTitle:SetText(L("An der Karte", "At the map"))
        place(ui.keptTitle, 18)
        ui.keptTitle:Show()
        rows(kept, true)
    else
        ui.keptTitle:Hide()
    end
    for i = used + 1, #ui.rows do
        ui.rows[i]:Hide()
        ui.rows[i].real = nil
    end
    place(ui.hint, 28)
    list:SetSize(ROW_W, -y + GAP)
end

local function build()
    if ui.knob then
        return true
    end
    local map = _G.Minimap
    if type(map) ~= "table" then
        return false
    end
    local knob = CreateFrame("Button", "ZenialUIMinimapCollector", map)
    knob:SetSize(SIZE, SIZE)
    knob:SetFrameStrata("MEDIUM")
    knob:SetFrameLevel(map:GetFrameLevel() + 8)
    knob:RegisterForClicks("LeftButtonUp")
    D.panel(knob, { surface = "raised", edge = "LEFT" })
    knob.icon = knob:CreateTexture(nil, "ARTWORK")
    knob.icon:SetSize(12, 12)
    knob.icon:SetPoint("CENTER", knob, "CENTER", 0, 0)
    D.setIcon(knob.icon, "grid")
    knob.hl = knob:CreateTexture(nil, "HIGHLIGHT")
    knob.hl:SetAllPoints(knob)
    knob.hl:SetColorTexture(1, 1, 1, 0.12)

    local list = CreateFrame("Frame", "ZenialUIMinimapCollectorList", knob)
    list:SetPoint("BOTTOMRIGHT", knob, "BOTTOMLEFT", -GAP, 0)
    list:SetClampedToScreen(true)
    list:SetFrameStrata("DIALOG")
    list:EnableMouse(true)
    D.panel(list, { surface = "panel", edge = "TOP" })
    ui.title = D.text(list, "strong", "small", "theme")
    ui.title:SetJustifyH("LEFT")
    ui.title:SetText(L("Addon-Knöpfe", "Addon buttons"))
    ui.empty = D.text(list, "body", "small", "theme")
    ui.empty:SetJustifyH("LEFT")
    ui.empty:SetTextColor(D.color("muted"))
    ui.keptTitle = D.text(list, "strong", "small", "theme")
    ui.keptTitle:SetJustifyH("LEFT")
    ui.keptTitle:SetTextColor(D.color("muted"))
    ui.hint = D.text(list, "body", "tiny", "theme")
    ui.hint:SetJustifyH("LEFT")
    ui.hint:SetWordWrap(true)
    ui.hint:SetTextColor(D.color("muted"))
    ui.hint:SetText(L("Umschalt + Rechtsklick: an der Karte lassen oder einsammeln",
        "Shift + right-click: leave at the map or collect"))
    list:Hide()
    if type(_G.UISpecialFrames) == "table" then
        _G.UISpecialFrames[#_G.UISpecialFrames + 1] = "ZenialUIMinimapCollectorList"
    end
    knob:SetScript("OnClick", function()
        if list:IsShown() then
            list:Hide()
        else
            MM.SyncCollector()
            layout()
            list:Show()
        end
    end)
    knob:SetScript("OnEnter", function(self)
        local tip = _G.GameTooltip
        if type(tip) == "table" and type(tip.SetOwner) == "function" then
            tip:SetOwner(self, "ANCHOR_LEFT")
            tip:SetText(L("Addon-Knöpfe", "Addon buttons"))
            tip:Show()
        end
    end)
    knob:SetScript("OnLeave", function()
        if type(_G.GameTooltip) == "table" then
            _G.GameTooltip:Hide()
        end
    end)
    ui.knob, ui.list = knob, list
    MM.frames.collector = knob
    MM.Rescale()
    return true
end

-- The button always sits inside the bottom right corner of the map; a round map moves it inwards like the corner icons.
-- The offset is in the button's own scale. The addon compartment moves left of it while it shows (MM.CollectorKnob).
function MM.CollectorKnob()
    local knob = ui.knob
    if knob and type(knob.IsShown) == "function" and knob:IsShown() then
        return knob, GAP
    end
end

local function placeKnob()
    local knob, map = ui.knob, _G.Minimap
    if not knob or type(map) ~= "table" then
        return
    end
    local scale = knob:GetScale()
    if type(scale) ~= "number" or scale <= 0 then
        scale = 1
    end
    local inset = MM.CornerInset(map) / scale
    knob:ClearAllPoints()
    knob:SetPoint("BOTTOMRIGHT", map, "BOTTOMRIGHT", -inset, inset)
end

function MM.RescaleCollector(scale)
    if ui.knob then
        ui.knob:SetScale(scale)
        placeKnob()
        if MM.SyncIndicators then
            MM.SyncIndicators()
        end
    end
end

-- A button that LibDBIcon creates later is taken at the next frame (it is not complete inside the callback).
local function watchLib()
    if libWatched then
        return
    end
    local lib = libDBIcon()
    if not lib or type(lib.RegisterCallback) ~= "function" then
        return
    end
    libWatched = true
    C.guard("minimap.collector.lib", function()
        lib.RegisterCallback(ui, "LibDBIcon_IconCreated", function()
            if wanted() then
                E.NextFrame("zui_minimap_collect_late", MM.SyncCollector)
            end
        end)
        return true
    end)
end

local function release()
    for button in pairs(active) do
        uncollect(button)
    end
    if ui.list then
        ui.list:Hide()
    end
    if ui.knob then
        ui.knob:Hide()
    end
    if MM.SyncIndicators then
        MM.SyncIndicators()
    end
end

local function run()
    if not wanted() then
        if next(active) ~= nil or (ui.knob and ui.knob:IsShown()) then
            release()
        end
        return
    end
    if not build() then
        return
    end
    local keep = keepMap()
    local seen = {}
    ui.collected, ui.kept = {}, {}
    for _, entry in ipairs(candidates()) do
        seen[entry.button] = true
        if keep[entry.name] == true then
            uncollect(entry.button)
            ui.kept[#ui.kept + 1] = entry
        else
            collect(entry)
            ui.collected[#ui.collected + 1] = entry
        end
    end
    for button in pairs(active) do
        if not seen[button] then
            uncollect(button)
        end
    end
    placeKnob()
    ui.knob:Show()
    if MM.SyncIndicators then
        MM.SyncIndicators()
    end
    watchLib()
    if ui.list:IsShown() then
        layout()
    end
end

-- Brings the collector in line with the setting and with the buttons that exist (called from MM.SyncButtons: the setting,
-- MM.Apply, the mouse entering or leaving the map). Out of combat; a change in combat waits for its end.
function MM.SyncCollector()
    if not wanted() and next(active) == nil and not ui.knob then
        return
    end
    E.AfterCombat("zui_minimap_collect", function()
        C.guard("minimap.collector", run)
    end)
end

-- Buttons that come late (addons that create theirs after the login) are seen by one more look a little later.
function MM.WatchLateButtons()
    if wanted() and type(_G.C_Timer) == "table" and type(_G.C_Timer.After) == "function" then
        _G.C_Timer.After(3, MM.SyncCollector)
    end
end
