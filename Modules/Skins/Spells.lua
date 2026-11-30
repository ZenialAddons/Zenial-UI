local ADDON, ns = ...

local C, E = ns.C, ns.E
local D, Kit, SK = ns.D, ns.Kit, ns.Skins

local type, pairs, ipairs = type, pairs, ipairs

-- Area "spells": the spellbook and the talents (PlayerSpellsFrame in the load-on-demand Blizzard_PlayerSpells; WoW Forever
-- keeps the spellbook, the talents with their two spec tabs and the specialisation page in this one window): a ZenialUI panel
-- behind the window instead of Blizzard's frame art, the three tab rows as flat fields with the accent edge on the shown one,
-- the spell symbols of the book as cropped squares with a plain edge, design fonts on the title, the tabs and the spell
-- texts. The pages themselves (the book's parchment, the talent tree, the specialisation tiles) and every colour of a text stay
-- Blizzard's, and so do the spells, ranks and talents. The client's frames are never moved, resized, re-parented, shown or
-- hidden, no script is set; own frames are children of the frame they decorate and are made out of combat (a spell button is a
-- protected frame); in combat only alpha, texture and font calls happen. The window is styled when the client has loaded
-- its addon. Everything the area changed is taken back when it is switched off.
local AREA = "spells"

local FRAME_ART = { "NineSlice", "Bg" }                        -- PortraitFrameTemplate
local PORTRAIT = "PortraitContainer"
local TAB_ART = { "Left", "Middle", "Right", "LeftActive", "MiddleActive", "RightActive", "LeftHighlight",
    "MiddleHighlight", "RightHighlight" }                      -- TabSystemButtonArtTemplate
local ITEM_ART = { "Border", "BorderSheen" }                   -- of the button of a spell book item
local CROP = { 0.08, 0.92, 0.08, 0.92 }                        -- the crop of ZenialUI's action buttons

local state = {
    items = setmetatable({}, { __mode = "k" }),     -- spell book item -> { host, panel, cropped, mask }
    tabs = setmetatable({}, { __mode = "k" }),      -- tab -> { host, panel }
    hooked = setmetatable({}, { __mode = "k" }),    -- tab / tab system / frame -> true (hooks are set once)
}

local function spellsFrame()
    local frame = _G.PlayerSpellsFrame
    return type(frame) == "table" and type(frame.SetAlpha) == "function" and frame or nil
end

local function isFrame(object)
    return type(object) == "table" and type(object.SetAlpha) == "function"
end

local function defer()
    E.AfterCombat("zui_skins_spells", function()
        if SK.Switch(AREA) then -- the area may have been switched off while the window waited
            SK.Run(AREA, SK.SpellsApply)
        end
    end)
end

-- Tabs ------------------------------------------------------------------------------------------------------------------

local function tabButtons(system)
    local list = {}
    if type(system) ~= "table" or type(system.GetChildren) ~= "function" then
        return list
    end
    for _, child in ipairs({ system:GetChildren() }) do
        if type(child) == "table" and type(child.GetObjectType) == "function" and child:GetObjectType() == "Button" then
            list[#list + 1] = child
        end
    end
    return list
end

-- The client marks the shown tab (TabSystemButtonArtMixin:SetTabSelected sets isSelected): that tab gets the accent edge.
local function paintTab(tab, rec)
    local text = tab.Text
    if type(text) == "table" then
        Kit.SetFont(text, "strong")             -- the client sets the font object again with every change of the selection
    end
    if tab.isSelected == true then
        local r, g, b = D.color("accent")
        rec.panel:SetBorderColor(r, g, b, 1)
    else
        rec.panel:SetBorderColor(nil)
    end
end

local function onTab(tab)
    local rec = state.tabs[tab]
    if rec then
        paintTab(tab, rec)
    end
end

local function styleTab(tab)
    local rec = state.tabs[tab]
    if not rec then
        if C.inCombat() then
            return defer()
        end
        rec = {}
        rec.host, rec.panel = Kit.Host(tab, { surface = "bg" })
        state.tabs[tab] = rec
    end
    rec.host:Show()
    for _, key in ipairs(TAB_ART) do
        if tab[key] ~= nil then
            Kit.HideArt(tab[key])
        end
    end
    if type(tab.SetTabSelected) == "function" and not state.hooked[tab] then
        state.hooked[tab] = true
        SK.Hook(AREA, tab, "SetTabSelected", onTab)
    end
    paintTab(tab, rec)
end

local function restoreTab(tab, rec)
    rec.host:Hide()
    rec.panel:SetBorderColor(nil)
    for _, key in ipairs(TAB_ART) do
        Kit.RestoreArt(tab[key])
    end
    Kit.RestoreFont(tab.Text)
end

local function styleSystem(system)
    if type(system) ~= "table" then
        return
    end
    for _, tab in ipairs(tabButtons(system)) do
        styleTab(tab)
    end
    if not state.hooked[system] then
        state.hooked[system] = true
        for _, name in ipairs({ "SetTab", "AddTab" }) do
            if type(system[name]) == "function" then
                SK.Hook(AREA, system, name, styleSystem)
            end
        end
    end
end

-- Spell symbols ---------------------------------------------------------------------------------------------------------

local function itemIcon(item)
    local button = item.Button
    return type(button) == "table" and type(button.Icon) == "table" and button.Icon or nil
end

local function styleItem(item)
    if type(item) ~= "table" or not isFrame(item.Button) or not isFrame(item.Backplate) then
        return                                  -- a header or a spacer of the list
    end
    local rec = state.items[item]
    if not rec then
        if C.inCombat() then
            return defer()
        end
        rec = {}
        rec.host, rec.panel = Kit.Host(item.Button, { surface = "bg", pad = Kit.Px(item.Button, 1) })
        state.items[item] = rec
    end
    rec.host:Show()
    Kit.HideArt(item.Backplate)
    for _, key in ipairs(ITEM_ART) do
        Kit.HideArt(item.Button[key])
    end
    local icon = itemIcon(item)
    if icon and type(icon.SetTexCoord) == "function" then
        icon:SetTexCoord(CROP[1], CROP[2], CROP[3], CROP[4])
        rec.cropped = true
        local mask = item.Button.IconMask
        if not rec.mask and type(mask) == "table" and type(icon.RemoveMaskTexture) == "function" then
            icon:RemoveMaskTexture(mask)        -- the round mask would cut the square edge
            rec.mask = mask
        end
    end
    for key, role in pairs({ Name = "strong", SubName = "body", RequiredLevel = "body" }) do
        if type(item[key]) == "table" then
            Kit.SetFont(item[key], role)
        end
    end
end

local function restoreItem(item, rec)
    rec.host:Hide()
    Kit.RestoreArt(item.Backplate)
    local button = item.Button
    if type(button) == "table" then
        for _, key in ipairs(ITEM_ART) do
            Kit.RestoreArt(button[key])
        end
    end
    local icon = itemIcon(item)
    if icon then
        if rec.cropped then
            icon:SetTexCoord(0, 1, 0, 1)
            rec.cropped = nil
        end
        if rec.mask and type(icon.AddMaskTexture) == "function" then
            icon:AddMaskTexture(rec.mask)
            rec.mask = nil
        end
    end
    for _, key in ipairs({ "Name", "SubName", "RequiredLevel" }) do
        Kit.RestoreFont(item[key])
    end
end

local function sweepItems()
    local frame = spellsFrame()
    local book = frame and frame.SpellBookFrame
    local paged = type(book) == "table" and book.PagedSpellsFrame
    if type(paged) ~= "table" or type(paged.EnumerateFrames) ~= "function" then
        return
    end
    for _, element in paged:EnumerateFrames() do
        styleItem(element)
    end
end

-- Pages are turned and tabs are changed after the items were made: one sweep of the next frame for all of it.
local function sweepLater()
    if SK.Active(AREA) then
        E.NextFrame("zui_skins_spells_items", function()
            if SK.Active(AREA) then
                SK.Run(AREA, sweepItems)
            end
        end)
    end
end

-- The window ------------------------------------------------------------------------------------------------------------

local function stylePanel(frame)
    if not state.host then
        if C.inCombat() then
            return defer()
        end
        state.host = Kit.Host(frame, { surface = "panel" })
    end
    state.host:Show()
    for _, key in ipairs(FRAME_ART) do
        Kit.HideArt(frame[key])
    end
    Kit.HideArt(frame[PORTRAIT])
    local title = frame.TitleContainer
    if type(title) == "table" and type(title.TitleText) == "table" then
        Kit.SetFont(title.TitleText, "strong")
    end
end

local function restorePanel(frame)
    if state.host then
        state.host:Hide()
    end
    if not frame then
        return
    end
    for _, key in ipairs(FRAME_ART) do
        Kit.RestoreArt(frame[key])
    end
    Kit.RestoreArt(frame[PORTRAIT])
    if type(frame.TitleContainer) == "table" then
        Kit.RestoreFont(frame.TitleContainer.TitleText)
    end
end

local function systemsOf(frame)
    local list = { frame.TabSystem }
    if type(frame.SpellBookFrame) == "table" then
        list[#list + 1] = frame.SpellBookFrame.CategoryTabSystem
    end
    if type(frame.TalentsFrame) == "table" then
        list[#list + 1] = frame.TalentsFrame.TabSystem
    end
    return list
end

-- Area ------------------------------------------------------------------------------------------------------------------

function SK.SpellsApply()
    local frame = spellsFrame()
    if not frame then
        return
    end
    stylePanel(frame)
    for _, system in ipairs(systemsOf(frame)) do
        styleSystem(system)
    end
    sweepItems()
end

local function onShow()
    if SK.Active(AREA) then
        defer()
    end
end

local function hookScript(object, key, fn)
    if type(object) == "table" and type(object.HookScript) == "function" and not state.hooked[object] then
        state.hooked[object] = true
        C.guard(SK.Key(AREA) .. ".hook." .. key, function()
            object:HookScript("OnShow", fn)
            return true
        end)
    end
end

local function hookOnce(frame)
    if state.installed then
        return
    end
    state.installed = true
    hookScript(frame, "OnShow", onShow)
    local book = frame.SpellBookFrame
    if type(book) == "table" then
        hookScript(book, "BookOnShow", sweepLater)
        if type(book.SetTab) == "function" then
            SK.Hook(AREA, book, "SetTab", sweepLater)
        end
        local paged = book.PagedSpellsFrame
        if type(paged) == "table" then
            local controls = paged.PagingControls
            for _, key in ipairs({ "PrevPageButton", "NextPageButton" }) do
                local button = type(controls) == "table" and controls[key]
                if type(button) == "table" and type(button.HookScript) == "function" then
                    C.guard(SK.Key(AREA) .. ".hook." .. key, function()
                        button:HookScript("OnClick", sweepLater)
                        return true
                    end)
                end
            end
            if type(paged.HookScript) == "function" then
                C.guard(SK.Key(AREA) .. ".hook.wheel", function()
                    paged:HookScript("OnMouseWheel", sweepLater)
                    return true
                end)
            end
        end
    end
    -- the items the client makes after this point are styled when it sets them up and when the pointer passes
    local mixin = _G.SpellBookItemMixin
    if type(mixin) == "table" then
        for _, name in ipairs({ "UpdateVisuals", "OnIconEnter", "OnIconLeave" }) do
            if type(mixin[name]) == "function" then
                SK.Hook(AREA, mixin, name, styleItem)
            end
        end
    end
end

local function onAddonLoaded()
    if not state.installed and spellsFrame() and SK.Active(AREA) then
        SK.Refresh(AREA)
    end
end

local function install()
    local frame = spellsFrame()
    if not frame then
        -- the window is not made yet: start when the client has loaded its addon
        E.On("ADDON_LOADED", onAddonLoaded, "skins")
        return
    end
    hookOnce(frame)
end

local function restore()
    restorePanel(spellsFrame())
    for tab, rec in pairs(state.tabs) do
        restoreTab(tab, rec)
    end
    for item, rec in pairs(state.items) do
        restoreItem(item, rec)
    end
end

SK.Register(AREA, { Install = install, Apply = defer, Restore = restore })
