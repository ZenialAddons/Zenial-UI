local ADDON, ns = ...

local C, E = ns.C, ns.E
local D, Kit, SK = ns.D, ns.Kit, ns.Skins

local type, pairs, ipairs = type, pairs, ipairs

-- Area "professions": the three windows of the professions in the Camelot client. The crafting window (ProfessionsFrame in
-- Blizzard_Professions), the profession book (ProfessionsBookFrame in Blizzard_ProfessionsBook) and the trainer window
-- (ClassTrainerFrame in Blizzard_TrainerUI) get a ZenialUI panel behind the window instead of Blizzard's frame art, the tabs of
-- the crafting window as flat fields with the accent edge on the shown one, the recipe list on a flat field, the trainer's skill
-- rows as flat rows with a cropped symbol, the symbols of the profession book as cropped squares with a plain edge, and design
-- fonts on titles, tabs, rows and spell texts. Recipes, skills, ranks, prices, the book's parchment and every colour of a text stay
-- Blizzard's. The client's frames are never moved, resized, re-parented, shown or hidden, no script of a row or button is set; own
-- frames are children of the frame they decorate and are made out of combat; in combat only alpha, texture and font calls
-- happen. Each window is styled when the client has loaded its addon. Everything the area changed is taken back when it is
-- switched off.
local AREA = "professions"

local FRAME_ART = { "NineSlice", "Bg" }                        -- PortraitFrameTemplate / ButtonFrameTemplate
local INSET_ART = { "NineSlice", "Bg" }
local TAB_ART = { "Left", "Middle", "Right", "LeftActive", "MiddleActive", "RightActive", "LeftHighlight",
    "MiddleHighlight", "RightHighlight" }                      -- TabSystemButtonArtTemplate
local BOOK_BUTTONS = { "PrimaryProfession1", "PrimaryProfession2", "SecondaryProfession1", "SecondaryProfession2",
    "SecondaryProfession3" }
local CROP = { 0.08, 0.92, 0.08, 0.92 }                        -- the crop of ZenialUI's action buttons

local state = {
    tabs = setmetatable({}, { __mode = "k" }),      -- tab -> { host, panel }
    hooked = setmetatable({}, { __mode = "k" }),    -- object -> true (hooks are set once)
    frames = setmetatable({}, { __mode = "k" }),    -- window -> { host } (the panel behind it)
    boxes = setmetatable({}, { __mode = "k" }),     -- scroll box -> { host, registered }
    rows = setmetatable({}, { __mode = "k" }),      -- list row -> { kind, host }
    buttons = setmetatable({}, { __mode = "k" }),   -- profession book spell button -> { host, cropped }
    owner = {},
}

local function window(name)
    local frame = _G[name]
    return type(frame) == "table" and type(frame.SetAlpha) == "function" and frame or nil
end

local function isFrame(object)
    return type(object) == "table" and type(object.SetAlpha) == "function"
end

local function defer()
    E.AfterCombat("zui_skins_professions", function()
        if SK.Switch(AREA) then -- the area may have been switched off while the window waited
            SK.Run(AREA, SK.ProfessionsApply)
        end
    end)
end

-- Windows: a panel instead of the frame art, the title in the design font -------------------------------------------------

local function stylePanel(frame, extraArt)
    local rec = state.frames[frame]
    if not rec then
        if C.inCombat() then
            return defer()
        end
        rec = {}
        rec.host = Kit.Host(frame, { surface = "panel" })
        state.frames[frame] = rec
    end
    rec.host:Show()
    for _, key in ipairs(FRAME_ART) do
        Kit.HideArt(frame[key])
    end
    Kit.HideArt(frame.PortraitContainer)
    for _, key in ipairs(extraArt or {}) do
        Kit.HideArt(frame[key])
    end
    local title = frame.TitleContainer
    if type(title) == "table" and type(title.TitleText) == "table" then
        Kit.SetFont(title.TitleText, "strong")
    end
end

local function restorePanel(frame, rec, extraArt)
    rec.host:Hide()
    for _, key in ipairs(FRAME_ART) do
        Kit.RestoreArt(frame[key])
    end
    Kit.RestoreArt(frame.PortraitContainer)
    for _, key in ipairs(extraArt or {}) do
        Kit.RestoreArt(frame[key])
    end
    if type(frame.TitleContainer) == "table" then
        Kit.RestoreFont(frame.TitleContainer.TitleText)
    end
end

-- an inset: its art goes, the window's panel shows through
local function styleInset(inset)
    if type(inset) == "table" then
        for _, key in ipairs(INSET_ART) do
            Kit.HideArt(inset[key])
        end
    end
end

local function restoreInset(inset)
    if type(inset) == "table" then
        for _, key in ipairs(INSET_ART) do
            Kit.RestoreArt(inset[key])
        end
    end
end

-- Tabs of the crafting window --------------------------------------------------------------------------------------------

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
    if type(tab.Text) == "table" then
        Kit.SetFont(tab.Text, "strong")         -- the client sets the font object again with every change of the selection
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
        Kit.HideArt(tab[key])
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

local function styleTabs(system)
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
                SK.Hook(AREA, system, name, styleTabs)
            end
        end
    end
end

-- Lists: the rows of the recipe list and of the trainer -----------------------------------------------------------------

local function croppedIcon(icon)
    if type(icon) == "table" and type(icon.SetTexCoord) == "function" then
        icon:SetTexCoord(CROP[1], CROP[2], CROP[3], CROP[4])
        return true
    end
    return false
end

local function styleRecipeRow(row)
    if type(row) ~= "table" then
        return
    end
    state.rows[row] = state.rows[row] or { kind = "recipe" }
    Kit.SetFont(row.Label, "body")
    Kit.SetFont(row.Count, "body")
end

local function styleTrainerRow(row)
    if type(row) ~= "table" then
        return
    end
    local rec = state.rows[row]
    if not rec then
        if C.inCombat() then
            return defer()
        end
        rec = { kind = "trainer" }
        rec.host = Kit.Host(row, { surface = "bg" })
        state.rows[row] = rec
    end
    if rec.host then
        rec.host:Show()
    end
    local normal = type(row.GetNormalTexture) == "function" and row:GetNormalTexture() or nil
    Kit.HideArt(normal)
    Kit.HideArt(row.disabledBG)
    rec.cropped = croppedIcon(row.icon) or rec.cropped
    Kit.SetFont(row.name, "strong")
    Kit.SetFont(row.subText, "body")
end

local function restoreRow(row, rec)
    if rec.host then
        rec.host:Hide()
    end
    if rec.kind == "recipe" then
        Kit.RestoreFont(row.Label)
        Kit.RestoreFont(row.Count)
        return
    end
    local normal = type(row.GetNormalTexture) == "function" and row:GetNormalTexture() or nil
    Kit.RestoreArt(normal)
    Kit.RestoreArt(row.disabledBG)
    if rec.cropped and type(row.icon) == "table" then
        row.icon:SetTexCoord(0, 1, 0, 1)
        rec.cropped = nil
    end
    Kit.RestoreFont(row.name)
    Kit.RestoreFont(row.subText)
end

local function onRecipeRow(_, row)
    if SK.Active(AREA) then
        SK.Run(AREA, styleRecipeRow, row)
    end
end

local function onTrainerRow(_, row)
    if SK.Active(AREA) then
        SK.Run(AREA, styleTrainerRow, row)
    end
end

-- A list gets its rows through the ScrollBox (OnInitializedFrame): rows that exist are styled now, later and reused ones when the
-- ScrollBox initialises them.
local function styleList(list, fn, callback)
    if type(list) ~= "table" then
        return
    end
    local rec = state.boxes[list]
    if not rec then
        rec = {}
        state.boxes[list] = rec
    end
    if type(list.RegisterCallback) == "function" and not rec.registered then
        rec.registered = true
        local events = _G.ScrollBoxListMixin and _G.ScrollBoxListMixin.Event
        list:RegisterCallback(events and events.OnInitializedFrame or "OnInitializedFrame", callback, state.owner)
    end
    if type(list.ForEachFrame) == "function" then
        list:ForEachFrame(fn)
    end
end

-- The crafting window ---------------------------------------------------------------------------------------------------

local function styleCrafting(frame)
    stylePanel(frame)
    styleTabs(frame.TabSystem)
    local page = frame.CraftingPage
    local recipes = type(page) == "table" and page.RecipeList or nil
    if type(recipes) == "table" then
        local rec = state.frames[recipes]
        if not rec then
            if C.inCombat() then
                return defer()
            end
            rec = {}
            rec.host = Kit.Host(recipes, { surface = "bg" })
            state.frames[recipes] = rec
        end
        rec.host:Show()
        Kit.HideArt(recipes.Background)
        Kit.HideArt(recipes.BackgroundNineSlice)
        styleList(recipes.ScrollBox, styleRecipeRow, onRecipeRow)
    end
end

local function restoreCrafting(frame)
    local rec = state.frames[frame]
    if rec then
        restorePanel(frame, rec)
    end
    local page = frame.CraftingPage
    local recipes = type(page) == "table" and page.RecipeList or nil
    local recipeRec = recipes and state.frames[recipes]
    if recipeRec then
        recipeRec.host:Hide()
        Kit.RestoreArt(recipes.Background)
        Kit.RestoreArt(recipes.BackgroundNineSlice)
    end
end

-- The profession book ----------------------------------------------------------------------------------------------------

local function styleBookButton(button)
    if not isFrame(button) then
        return
    end
    local rec = state.buttons[button]
    if not rec then
        if C.inCombat() then
            return defer()
        end
        rec = {}
        rec.host = Kit.Host(button, { surface = "bg", pad = Kit.Px(button, 1) })
        state.buttons[button] = rec
    end
    rec.host:Show()
    Kit.HideArt(button.NameFrame or (type(button.GetName) == "function" and _G[(button:GetName() or "") .. "NameFrame"]))
    rec.cropped = croppedIcon(button.IconTexture) or rec.cropped
    Kit.SetFont(button.spellString, "strong")
    Kit.SetFont(button.subSpellString, "body")
end

local function restoreBookButton(button, rec)
    rec.host:Hide()
    local nameFrame = button.NameFrame or (type(button.GetName) == "function" and _G[(button:GetName() or "") .. "NameFrame"])
    Kit.RestoreArt(nameFrame)
    if rec.cropped and type(button.IconTexture) == "table" then
        button.IconTexture:SetTexCoord(0, 1, 0, 1)
        rec.cropped = nil
    end
    Kit.RestoreFont(button.spellString)
    Kit.RestoreFont(button.subSpellString)
end

local function styleBook(frame)
    stylePanel(frame)
    for _, name in ipairs(BOOK_BUTTONS) do
        local group = _G[name]
        if type(group) == "table" then
            styleBookButton(group.SpellButton1)
            styleBookButton(group.SpellButton2)
            Kit.SetFont(group.professionName, "strong")
            Kit.SetFont(group.rank, "body")
        end
    end
end

local function restoreBook(frame)
    local rec = state.frames[frame]
    if rec then
        restorePanel(frame, rec)
    end
    for _, name in ipairs(BOOK_BUTTONS) do
        local group = _G[name]
        if type(group) == "table" then
            Kit.RestoreFont(group.professionName)
            Kit.RestoreFont(group.rank)
        end
    end
end

-- The trainer ------------------------------------------------------------------------------------------------------------

local function styleTrainer(frame)
    stylePanel(frame, { "BG" })
    styleInset(frame.Inset)
    styleInset(frame.bottomInset)
    local step = frame.skillStepButton
    if isFrame(step) then
        styleTrainerRow(step)
    end
    styleList(frame.ScrollBox, styleTrainerRow, onTrainerRow)
end

local function restoreTrainer(frame)
    local rec = state.frames[frame]
    if rec then
        restorePanel(frame, rec, { "BG" })
    end
    restoreInset(frame.Inset)
    restoreInset(frame.bottomInset)
end

-- Area ------------------------------------------------------------------------------------------------------------------

local WINDOWS = {
    { name = "ProfessionsFrame", style = styleCrafting, restore = restoreCrafting },
    { name = "ProfessionsBookFrame", style = styleBook, restore = restoreBook },
    { name = "ClassTrainerFrame", style = styleTrainer, restore = restoreTrainer },
}

function SK.ProfessionsApply()
    for _, def in ipairs(WINDOWS) do
        local frame = window(def.name)
        if frame then
            C.guard(SK.Key(AREA) .. "." .. def.name, def.style, frame)
        end
    end
end

local function onShow()
    if SK.Active(AREA) then
        defer()
    end
end

local function hookOnce(def, frame)
    if state.hooked[frame] then
        return
    end
    state.hooked[frame] = true
    if type(frame.HookScript) == "function" then
        C.guard(SK.Key(AREA) .. ".hook.OnShow." .. def.name, function()
            frame:HookScript("OnShow", onShow)
            return true
        end)
    end
end

local function missing()
    for _, def in ipairs(WINDOWS) do
        local frame = window(def.name)
        if not frame or not state.hooked[frame] then
            return true
        end
    end
    return false
end

-- A window of a load-on-demand addon: styled when the client has loaded that addon.
local function onAddonLoaded()
    if not SK.Active(AREA) then
        return
    end
    for _, def in ipairs(WINDOWS) do
        local frame = window(def.name)
        if frame and not state.hooked[frame] then
            return SK.Refresh(AREA)
        end
    end
end

local function install()
    for _, def in ipairs(WINDOWS) do
        local frame = window(def.name)
        if frame then
            hookOnce(def, frame)
        end
    end
    if missing() then
        E.On("ADDON_LOADED", onAddonLoaded, "skins")
    end
    -- the book is filled by the client's own update of the page
    if type(_G.ProfessionsBookFrame_Update) == "function" and not state.hooked[SK] then
        state.hooked[SK] = true
        SK.Hook(AREA, nil, "ProfessionsBookFrame_Update", function()
            local frame = window("ProfessionsBookFrame")
            if frame then
                styleBook(frame)
            end
        end)
    end
end

local function restore()
    for _, def in ipairs(WINDOWS) do
        local frame = window(def.name)
        if frame then
            def.restore(frame)
        end
    end
    for tab, rec in pairs(state.tabs) do
        restoreTab(tab, rec)
    end
    for row, rec in pairs(state.rows) do
        restoreRow(row, rec)
    end
    for button, rec in pairs(state.buttons) do
        restoreBookButton(button, rec)
    end
end

SK.Register(AREA, { Install = install, Apply = defer, Restore = restore })
