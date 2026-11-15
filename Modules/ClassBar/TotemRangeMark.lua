local ADDON, ns = ...

local C, D, E, Pixel, TR = ns.C, ns.D, ns.E, ns.Pixel, ns.TotemRange

local guard = C.guard
local px = Pixel.px
local ipairs = ipairs

-- The red outline of one totem slot on one display, and the cover that hides it. The outline is four edge textures over
-- the border of the parent; the cover is the client's own aura container (CustomAuraContainerTemplate,
-- Blizzard_AuraContainer/Blizzard_CustomAuraContainer.lua) with one aura slot filtered to the learned buff ids of the
-- slot, whose button draws the same four edges in the normal border colour. The client shows that button while the
-- buff is on the player and hides it otherwise, in combat too, so addon code never reads an aura for it. The cover
-- sits in a holder whose alpha says whether the slot uses the buff method (a plain number, changed by the tracker).
-- Everything the mark changes later (alpha of textures and holder) is allowed on regions of unprotected frames in
-- combat; the container is created and re-filtered out of combat only.
local SLOT_KEY = "cover"
local EDGES = { "top", "bottom", "left", "right" }

local function placeEdges(owner, edges)
    local t = px(2)
    edges.top:ClearAllPoints()
    edges.top:SetPoint("TOPLEFT", owner, "TOPLEFT", 0, 0)
    edges.top:SetPoint("TOPRIGHT", owner, "TOPRIGHT", 0, 0)
    edges.top:SetHeight(t)
    edges.bottom:ClearAllPoints()
    edges.bottom:SetPoint("BOTTOMLEFT", owner, "BOTTOMLEFT", 0, 0)
    edges.bottom:SetPoint("BOTTOMRIGHT", owner, "BOTTOMRIGHT", 0, 0)
    edges.bottom:SetHeight(t)
    edges.left:ClearAllPoints()
    edges.left:SetPoint("TOPLEFT", owner, "TOPLEFT", 0, 0)
    edges.left:SetPoint("BOTTOMLEFT", owner, "BOTTOMLEFT", 0, 0)
    edges.left:SetWidth(t)
    edges.right:ClearAllPoints()
    edges.right:SetPoint("TOPRIGHT", owner, "TOPRIGHT", 0, 0)
    edges.right:SetPoint("BOTTOMRIGHT", owner, "BOTTOMRIGHT", 0, 0)
    edges.right:SetWidth(t)
end

local function newEdges(owner, layer)
    local edges = {}
    for _, name in ipairs(EDGES) do
        edges[name] = owner:CreateTexture(nil, layer)
    end
    placeEdges(owner, edges)
    return edges
end

local function paint(edges, key)
    local r, g, b = D.color(key)
    for _, name in ipairs(EDGES) do
        edges[name]:SetColorTexture(r, g, b, 1)
    end
end

local function restyle(mark)
    placeEdges(mark.frame, mark.edges)
    paint(mark.edges, "danger")
    -- the cover sits on a button of the client's aura container: while auras are restricted its regions refuse
    -- addon calls, so it is restyled only when they are not (pcall: a refusal must not stop the restyle of others)
    if mark.cover and not (ns.Auras and ns.Auras.Restricted and ns.Auras.Restricted()) then
        pcall(function()
            placeEdges(mark.btn, mark.cover)
            paint(mark.cover, "line")
        end)
    end
end

-- The button the client creates for the slot: it takes the whole mark and draws the cover edges.
local function buildButton(mark, btn)
    btn:ClearAllPoints()
    btn:SetAllPoints(mark.frame)
    btn:EnableMouse(false)
    mark.btn = btn
    mark.cover = newEdges(btn, "OVERLAY")
    paint(mark.cover, "line")
end

local function createCover(mark)
    local set = TR.Spells(mark.slot)
    local frame = guard("classbar.totemrange.container", CreateFrame, "AuraContainer", nil, mark.holder,
        "CustomAuraContainerTemplate")
    if type(frame) ~= "table" or type(frame.AddAuraSlot) ~= "function" or type(frame.SetUnit) ~= "function"
        or type(frame.SetEnabled) ~= "function" then
        TR.CoverFailed()
        return
    end
    local ok = guard("classbar.totemrange.setup", function()
        frame:SetAllPoints(mark.holder)
        frame:SetUnit("player")
        frame:SetEnabled(true)
        if frame.SetEditModePreviewEnabled then
            frame:SetEditModePreviewEnabled(false)
        end
        frame:AddAuraSlot(SLOT_KEY, "HELPFUL", {
            candidateFilters = { includeSpellIDs = set },
            initializeFrame = function(btn)
                guard("classbar.totemrange.button", buildButton, mark, btn)
            end,
        })
        return true
    end)
    if ok ~= true or not mark.btn then
        frame:Hide()
        TR.CoverFailed()
        return
    end
    mark.container = frame
    mark.sig = select(2, TR.Spells(mark.slot))
end

-- Out of combat only: the learned ids of the slot are the filter of the cover slot.
local function applyFilter(mark)
    local set, sig = TR.Spells(mark.slot)
    if mark.container and mark.sig ~= sig then
        guard("classbar.totemrange.filter", mark.container.SetAuraSlotCandidateFilters, mark.container, SLOT_KEY,
            { includeSpellIDs = set })
        mark.sig = sig
    end
end

function TR.NewMark(parent, slot)
    local frame = CreateFrame("Frame", nil, parent)
    frame:SetAllPoints(parent)
    frame:SetFrameLevel(parent:GetFrameLevel() + 3)
    frame:EnableMouse(false)
    local holder = CreateFrame("Frame", nil, frame)
    holder:SetAllPoints(frame)
    holder:SetFrameLevel(frame:GetFrameLevel() + 1)
    holder:EnableMouse(false)
    holder:SetAlpha(0)
    local mark = { frame = frame, holder = holder, slot = slot }
    mark.edges = newEdges(frame, "OVERLAY")
    for _, name in ipairs(EDGES) do
        mark.edges[name]:SetAlpha(0)
    end
    paint(mark.edges, "danger")
    D.register(frame, function()
        restyle(mark)
    end)
    -- The outline shows while the slot warns: far from the placement, or the buff method with its cover in place (a
    -- slot without cover would show the outline for good). The cover is built as soon as a buff is known, so it
    -- exists before a fight.
    function mark:Refresh()
        local state = TR.State(self.slot)
        local buff = state == "buff"
        local alpha = (state == "far" or (buff and self.container)) and 1 or 0
        for _, name in ipairs(EDGES) do
            self.edges[name]:SetAlpha(alpha)
        end
        self.holder:SetAlpha(buff and 1 or 0)
        local _, sig = TR.Spells(self.slot)
        if not self.container and sig ~= "" and TR.coverBroken ~= true then
            E.AfterCombat("zui_totemrange_cover_" .. tostring(self), function()
                if not self.container and TR.coverBroken ~= true then
                    createCover(self)
                    self:Refresh()
                end
            end)
        elseif self.container and self.sig ~= sig then
            E.AfterCombat("zui_totemrange_filter_" .. tostring(self), function()
                applyFilter(self)
            end)
        end
    end
    TR.Register(mark)
    mark:Refresh()
    return mark
end
