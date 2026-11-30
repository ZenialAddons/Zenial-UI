local ADDON, ns = ...

local Kit, SK = ns.Kit, ns.Skins

local type, ipairs = type, ipairs

-- Area "professions": the three windows of the professions in the Camelot client, built from the shared window engine (SK.Window in
-- Defaults.lua). The crafting window (ProfessionsFrame in Blizzard_Professions), the profession book (ProfessionsBookFrame in
-- Blizzard_ProfessionsBook) and the trainer window (ClassTrainerFrame in Blizzard_TrainerUI) get a surface and a slim title bar
-- behind the window with a flat close button instead of the frame art, the tabs of the crafting window flat with the accent line on
-- the shown one, the recipe list, the schematic and the trainer's list on dark panes with flat scroll bars, search fields,
-- filter drop-downs and buttons, the trainer's skill rows as flat rows with a cropped symbol, the symbols of the profession book as
-- cropped squares with a plain edge on a dark page (the parchment is gone, its dark text lifted to the design text colour by the
-- engine's shared lift: gold, red and the like stay) and design fonts on titles, tabs, rows and spell texts. Recipes, skills, ranks,
-- prices and every other colour of a text stay Blizzard's, and so does the hover texture of a row or button. The client's frames are
-- never moved, resized, re-parented, shown or hidden, no script of a row or button is set (alpha, colour, texture and font calls and
-- post-hooks only); own frames are made out of combat (the engine waits for its end). Each window is styled when the client has
-- loaded its addon. Everything the area changed is taken back when it is switched off.
local AREA = "professions"
local Window = SK.Window

local BOOK_BUTTONS = { "PrimaryProfession1", "PrimaryProfession2", "SecondaryProfession1", "SecondaryProfession2",
    "SecondaryProfession3" }
local BOOK_INSETS = { "Inset", "RightInset", "LeftInset" }
local PAGE_BUTTONS = { "CreateButton", "CreateAllButton", "ViewGuildCraftersButton" }
local SEARCH_KEYS = { "SearchBox", "MinimizedSearchBox" }

local S

local function isFrame(object)
    return type(object) == "table" and type(object.SetAlpha) == "function"
end

-- the scroll bars of a list or a scroll frame (the bar of the owner, the bar of its scroll box)
local function scrollOf(owner)
    if type(owner) ~= "table" then
        return
    end
    Window.Scroll(owner.ScrollBar)
    if type(owner.ScrollBox) == "table" and owner.ScrollBox.ScrollBar ~= owner.ScrollBar then
        Window.Scroll(owner.ScrollBox.ScrollBar)
    end
end

-- Lists: the rows of the recipe list and of the trainer -----------------------------------------------------------------

local function recipeRow(row)
    if type(row) ~= "table" then
        return
    end
    S.font(row.Label, "body")
    S.font(row.Count, "body")
end

-- A trainer row: a flat field behind it, its box art gone (the hover texture stays the client's), the symbol cropped.
local function trainerRow(row)
    if not isFrame(row) or not S.host(row, { surface = "bg" }) then
        return
    end
    S.hide(type(row.GetNormalTexture) == "function" and row:GetNormalTexture() or nil)
    S.hide(row.disabledBG)
    S.crop(row.icon)
    S.font(row.name, "strong")
    S.font(row.subText, "body")
end

-- The crafting window ---------------------------------------------------------------------------------------------------

local function styleSearch(owner)
    for _, key in ipairs(SEARCH_KEYS) do
        Window.Search(owner[key])
    end
    Window.Dropdown(owner.FilterDropdown)
end

local function styleCrafting(_, frame)
    Window.Shell(frame, {})
    if isFrame(frame.TabSystem) then
        Window.Tabs(frame.TabSystem, frame)
    end
    local page = frame.CraftingPage
    if type(page) ~= "table" then
        return
    end
    for _, key in ipairs(PAGE_BUTTONS) do
        Window.Button(page[key])
    end
    styleSearch(page)
    local form = page.SchematicForm
    if isFrame(form) then
        Window.Pane(form, { surface = "bg", art = { "Background", "MinimalBackground", "NineSlice" } })
        scrollOf(form)
    end
    local recipes = page.RecipeList
    if type(recipes) == "table" then
        Window.Pane(recipes, { surface = "bg", art = { "Background", "BackgroundNineSlice" } })
        styleSearch(recipes)
        scrollOf(recipes)
        S.list(recipes.ScrollBox, recipeRow)
    end
end

-- The profession book ---------------------------------------------------------------------------------------------------

local function bookButton(button)
    if not isFrame(button) or not S.host(button, { surface = "bg", pad = Kit.Px(button, 1) }) then
        return
    end
    local name = type(button.GetName) == "function" and button:GetName() or nil
    S.hide(button.NameFrame or (name and _G[name .. "NameFrame"]))
    S.crop(button.IconTexture)
    S.font(button.spellString, "strong")
    S.font(button.subSpellString, "body")
end

-- the text the client colours for the parchment is lifted: the page is dark now
local function styleBook(_, frame)
    Window.Shell(frame, { globals = { "ProfessionsBookFrameBg", "ProfessionsBookPage1", "ProfessionsBookPage2" } })
    for _, key in ipairs(BOOK_INSETS) do
        Window.Fade(frame[key], true, frame)
    end
    for _, name in ipairs(BOOK_BUTTONS) do
        local group = _G[name]
        if type(group) == "table" then
            bookButton(group.SpellButton1)
            bookButton(group.SpellButton2)
            S.font(group.professionName, "strong")
            S.font(group.rank, "body")
        end
    end
    Window.LiftIn(frame, AREA, 4)
end

local function updateBook()
    local frame = S.frame("ProfessionsBookFrame")
    if frame then
        styleBook(S, frame)
    end
end

-- The trainer ------------------------------------------------------------------------------------------------------------

local function styleTrainer(_, frame)
    Window.Shell(frame, { art = { "BG" }, globals = { "ClassTrainerFrameBg" } })
    for _, key in ipairs({ "Inset", "bottomInset", "BottomInset" }) do
        Window.Fade(frame[key], true, frame)
    end
    Window.Dropdown(frame.FilterDropdown)
    Window.Button(_G.ClassTrainerTrainButton)
    if isFrame(frame.skillStepButton) then
        trainerRow(frame.skillStepButton)
    end
    scrollOf(frame)
    S.list(frame.ScrollBox, trainerRow)
end

-- Area ------------------------------------------------------------------------------------------------------------------

local function install()
    S.hookGlobal("ProfessionsBookFrame_Update", updateBook)    -- the book is filled by the client's own update of the page
end

local function restore()
    for _, name in ipairs({ "ProfessionsFrame", "ProfessionsBookFrame", "ClassTrainerFrame" }) do
        local frame = S.frame(name)
        if frame then
            Window.Restore(frame)
        end
    end
    Window.Unlift(AREA)
end

S = SK.Windows(AREA, {
    { name = "ProfessionsFrame", style = styleCrafting },
    { name = "ProfessionsBookFrame", style = styleBook },
    { name = "ClassTrainerFrame", style = styleTrainer },
}, { install = install, restore = restore })
