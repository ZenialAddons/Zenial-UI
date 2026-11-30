local ADDON, ns = ...

local C, E = ns.C, ns.E
local D, Kit, SK = ns.D, ns.Kit, ns.Skins

local type, pairs, ipairs, select = type, pairs, ipairs, select

-- Area "spells": the spellbook, the talents and the specialisation page (PlayerSpellsFrame in the load-on-demand
-- Blizzard_PlayerSpells; WoW Forever keeps all of it in this one window) in the ZenialUI look, built from the shared window engine
-- (SK.Window in Defaults.lua): a surface and a slim title bar behind the window, the three tab rows flat with the accent line on the
-- shown tab, dark pages instead of the book's parchment (BookBG*, TopBar, corner flipbook gone), the ornate dividers of the page
-- replaced by one-pixel lines, light headers and page text, flat search boxes, option drop-downs and page arrows, the spell symbols
-- as cropped squares with a plain edge. The layout stays Blizzard's. The talent tree keeps its class background, dimmed; the
-- spells, ranks, talents and the tiles of the specialisation page are the client's. Items, headers and pages the client makes
-- later are styled when it sets them up (SpellBookItemMixin hooks), turns a page, changes a tab or the wheel moves the list.
-- The client's frames are never moved, resized, hidden or scripted; own frames are made out of combat (a spell button is a
-- protected frame); in combat only alpha, texture, colour and font calls happen. The window is styled when the client has
-- loaded its addon. Switching the area off gives everything back.
local AREA = "spells"
local Window = SK.Window

local ITEM_ART = { "Border", "BorderSheen" }                   -- of the button of a spell book item
local BOOK_ART = { "BookBGLeft", "BookBGRight", "BookBGHalved", "TopBar", "BookCornerFlipbook" }
local ITEM_TEXT = { Name = "strong", SubName = "body", RequiredLevel = "body" }
local CROP = { 0.08, 0.92, 0.08, 0.92 }                        -- the crop of ZenialUI's action buttons
local DIM = 0.35                                               -- the class background of the talents
local DARK = 0.4                                              -- a text whose brightest channel is below this was made for the parchment
local DIVIDER_W, DIVIDER_H = 80, 30                            -- wider and lower than this is an ornate divider

local state = {
    items = setmetatable({}, { __mode = "k" }),     -- spell book item -> { host, panel, cropped, mask }
    faces = setmetatable({}, { __mode = "k" }),     -- frame -> own surface behind it
    arrows = setmetatable({}, { __mode = "k" }),    -- page arrow -> { host, panel }
    lines = setmetatable({}, { __mode = "k" }),     -- divider region -> own line
    own = setmetatable({}, { __mode = "k" }),       -- own textures (the sweep leaves them alone)
    colors = setmetatable({}, { __mode = "k" }),    -- font string -> the colour it had
    lifted = setmetatable({}, { __mode = "k" }),    -- font string -> the design colour the area gave it
    texts = setmetatable({}, { __mode = "k" }),     -- font string -> true (the area gave it the design font)
    dimmed = setmetatable({}, { __mode = "k" }),    -- region -> the alpha it had
    hooked = setmetatable({}, { __mode = "k" }),    -- object -> { script = true } (hooks are set once)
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

local function hookScript(object, script, fn)
    if type(object) ~= "table" or type(object.HookScript) ~= "function" then
        return
    end
    local set = state.hooked[object]
    if not set then
        set = {}
        state.hooked[object] = set
    end
    if not set[script] then
        set[script] = true
        C.guard(SK.Key(AREA) .. ".hook." .. script, function()
            object:HookScript(script, fn)
            return true
        end)
    end
end

-- Text colour ---------------------------------------------------------------------------------------------------------------

-- A text the client colours for the parchment (dark) is lifted to the design text colour; gold, red and the like stay. The colour
-- it had is remembered once.
local function near(a, b)
    return type(a) == "number" and type(b) == "number" and math.abs(a - b) < 0.002
end

local function lift(text)
    if type(text) ~= "table" or type(text.GetTextColor) ~= "function" or type(text.SetTextColor) ~= "function" then
        return
    end
    local r, g, b, a = text:GetTextColor()
    r, g, b = C.plain(r), C.plain(g), C.plain(b)
    if type(r) ~= "number" or type(g) ~= "number" or type(b) ~= "number" then
        return                                  -- a secret colour: the text stays as it is
    end
    if math.max(r, g, b) < DARK then
        if not state.colors[text] then
            state.colors[text] = { r, g, b, C.plain(a) or 1 }
        end
        local tr, tg, tb = D.color("text")
        state.lifted[text] = { tr, tg, tb }
        text:SetTextColor(tr, tg, tb, 1)
    else
        local mine = state.lifted[text]
        if not (mine and near(r, mine[1]) and near(g, mine[2]) and near(b, mine[3])) then
            state.colors[text] = nil            -- the client coloured it itself since (gold, red): nothing to give back
            state.lifted[text] = nil
        end
    end
end

-- Gives a colour back only while the text still wears the design colour this area set.
local function unlift()
    for text, c in pairs(state.colors) do
        local mine = state.lifted[text]
        local r, g, b
        if mine and type(text.GetTextColor) == "function" then
            r, g, b = text:GetTextColor()
            r, g, b = C.plain(r), C.plain(g), C.plain(b)
        end
        if mine and near(r, mine[1]) and near(g, mine[2]) and near(b, mine[3]) then
            text:SetTextColor(c[1], c[2], c[3], c[4])
        end
    end
    state.colors = setmetatable({}, { __mode = "k" })
    state.lifted = setmetatable({}, { __mode = "k" })
end

-- Own surfaces and flat arrows ----------------------------------------------------------------------------------------------

-- A surface behind a frame, made once and out of combat; nil while it cannot be made.
local function face(frame, level)
    local rec = state.faces[frame]
    if not rec then
        if C.inCombat() then
            defer()
            return nil
        end
        rec = {}
        rec.host, rec.panel = Kit.Host(frame, { surface = "bg", level = level })
        state.faces[frame] = rec
    end
    rec.host:Show()
    return rec
end

local function dim(region, alpha)
    if not isFrame(region) then
        return
    end
    if state.dimmed[region] == nil and type(region.GetAlpha) == "function" then
        state.dimmed[region] = region:GetAlpha() or 1
    end
    if state.dimmed[region] ~= nil then
        region:SetAlpha(alpha)
    end
end

local function undim()
    for region, alpha in pairs(state.dimmed) do
        region:SetAlpha(alpha)
    end
    state.dimmed = setmetatable({}, { __mode = "k" })
end

-- A page arrow keeps its symbol; a flat field behind it, the edge in the accent while hovered.
local function flatArrow(button)
    if not isFrame(button) then
        return
    end
    local rec = state.arrows[button]
    if not rec then
        if C.inCombat() then
            return defer()
        end
        rec = {}
        rec.host, rec.panel = Kit.Host(button, { surface = "bg" })
        state.arrows[button] = rec
        hookScript(button, "OnEnter", function()
            if SK.Active(AREA) and not state.restored then
                rec.panel:SetBorderColor(D.color("accent"))
            end
        end)
        hookScript(button, "OnLeave", function()
            rec.panel:SetBorderColor(nil)
        end)
    end
    rec.host:Show()
end

-- Dividers and page decoration -----------------------------------------------------------------------------------------------

local function sizeOf(region)
    if type(region.GetSize) == "function" then
        local w, h = region:GetSize()
        w, h = C.plain(w), C.plain(h)
        if type(w) == "number" and type(h) == "number" then
            return w, h
        end
    end
    return 0, 0
end

-- One-pixel line in place of an ornate divider (made once per region, out of combat).
local function dividerLine(region)
    local line = state.lines[region]
    if not line then
        local parent = type(region.GetParent) == "function" and region:GetParent() or nil
        if not parent then
            return
        end
        if C.inCombat() then
            return defer()
        end
        line = Kit.Line(parent, "OVERLAY", 1, function(texture, px)
            texture:ClearAllPoints()
            texture:SetPoint("LEFT", region, "LEFT", 0, 0)
            texture:SetPoint("RIGHT", region, "RIGHT", 0, 0)
            texture:SetHeight(px)
        end)
        state.lines[region] = line
        state.own[line] = true
    end
    line:Show()
end

-- The texture regions of a page view or a header: wide and low ones are the ornate dividers, the rest is wash; the text is lifted.
local scratch = {}
local function collect(...)
    for i = #scratch, 1, -1 do
        scratch[i] = nil
    end
    local n = select("#", ...)
    for i = 1, n do
        scratch[i] = (select(i, ...))
    end
    return n
end
local function sweepDeco(host, owner)
    if type(host) ~= "table" or type(host.GetRegions) ~= "function" then
        return
    end
    local n = collect(host:GetRegions())
    local list = scratch
    for i = 1, n do
        local region = list[i]
        if type(region) == "table" and not state.own[region] and type(region.GetObjectType) == "function" then
            local kind = region:GetObjectType()
            if kind == "FontString" then
                if Kit.SetFont(region, "strong") then
                    state.texts[region] = true
                end
                lift(region)
            elseif kind == "Texture" then
                local w, h = sizeOf(region)
                Window.Fade(region, false, owner)
                if w > DIVIDER_W and h > 0 and h <= DIVIDER_H then
                    dividerLine(region)
                end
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
    for key, role in pairs(ITEM_TEXT) do
        if type(item[key]) == "table" then
            Kit.SetFont(item[key], role)
            lift(item[key])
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

local function bookOf()
    local frame = spellsFrame()
    local book = frame and frame.SpellBookFrame
    return type(book) == "table" and book or nil, frame
end

-- The list of the book: items get their symbol styling, headers and spacers lose their wash and divider, the two views of the
-- page lose their divider art.
local function sweepItems()
    local book, frame = bookOf()
    local paged = book and book.PagedSpellsFrame
    if type(paged) ~= "table" then
        return
    end
    for _, key in ipairs({ "View1", "View2" }) do
        sweepDeco(paged[key], frame)
    end
    if type(paged.EnumerateFrames) ~= "function" then
        return
    end
    for _, element in paged:EnumerateFrames() do
        if type(element) == "table" and isFrame(element.Button) and isFrame(element.Backplate) then
            styleItem(element)
        elseif isFrame(element) then
            if isFrame(element.Backplate) then
                Window.Fade(element.Backplate, false, frame)
            end
            sweepDeco(element, frame)
        end
    end
end

-- Pages are turned and tabs are changed after the items were made: one sweep of the next frame for all of it.
local function sweepLater()
    if SK.Active(AREA) then
        E.NextFrame("zui_skins_spells_items", function()
            if SK.Active(AREA) then
                SK.Run(AREA, SK.SpellsSweep)
            end
        end)
    end
end

-- The pages ---------------------------------------------------------------------------------------------------------------------

local function styleSearch(owner)
    if type(owner) ~= "table" then
        return
    end
    Window.Search(owner.SearchBox)
    for _, key in ipairs({ "SearchOptionsDropdown", "SettingsDropdown", "OptionsDropdown" }) do
        Window.Dropdown(owner[key])
    end
    local loadout = owner.LoadSystem
    if type(loadout) == "table" then
        Window.Dropdown(loadout.Dropdown)
    end
end

local function styleBook(book, frame)
    if type(book) ~= "table" then
        return
    end
    Window.Pane(book, { surface = "bg", art = BOOK_ART })
    local paged = book.PagedSpellsFrame
    if type(paged) == "table" then
        local controls = paged.PagingControls
        if type(controls) == "table" then
            Window.Fade(controls, false, frame)
            if Kit.SetFont(controls.PageText, "body") then
                state.texts[controls.PageText] = true
            end
            lift(controls.PageText)
            flatArrow(controls.PrevPageButton)
            flatArrow(controls.NextPageButton)
        end
    end
    if isFrame(book.AssistedCombatRotationSpellFrame) then
        Window.Fade(book.AssistedCombatRotationSpellFrame, false, frame)
    end
    styleSearch(book)
end

-- Talents: the page is dark, the class background stays, dimmed.
local function styleTalents(talents, frame)
    if type(talents) ~= "table" then
        return
    end
    face(talents, -1)
    if isFrame(talents.ClassBackground) then
        dim(talents.ClassBackground, DIM)
        Window.Fade(talents.Background, false, frame)  -- the backdrop of its own that Forever draws over the shell
    else
        dim(talents.Background, DIM)
    end
    styleSearch(talents)
end

local function styleSpec(spec, frame)
    if type(spec) ~= "table" then
        return
    end
    face(spec, -1)
    Window.Fade(spec.BlackBG, false, frame)
    Window.Fade(spec.Background, false, frame)
end

-- The window ------------------------------------------------------------------------------------------------------------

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

local function styleTabs(frame)
    for _, system in ipairs(systemsOf(frame)) do
        if type(system) == "table" then
            Window.Tabs(system, frame)
        end
    end
end

-- Area ------------------------------------------------------------------------------------------------------------------

-- What a change of page, tab or the list asks for: the pages, the items and the dim of the talents.
function SK.SpellsSweep()
    local frame = spellsFrame()
    if not frame then
        return
    end
    local key = SK.Key(AREA)
    C.guard(key .. ".book", styleBook, frame.SpellBookFrame, frame)
    C.guard(key .. ".talents", styleTalents, frame.TalentsFrame, frame)
    C.guard(key .. ".spec", styleSpec, frame.SpecFrame, frame)
    C.guard(key .. ".items", sweepItems)
end

function SK.SpellsApply()
    local frame = spellsFrame()
    if not frame then
        return
    end
    state.restored = nil
    -- every part under its own breaker key: an error in one part leaves the others styled
    local key = SK.Key(AREA)
    C.guard(key .. ".shell", Window.Shell, frame, {})
    C.guard(key .. ".tabs", styleTabs, frame)
    SK.SpellsSweep()
    if not state.rehooked then
        state.rehooked = true
        Window.Rehook(frame, function()
            if SK.Active(AREA) then
                SK.Run(AREA, SK.SpellsApply)
            end
        end)
    end
end

local function hookOnce(frame)
    if state.installed then
        return
    end
    state.installed = true
    local book = frame.SpellBookFrame
    if type(book) == "table" then
        hookScript(book, "OnShow", sweepLater)
        if type(book.SetTab) == "function" then
            SK.Hook(AREA, book, "SetTab", sweepLater)
        end
        local paged = book.PagedSpellsFrame
        if type(paged) == "table" then
            local controls = paged.PagingControls
            for _, key in ipairs({ "PrevPageButton", "NextPageButton" }) do
                hookScript(type(controls) == "table" and controls[key] or nil, "OnClick", sweepLater)
            end
            hookScript(paged, "OnMouseWheel", sweepLater)
        end
    end
    hookScript(frame.TalentsFrame, "OnShow", sweepLater)
    hookScript(frame.SpecFrame, "OnShow", sweepLater)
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
    state.restored = true
    state.rehooked = nil
    local frame = spellsFrame()
    if frame then
        Window.Restore(frame)
    end
    for _, rec in pairs(state.faces) do
        rec.host:Hide()
    end
    for _, rec in pairs(state.arrows) do
        rec.host:Hide()
        rec.panel:SetBorderColor(nil)
    end
    for _, line in pairs(state.lines) do
        line:Hide()
    end
    for item, rec in pairs(state.items) do
        restoreItem(item, rec)
    end
    undim()
    unlift()
    for text in pairs(state.texts) do
        Kit.RestoreFont(text)
    end
    state.texts = setmetatable({}, { __mode = "k" })
end

SK.Register(AREA, { Install = install, Apply = defer, Restore = restore })
