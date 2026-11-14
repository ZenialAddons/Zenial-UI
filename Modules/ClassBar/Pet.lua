local ADDON, ns = ...

local C, D, CBar, L = ns.C, ns.D, ns.CBar, ns.L

local guard = C.guard

-- Hunter pet happiness: a small marker next to the pet frame. C_PetInfo.GetPetHappiness returns 1 (unhappy),
-- 2 (content) or 3 (happy) (Blizzard_FrameXML/PetHappiness.lua) and nothing for a pet that has no happiness. A secret
-- value or a tripped guard hides the marker. The marker is a plain frame: it is only ever anchored to the (protected)
-- pet frame, never the other way round, so it may move in combat.
local comp = { id = "happiness", order = 50, free = true, petEvents = { "UNIT_HAPPINESS" },
    unitEvents = { "UNIT_PET" } }
CBar.Register(comp)

local SIZE = 14
local STATE = {
    [1] = { color = "danger", name = L("Unzufrieden", "Unhappy") },
    [2] = { color = "warning", name = L("Zufrieden", "Content") },
    [3] = { color = "success", name = L("Glücklich", "Happy") },
}

local function getHappiness()
    local info = _G.C_PetInfo
    return type(info) == "table" and type(info.GetPetHappiness) == "function"
end

function comp.applies(class)
    return class == "HUNTER" and getHappiness()
end

-- Next to the pet frame when the unit frames provide one, inside the class bar otherwise.
local function petFrame()
    local UF = ns.UF
    local frame = UF and UF.Frame and UF.Frame("pet")
    if frame and not frame.zuiSuspended then
        return frame
    end
end

function comp.attach(content)
    local marker = comp.frame
    if not marker then
        return
    end
    local pet = petFrame()
    if pet then
        if comp.attachedTo ~= pet then
            marker:SetParent(ns.Root)
            marker:ClearAllPoints()
            marker:SetPoint("BOTTOMLEFT", pet, "BOTTOMRIGHT", CBar.Gap(), 0)
            comp.attachedTo = pet
            comp.inStack = false
            comp.shownNow = nil
        end
    elseif comp.attachedTo ~= false then
        marker:SetParent(content)
        marker:ClearAllPoints()
        comp.attachedTo = false
        comp.inStack = true
    end
end

function comp.wanted()
    local cfg = CBar.Cfg("happiness")
    return cfg ~= nil and cfg.enabled == true and (comp.state ~= nil or comp.previewing == true)
end

function comp.size()
    return SIZE, SIZE
end

function comp.style()
    if comp.frame then
        comp.paint()
    end
end

function comp.paint()
    local info = STATE[comp.state or 3]
    local r, g, b = D.color(info.color)
    comp.panel:SetColor(r, g, b, 1)
end

local function onEnter(self)
    local info = STATE[comp.state or 3]
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText(info.name)
    GameTooltip:Show()
end

local function onLeave()
    GameTooltip:Hide()
end

function comp.create(parent)
    local marker = CreateFrame("Frame", nil, parent)
    marker:SetSize(SIZE, SIZE)
    marker:EnableMouse(true)
    marker:SetScript("OnEnter", onEnter)
    marker:SetScript("OnLeave", onLeave)
    comp.frame = marker
    comp.panel = D.panel(marker, { surface = "panel", shadow = false })
    comp.state, comp.previewing, comp.attachedTo = nil, false, nil
    marker:Hide()
end

-- The marker is shown or hidden here, in the stack and next to the pet frame alike. The paint only runs on a change.
local function setState(state)
    local was = comp.state
    comp.state = state
    local cfg = CBar.Cfg("happiness")
    local shown = cfg.enabled == true and (state ~= nil or comp.previewing == true)
    if state ~= nil and state ~= was then
        comp.paint()
    end
    if not comp.inStack and comp.shownNow ~= shown then
        comp.shownNow = shown
        comp.frame:SetShown(shown)
    end
    if was ~= state and comp.inStack then
        CBar.Changed()
    end
end

function comp.update()
    if not comp.frame or comp.previewing then
        return
    end
    local info = _G.C_PetInfo
    local value = type(info) == "table" and guard("classbar.happiness", info.GetPetHappiness)
    if not CBar.Number(value) or not STATE[value] then
        setState(nil)
    else
        setState(value)
    end
end

function comp.idle()
    return true
end

function comp.preview(on)
    if not comp.frame then
        return
    end
    comp.previewing = on == true
    if on then
        comp.state = 3
        comp.paint()
        if not comp.inStack then
            comp.shownNow = true
            comp.frame:Show()
        else
            CBar.Changed()
        end
    else
        comp.update()
        if comp.inStack then
            CBar.Changed()
        end
    end
end
