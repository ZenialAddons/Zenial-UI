local ADDON, ns = ...

local C, D, L, Pixel = ns.C, ns.D, ns.L, ns.Pixel
local DBars = ns.DBars
local Src = DBars.Sources

local min, max, type = math.min, math.max, type
local px = Pixel.px

-- The bar frames of the data bars module: a hairline panel, a flat bar, an optional rested overlay (a texture that
-- continues the fill; no second bar, so the background of the main bar never covers it), a text and a tooltip. Bars
-- are plain frames (never protected) and sit in a layout holder of their own. Data comes from Sources.
local Bars = { list = {}, byKey = {} }
DBars.Bars = Bars

local LAYOUT_ID = { xp = "xpbar", rep = "repbar", pet = "petxpbar" }
local LAYOUT_TITLE = {
    xp = L("Erfahrungsleiste", "Experience bar"), rep = L("Rufleiste", "Reputation bar"),
    pet = L("Begleiter-Erfahrungsleiste", "Pet experience bar"),
}
-- Root units on the HUD canvas: the experience bar is the lowest element (the action bars start at 28), the
-- reputation bar sits directly above it, the pet bar above that.
local PLACE = { xp = 0, rep = 10, pet = 20 }

function Bars.LayoutId(key)
    return LAYOUT_ID[key]
end

local function lerp(a, b, t)
    return a + (b - a) * t
end

local function mixed(from, to, t)
    local r1, g1, b1 = D.color(from)
    local r2, g2, b2 = D.color(to)
    return lerp(r1, r2, t), lerp(g1, g2, t), lerp(b1, b2, t)
end

-- Standing colours (reaction 1 hated .. 8 exalted): a small palette derived from danger, warning, success and info,
-- so contrast and colour vision settings carry over.
function Bars.StandingColor(reaction)
    if reaction == nil or reaction <= 2 then
        return D.color("danger")
    elseif reaction == 3 then
        return D.color("warning")
    elseif reaction == 4 then
        return mixed("warning", "success", 0.5)
    elseif reaction == 5 then
        return D.color("success")
    elseif reaction == 6 then
        return mixed("success", "info", 0.35)
    elseif reaction == 7 then
        return mixed("success", "info", 0.7)
    end
    return D.color("info")
end

-- Colours ------------------------------------------------------------------------------------------------------------

local function fillColor(b, cfg)
    local key, d = b.key, b.data
    if key == "rep" then
        if cfg.colorByStanding == true then
            return Bars.StandingColor(d.reaction)
        end
        return D.color("accent")
    elseif key == "pet" then
        return D.color("FOCUS")
    end
    if d.rested then
        return D.color("info")
    end
    return D.color("accent")
end

-- Read-only: the fill colour of a bar { key, data } for the settings (the preview of the settings page draws with it).
Bars.FillColor = fillColor

-- Text and tooltip ------------------------------------------------------------------------------------------------------

function Bars.Text(b)
    local cfg = DBars.Cfg(b.key)
    local text = b.text
    local mode = cfg and cfg.text or "none"
    local shown = b.shown == true and mode ~= "none" and (cfg.textOnHover ~= true or b.hover == true or b.preview == true)
    if not shown then
        text:SetText("")
        text:Hide()
        return
    end
    local d = b.data
    if d.secret then
        -- a secret value only reaches the text sink; nothing can be computed from it
        if mode == "percent" then
            text:SetText("")
        else
            text:SetFormattedText("%s / %s", d.value, d.max)
        end
    else
        text:SetText(Src.Text(d, mode))
    end
    text:Show()
end

local function row(tip, label, value)
    local mr, mg, mb = D.color("muted")
    local tr, tg, tb = D.color("text")
    tip:AddDoubleLine(label, value, mr, mg, mb, tr, tg, tb)
end

function Bars.Tooltip(b)
    local tip = _G.GameTooltip
    if not tip or b.shown ~= true then
        return
    end
    local d = b.data
    tip:SetOwner(b.f, "ANCHOR_TOP")
    tip:SetText(d.name or DBars.TITLE[b.key], D.color("text"))
    if not d.secret then
        if d.reaction then
            local mr, mg, mb = Bars.StandingColor(d.reaction)
            tip:AddLine(Src.StandingLabel(d.reaction) or "", mr, mg, mb)
        end
        if not d.full then
            row(tip, L("Aktuell", "Current"), Src.Number(d.value))
            row(tip, L("Benötigt", "Needed"), Src.Number(d.max - d.value))
            row(tip, L("Fortschritt", "Progress"), string.format("%.1f%%", Src.Percent(d)))
        end
        if d.rested then
            row(tip, L("Erholt", "Rested"), string.format("%s (%.1f%%)", Src.Number(d.rested), d.rested / d.max * 100))
        end
    end
    tip:Show()
end

-- Filling ------------------------------------------------------------------------------------------------------------------

local function fill(b, cfg)
    local d = b.data
    D.setBar(b.bar, d.value, d.max)
    D.barColor(b.bar, fillColor(b, cfg))
    local rest = b.rest
    if d.rested and not d.secret and d.max > 0 and b.w > 0 then
        local frac = min(d.rested, max(d.max - d.value, 0)) / d.max
        local width = (b.w - 2 * px(1)) * frac
        if width > 0 then
            local r, g, bl = mixed("info", "white", 0.3)
            rest:SetColorTexture(r, g, bl, 0.55)
            rest:SetWidth(width)
            rest:Show()
        else
            rest:Hide()
        end
    else
        rest:Hide()
    end
end

-- Reads the source and brings the frame in line. b.works is false while the reader raises (a tripped guard): the
-- module only silences Blizzard's bars for a bar that works.
function Bars.Update(b)
    local cfg = DBars.Cfg(b.key)
    if not cfg or cfg.enabled ~= true or b.suspended then
        b.shown = false
        b.f:Hide()
        Bars.Text(b)
        return
    end
    local ok
    if b.preview then
        ok = Src.sample(b.key, b.data)
    else
        ok = C.guard("databars." .. b.key, Src[b.key], b.data, cfg)
    end
    b.works = ok ~= nil
    b.shown = ok == true
    if not b.shown then
        b.f:Hide()
        Bars.Text(b)
        return
    end
    fill(b, cfg)
    b.f:Show()
    Bars.Text(b)
end

-- The edge of the visual design family (Design/VisualDesigns.lua) round the bar: the compact border role as the material edge of
-- the bar panel, thin as the bar is; no ornament, no fill. Fill,
-- rested overlay, text and tooltip stay as they are; legacy, raid and modern draw nothing.
function Bars.Family(b)
    if ns.Kit then
        ns.Kit.Family(b.f, { compact = true, edgeOnly = true })
    end
end

function Bars.Style(b)
    D.font(b.text, "strong", "tiny", "theme")
    b.text:SetTextColor(D.color("text"))
    Bars.Family(b)
end

function Bars.SetSize(b, w, h)
    b.w, b.h = w, h
    if b.shown then
        fill(b, DBars.Cfg(b.key))
    end
end

-- Creation -------------------------------------------------------------------------------------------------------------

-- Creates the layout item and the frames of one bar (once). onSize(key, w, h) reports the size the layout settled on.
function Bars.Create(key, onSize)
    local existing = Bars.byKey[key]
    if existing then
        return existing
    end
    local cfg = DBars.Cfg(key)
    local holder = ns.Layout.Register(LAYOUT_ID[key], {
        title = LAYOUT_TITLE[key], group = "databars",
        size = { cfg.width, cfg.height },
        default = { point = "BOTTOM", anchor = "hud", x = 0, y = PLACE[key] },
        resizable = true,
        minSize = { 80, 3 }, maxSize = { 3840, 60 },
        protected = false,
        onSize = function(w, h)
            onSize(key, w, h)
        end,
    })
    local b = { key = key, qkey = "zui_databars_" .. key, holder = holder, data = {}, w = cfg.width, h = cfg.height, shown = false, works = false }
    local f = CreateFrame("Frame", nil, holder)
    f:SetAllPoints(holder)
    f:EnableMouse(true)
    f:Hide()
    D.panel(f, { surface = "bg", shadow = false })
    local bar = D.bar(f)
    local inset = px(1)
    bar:SetPoint("TOPLEFT", f, "TOPLEFT", inset, -inset)
    bar:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -inset, inset)
    local rest = bar:CreateTexture(nil, "ARTWORK", nil, -1)
    local fillTexture = bar:GetStatusBarTexture()
    if fillTexture then
        rest:SetPoint("TOPLEFT", fillTexture, "TOPRIGHT", 0, 0)
        rest:SetPoint("BOTTOMLEFT", fillTexture, "BOTTOMRIGHT", 0, 0)
    end
    rest:Hide()
    local overlay = CreateFrame("Frame", nil, f)
    overlay:SetAllPoints(f)
    overlay:SetFrameLevel(f:GetFrameLevel() + 5)
    local text = D.text(overlay, "strong", "tiny", "theme")
    text:SetPoint("CENTER", f, "CENTER", 0, 0)
    b.f, b.bar, b.rest, b.text = f, bar, rest, text
    b.run = function()
        Bars.Update(b)
        if DBars.OnBarUpdated then
            DBars.OnBarUpdated(b)
        end
    end
    local vid = "databars." .. key
    f:SetScript("OnEnter", function()
        b.hover = true
        ns.Visibility.Hover(vid, true)
        Bars.Text(b)
        Bars.Tooltip(b)
    end)
    f:SetScript("OnLeave", function()
        b.hover = false
        ns.Visibility.Hover(vid, false)
        Bars.Text(b)
        if _G.GameTooltip then
            _G.GameTooltip:Hide()
        end
    end)
    Bars.Style(b)
    Bars.byKey[key] = b
    Bars.list[#Bars.list + 1] = b
    -- the bar itself reports the mouse (enter and leave of its frame); a faded bar still takes them
    ns.Visibility.Attach(vid, {
        frame = holder, push = true, preview = function() return b.preview == true end,
        read = function()
            local own = DBars.Cfg(key)
            return own and own.visibility or "always"
        end,
    })
    return b
end
