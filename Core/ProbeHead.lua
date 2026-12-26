local ADDON, ns = ...

-- /zui charhead: a small probe window to compare the two heads of the character window (issue #77) in the game: "Head A" is the
-- compact head as it was, "Head B" the Signature head (Modules/Skins/CharacterHead.lua). The choice takes effect at once and stays over
-- /reload (ZenialUIDB.probe.charHead; default B). Dev tool, no setting; the command only opens the window, the buttons do the rest.

local L = ns.L

local Head = {}
ns.ProbeHead = Head

local window

local function store(create)
    local db = _G.ZenialUIDB
    if type(db) ~= "table" then
        return nil
    end
    if type(db.probe) ~= "table" then
        if not create then
            return nil
        end
        db.probe = {}
    end
    return db.probe
end

function Head.Variant()
    local probe = store(false)
    return probe and probe.charHead == "A" and "A" or "B"
end

local function refresh()
    if not window then
        return
    end
    local view = ns.Kit and ns.Kit.FamilyView and ns.Kit.FamilyView()
    local note = ""
    if Head.Variant() == "B" and not (view and view.family == "signature") then
        note = L("Kopf B gilt nur im Design ZENIAL Signature.", "Head B only applies in the ZENIAL Signature design.")
    end
    window.state:SetText(L("Aktiv: Kopf ", "Active: head ") .. Head.Variant())
    window.note:SetText(note)
end

function Head.Set(variant)
    local probe = store(true)
    if not probe or (variant ~= "A" and variant ~= "B") then
        return false
    end
    probe.charHead = variant
    local skins = ns.Skins
    if skins and type(skins.CharacterHeadChanged) == "function" then
        ns.C.guard("probe.charhead", skins.CharacterHeadChanged)
    end
    refresh()
    return true
end

local function build()
    local f = CreateFrame("Frame", "ZenialUIProbeHead", UIParent)
    f:SetSize(230, 104)
    f:SetPoint("CENTER", UIParent, "CENTER", 0, 160)
    f:SetFrameStrata("DIALOG")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    local bg = f:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints(f)
    bg:SetColorTexture(0.06, 0.07, 0.09, 0.94)
    local title = f:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    title:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -9)
    title:SetText(L("Charakterfenster: Kopf", "Character window: head"))
    local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", f, "TOPRIGHT", 2, 2)
    f.buttons = {}
    for i, variant in ipairs({ "A", "B" }) do
        local button = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        button:SetSize(100, 24)
        button:SetPoint("TOPLEFT", f, "TOPLEFT", 10 + (i - 1) * 110, -32)
        button:SetText(L("Kopf ", "Head ") .. variant)
        button:SetScript("OnClick", function()
            Head.Set(variant)
        end)
        f.buttons[variant] = button
    end
    f.state = f:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    f.state:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -64)
    f.note = f:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
    f.note:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -80)
    f.note:SetWidth(210)
    f.note:SetJustifyH("LEFT")
    f:SetScript("OnShow", refresh)
    return f
end

function Head.Open()
    if not window then
        window = build()
    end
    window:Show()
    refresh()
end

ns.Slash.Register("charhead", Head.Open, "Fenster zum Vergleich der Kopfvarianten des Charakterfensters",
    "Window to compare the head variants of the character window")
