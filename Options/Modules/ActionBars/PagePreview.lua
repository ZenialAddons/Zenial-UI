local ADDON, ns = ...

local Schema, AB, Config = ns.Schema, ns.AB, ns.Config

-- The preview strip of the action bar pages: a drawn miniature, because the real buttons are protected. Squares in the number,
-- buttons per row, size and spacing of the settings (smaller when the strip is too low), with the edge of the buttons; a bar
-- that is hidden shows dimmed.

local MARGIN = 6
local DIM_HIDDEN = 0.3
local MIN_ALPHA = 0.3

local floor, ceil, max, min = math.floor, math.ceil, math.max, math.min
local E = ns.E

-- The icons and keys of the real bar (AB.Snapshot) follow the slots and the bindings while the strip shows.
local EVENTS = { "ACTIONBAR_SLOT_CHANGED", "UPDATE_BINDINGS" }

local function changed()
    Config.PreviewSoon()
end

local function listen(on)
    for _, event in ipairs(EVENTS) do
        if on then
            E.On(event, changed, "config.abpreview")
        else
            E.Off(event, changed)
        end
    end
end

-- key: a bar number or "petbar" / "stancebar"
local function spec(key)
    local count = type(key) == "string" and AB.SPECIAL[key].max or nil
    return {
        height = 96,
        build = function(stage)
            stage.boxes = Config.NewBoxes(stage.canvas)
        end,
        update = function(stage)
            local cfg = AB.Cfg(key)
            if not cfg then
                stage.canvas:Hide()
                return
            end
            stage.canvas:Show()
            listen(true)
            local shot = AB.Snapshot(key)
            local n = max(1, min(count or cfg.buttons or 12, 12))
            local size, sp = cfg.buttonSize, max(0, cfg.spacing or 0)
            local cols = max(1, min(cfg.perRow or n, n))
            local rows = ceil(n / cols)
            local w, h = cols * size + (cols - 1) * sp, rows * size + (rows - 1) * sp
            local canvas = stage:Fit(w + 2 * MARGIN, h + 2 * MARGIN)
            local boxes = stage.boxes
            boxes:Begin()
            for i = 1, n do
                local item = shot and shot[i]
                local col, row = (i - 1) % cols, floor((i - 1) / cols)
                if cfg.rowsUp then
                    row = rows - 1 - row
                end
                boxes:Box(MARGIN + col * (size + sp), MARGIN + row * (size + sp), size, size, "lineStrong", "raised",
                    cfg.showHotkeys ~= false and "muted" or nil,
                    item and { icon = item.icon, key = cfg.showHotkeys ~= false and item.key or nil } or nil)
            end
            boxes:Finish()
            local alpha = max(MIN_ALPHA, type(cfg.alpha) == "number" and cfg.alpha or 1)
            if cfg.visibility == "hidden" then
                alpha = alpha * DIM_HIDDEN
            end
            canvas:SetAlpha(alpha)
        end,
        release = function()
            listen(false)
        end,
    }
end

for n = 1, AB.NUM_BARS do
    if Schema.GetPage("actionbars.bar" .. n) then
        Schema.Preview("actionbars.bar" .. n, spec(n))
    end
end
for _, key in ipairs(AB.SPECIAL_KEYS) do
    if Schema.GetPage("actionbars." .. key) then
        Schema.Preview("actionbars." .. key, spec(key))
    end
end
