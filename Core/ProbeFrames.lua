local ADDON, ns = ...

-- /zui probe frames: reads the structure of the Blizzard windows that are shown right now (names, parentKey paths, types, sizes,
-- first anchor, strata, textures with atlas / colour / texcoords, font strings) into ZenialUIDB.probe.frames, so the window skins
-- (Modules/Skins) can be built on this client's real frames. Read only: no attribute is written, nothing is shown, hidden or
-- moved; every node is read in a pcall. Out of combat only. /zui probe frames clear removes the dump. Dev tool, no settings.
-- /zui probe frames <label> keeps one dump per label; /zui probe frames window opens a small window with one button per page of
-- the character window.

local C, L, Print = ns.C, ns.L, ns.Print

local ProbeFrames = {}
ns.ProbeFrames = ProbeFrames

local MAX_NODES, MAX_DEPTH, MIN_SIZE, MAX_TEXT = 1500, 6, 200, 40
local MAX_LABEL, MAX_LABELS = 24, 12
local type, pairs, ipairs, pcall, tostring, select = type, pairs, ipairs, pcall, tostring, select
local floor, sort, format, sub = math.floor, table.sort, string.format, string.sub

-- Candidate windows (their global names also match as prefix).
local ROOTS = { "CharacterFrame", "PaperDollFrame", "CharacterFrameInsetRight", "SpellBookFrame", "PlayerSpellsFrame",
    "ProfessionsFrame", "TradeSkillFrame", "ClassTrainerFrame", "MerchantFrame", "MailFrame", "TradeFrame", "FriendsFrame",
    "QuestFrame", "GossipFrame", "WorldMapFrame", "InspectFrame", "AuctionHouseFrame", "AuctionFrame", "GameMenuFrame" }

-- What the skin files (Modules/Skins/Character, Spells, Professions, Trade, Social, Misc) look up. A plain name is a global;
-- "A.B.C" is the global A and then the keys B, C.
local EXPECTED = {
    "CharacterFrame", "PaperDollFrame", "CharacterFrameInsetRight", "CharacterFrameTab1", "CharacterStatsPaneScrollBox",
    "CharacterStatsPanePetScrollBox", "CharacterHeadSlot", "CharacterNeckSlot", "CharacterShoulderSlot", "CharacterBackSlot",
    "CharacterChestSlot", "CharacterShirtSlot", "CharacterTabardSlot", "CharacterWristSlot", "CharacterHandsSlot",
    "CharacterWaistSlot", "CharacterLegsSlot", "CharacterFeetSlot", "CharacterFinger0Slot", "CharacterFinger1Slot",
    "CharacterTrinket0Slot", "CharacterTrinket1Slot", "CharacterMainHandSlot", "CharacterSecondaryHandSlot",
    "CharacterRangedSlot", "CharacterAmmoSlot", "CharacterLevelText", "PetCharacterLevelText",
    "PaperDollItemSlotButton_Update",
    "CharacterFrame.NineSlice", "CharacterFrame.Bg", "CharacterFrame.Inset", "CharacterFrame.Inset.NineSlice",
    "CharacterFrame.Inset.Bg", "CharacterFrame.RightPaneHost", "CharacterFrame.RightPaneHost.StoneBg",
    "CharacterFrame.TitleContainer", "CharacterFrame.TitleContainer.TitleText", "CharacterStatsPaneScrollBox.ScrollBox",
    "CharacterHeadSlot.BorderFrame", "CharacterHeadSlot.IconBorder", "CharacterHeadSlot.icon", "CharacterHeadSlot.Icon",
    "CharacterHeadSlot.NormalTexture",
    "PlayerSpellsFrame", "PlayerSpellsFrame.TitleContainer", "PlayerSpellsFrame.TitleContainer.TitleText",
    "PlayerSpellsFrame.TabSystem", "PlayerSpellsFrame.SpellBookFrame", "PlayerSpellsFrame.SpellBookFrame.CategoryTabSystem",
    "PlayerSpellsFrame.TalentsFrame", "PlayerSpellsFrame.TalentsFrame.TabSystem", "SpellBookFrame", "SpellBookItemMixin",
    "ProfessionsBookFrame", "ProfessionsBookFrame_Update",
    "ProfessionsFrame", "ProfessionsFrame.PortraitContainer", "ProfessionsFrame.TitleContainer",
    "ProfessionsFrame.TitleContainer.TitleText", "ProfessionsFrame.TabSystem", "ProfessionsFrame.CraftingPage",
    "ProfessionsFrame.CraftingPage.RecipeList", "ProfessionsFrame.CraftingPage.RecipeList.ScrollBox",
    "ClassTrainerFrame", "ClassTrainerFrame.Inset", "ClassTrainerFrame.bottomInset", "ClassTrainerFrame.skillStepButton",
    "ClassTrainerFrame.ScrollBox",
    "MerchantFrame", "MerchantFrameBg", "MerchantNameText", "MerchantMoneyInset", "MerchantExtraCurrencyInset",
    "MerchantMoneyBg", "MerchantExtraCurrencyBg", "MerchantItem1", "MerchantBuyBackItem", "MerchantFrameTab1",
    "MerchantFrameTab2",
    "MailFrame", "MailFrameBg", "InboxFrameBg", "MailFrameTitleText", "MailItem1", "SendMailAttachment1", "SendMailMoneyBg",
    "SendMailMoneyInset", "SendMailCancelButton", "SendMailMailButton", "OpenAllMail", "InboxFrame", "MailFrameTab1",
    "MailFrameTab2", "OpenMailFrame", "OpenMailFrameBg", "OpenMailFrameTitleText", "OpenMailAttachmentButton1",
    "OpenMailReplyButton", "OpenMailDeleteButton", "OpenMailCancelButton", "OpenMailReportSpamButton",
    "OpenMailLetterButton",
    "TradeFrame", "TradeFrameBg", "TradeFrameInset", "TradeRecipientBG", "TradeRecipientLeftBorder",
    "TradeRecipientBotLeftCorner", "TradeRecipientItemsInset", "TradeRecipientEnchantInset", "TradePlayerItemsInset",
    "TradePlayerEnchantInset", "TradePlayerInputMoneyInset", "TradeRecipientMoneyInset", "TradeRecipientMoneyBg",
    "TradePlayerItem1", "TradeRecipientItem1", "TradeFrameTradeButton", "TradeFrameCancelButton", "TradeFramePlayerNameText",
    "TradeFrameRecipientNameText", "TradeFrame.RecipientOverlay",
    "FriendsFrame", "FriendsFrameBg", "FriendsFrameIcon", "FriendsFrameTitleText", "FriendsFrameTab1",
    "FriendsFrameAddFriendButton", "FriendsFrameSendMessageButton", "FriendsListFrame", "FriendsListFrame.ScrollBox",
    "FriendsFrame.FriendsTabHeader", "FriendsFrame.FriendsTabHeader.TabSystem", "FriendsFrame.IgnoreListWindow",
    "FriendsFrame.IgnoreListWindow.ScrollBox",
    "GossipFrame", "GossipFrameBg", "GossipFrameInset", "GossipFrameTitleText", "GossipFrame.GreetingPanel",
    "GossipFrame.GreetingPanel.GoodbyeButton",
    "QuestFrame", "QuestFrameBg", "QuestFrameTitleText", "QuestFrameAcceptButton", "QuestFrameDeclineButton",
    "QuestFrameCompleteButton", "QuestFrameCompleteQuestButton", "QuestFrameCancelButton", "QuestFrameGoodbyeButton",
    "QuestFrameGreetingGoodbyeButton", "QuestFrameNpcNameText",
    "InspectFrame", "InspectFrameBg", "InspectFrameInset", "InspectFrameTitleText", "InspectFrameTab1", "InspectTabardSlot",
    "WorldMapFrame", "WorldMapFramePortrait", "WorldMapFrame.BorderFrame", "AuctionHouseFrame", "AuctionHouseFrameBg",
    "GameMenuFrame", "GameMenuFrame.Header", "GameMenuFrame.Header.Text", "GameMenuFrame.Border",
}

local function secret(v)
    return C and C.secret and C.secret(v) or false
end

-- A plain number or nil (never a secret).
local function num(v)
    if type(v) == "number" and not secret(v) then
        return v
    end
    return nil
end

local function round(v)
    v = num(v)
    if not v then
        return nil
    end
    return floor(v + 0.5)
end

local function round2(v)
    v = num(v)
    if not v then
        return nil
    end
    return floor(v * 100 + 0.5) / 100
end

local function call(obj, method, ...)
    local fn = type(obj) == "table" and obj[method]
    if type(fn) ~= "function" then
        return nil
    end
    local ok, a, b, c, d, e, f, g, h = pcall(fn, obj, ...)
    if not ok then
        return nil
    end
    return a, b, c, d, e, f, g, h
end

local function plainString(v, limit)
    if type(v) == "string" and not secret(v) then
        return limit and sub(v, 1, limit) or v
    end
    return nil
end

-- parentKey of a child: the key under which the parent table holds it.
local function keyMap(parent)
    local map = {}
    local ok = pcall(function()
        for k, v in pairs(parent) do
            if type(k) == "string" and type(v) == "table" and map[v] == nil then
                map[v] = k
            end
        end
    end)
    return ok and map or {}
end

local function globalName(obj)
    return plainString(call(obj, "GetName"), 120)
end

local function list(obj, method)
    local out = {}
    local packed = { pcall(function() return { obj[method](obj) } end) }
    if packed[1] and type(packed[2]) == "table" then
        return packed[2]
    end
    return out
end

local function colorOf(r, g, b, a)
    r, g, b, a = round2(r), round2(g), round2(b), round2(a)
    if r == nil or (r == 1 and g == 1 and b == 1 and (a == nil or a == 1)) then
        return nil
    end
    return format("%s,%s,%s,%s", tostring(r), tostring(g), tostring(b), tostring(a or 1))
end

local function texCoordOf(obj)
    local ok, a, b, c, d, e, f, g, h = pcall(obj.GetTexCoord, obj)
    if not ok then
        return nil
    end
    local v = { a, b, c, d, e, f, g, h }
    for i = 1, 8 do
        v[i] = round2(v[i])
        if v[i] == nil then
            return nil
        end
    end
    if v[1] == 0 and v[2] == 0 and v[3] == 0 and v[4] == 1 and v[5] == 1 and v[6] == 0 and v[7] == 1 and v[8] == 1 then
        return nil
    end
    return format("%s,%s,%s,%s,%s,%s,%s,%s", v[1], v[2], v[3], v[4], v[5], v[6], v[7], v[8])
end

-- One node (frame or region). rels collects the anchor targets, resolved to paths after the walk.
local function describe(obj, path, kind, rels, parentPath)
    local node = { p = path, t = kind }
    -- a named object keeps its global name as path, so the parent chain would be lost without this
    if parentPath and path ~= parentPath and not path:find(parentPath .. ".", 1, true) then
        node.par = parentPath
    end
    node.s = call(obj, "IsShown") and true or false
    node.w, node.h = round(call(obj, "GetWidth")), round(call(obj, "GetHeight"))
    local point, rel, relPoint, x, y = call(obj, "GetPoint", 1)
    if point ~= nil then
        node.pt = plainString(point, 20)
        node.rp = plainString(relPoint, 20)
        node.x, node.y = round(x), round(y)
        if type(rel) == "table" then
            rels[node] = rel
        end
    end
    if kind == "Texture" or kind == "MaskTexture" then
        local tex = call(obj, "GetTexture")
        node.tex = (type(tex) == "number" and num(tex)) or plainString(tex, 200)
        node.atlas = plainString(call(obj, "GetAtlas"), 120)
        local layer, level = call(obj, "GetDrawLayer")
        node.layer = plainString(layer, 20)
        if node.layer and num(level) then
            node.layer = node.layer .. "/" .. level
        end
        node.col = colorOf(call(obj, "GetVertexColor"))
        node.tc = texCoordOf(obj)
    elseif kind == "FontString" then
        node.text = plainString(call(obj, "GetText"), MAX_TEXT)
        local _, size = call(obj, "GetFont")
        node.size = round(size)
        local layer = call(obj, "GetDrawLayer")
        node.layer = plainString(layer, 20)
    else
        node.strata = plainString(call(obj, "GetFrameStrata"), 20)
        node.level = round(call(obj, "GetFrameLevel"))
    end
    return node
end

-- Walks one window; state = { nodes, count, seen, paths, rels }.
local function walk(obj, path, kind, depth, state, parentPath)
    if state.count >= MAX_NODES or state.seen[obj] then
        return
    end
    state.seen[obj] = true
    state.count = state.count + 1
    local ok, node = pcall(describe, obj, path, kind, state.rels, parentPath)
    if not ok or type(node) ~= "table" then
        node = { p = path, t = kind, err = true }
    end
    state.nodes[#state.nodes + 1] = node
    state.paths[obj] = path
    if kind == "Texture" or kind == "MaskTexture" or kind == "FontString" or kind == "Line" then
        return
    end
    local keys = keyMap(obj)
    local regions = list(obj, "GetRegions")
    for i = 1, #regions do
        local region = regions[i]
        if type(region) == "table" and not state.seen[region] then
            local rkind = plainString(call(region, "GetObjectType"), 30) or "Region"
            local name = globalName(region)
            walk(region, name or (path .. "." .. (keys[region] or ("#r" .. i))), rkind, depth, state, path)
        end
    end
    if depth >= MAX_DEPTH then
        return
    end
    local children = list(obj, "GetChildren")
    for i = 1, #children do
        local child = children[i]
        if type(child) == "table" then
            local ckind = plainString(call(child, "GetObjectType"), 30) or "Frame"
            local name = globalName(child)
            walk(child, name or (path .. "." .. (keys[child] or ("#" .. i))), ckind, depth + 1, state, path)
        end
    end
end

local function startsWithRoot(name)
    for _, root in ipairs(ROOTS) do
        if sub(name, 1, #root) == root then
            return true
        end
    end
    return false
end

-- The windows to walk: candidate globals that are shown, prefix matches, and big named children of UIParent.
local function collectRoots()
    local roots, taken = {}, {}
    local function add(name, obj)
        if type(obj) == "table" and not taken[obj] and call(obj, "IsShown") and plainString(call(obj, "GetObjectType")) then
            taken[obj] = true
            roots[#roots + 1] = { name = name, obj = obj }
        end
    end
    local env = _G
    for _, name in ipairs(ROOTS) do
        add(name, env[name])
    end
    local extra = {}
    pcall(function()
        for name, value in pairs(env) do
            if type(name) == "string" and type(value) == "table" and startsWithRoot(name) and not taken[value] then
                extra[#extra + 1] = name
            end
        end
    end)
    sort(extra)
    for _, name in ipairs(extra) do
        add(name, env[name])
    end
    local parent = env.UIParent
    for _, child in ipairs(list(parent, "GetChildren")) do
        local name = globalName(child)
        local w, h = num(call(child, "GetWidth")), num(call(child, "GetHeight"))
        if name and w and h and w > MIN_SIZE and h > MIN_SIZE then
            add(name, child)
        end
    end
    return roots
end

local function resolve(path)
    local root, rest = path:match("^([^.]+)%.?(.*)$")
    local obj = _G[root]
    if rest ~= "" then
        for key in rest:gmatch("[^.]+") do
            if type(obj) ~= "table" then
                return false
            end
            local ok, nextValue = pcall(function() return obj[key] end)
            obj = ok and nextValue or nil
        end
    end
    return obj ~= nil
end

local function expected()
    local out = {}
    for _, name in ipairs(EXPECTED) do
        local ok, found = pcall(resolve, name)
        out[name] = ok and found or false
    end
    return out
end

function ProbeFrames.Collect()
    local state = { nodes = {}, count = 0, seen = {}, paths = {}, rels = {} }
    local windows = {}
    for _, root in ipairs(collectRoots()) do
        if state.count >= MAX_NODES then
            break
        end
        if not state.seen[root.obj] then
            windows[#windows + 1] = root.name
            walk(root.obj, root.name, plainString(call(root.obj, "GetObjectType"), 30) or "Frame", 0, state)
        end
    end
    for node, rel in pairs(state.rels) do
        local target = state.paths[rel] or globalName(rel)
        node.rel = target or "?"
    end
    return {
        nodes = state.nodes,
        count = state.count,
        capped = state.count >= MAX_NODES,
        windows = windows,
        expected = expected(),
    }
end

local function stamp()
    if type(GetServerTime) == "function" then
        return GetServerTime()
    end
    return GetTime and GetTime() or 0
end

local function target()
    local db = ZenialUIDB
    if type(db) ~= "table" then
        return nil
    end
    if type(db.probe) ~= "table" then
        db.probe = {}
    end
    return db.probe
end

-- Lowercase letters, digits and hyphen, at most 24 characters; anything else is dropped. nil when nothing is left.
function ProbeFrames.CleanLabel(text)
    local clean = string.lower(text or ""):gsub("[^a-z0-9%-]", "")
    clean = sub(clean, 1, MAX_LABEL)
    return clean ~= "" and clean or nil
end

-- Labelled dumps live beside the plain one in probe.frames.sets[label]; probe.frames.order lists the labels oldest first.
local function storeLabelled(store, label, dump)
    local frames = store.frames
    if type(frames) ~= "table" then
        frames = {}
        store.frames = frames
    end
    if type(frames.sets) ~= "table" then
        frames.sets = {}
    end
    local order = {}
    for _, name in ipairs(type(frames.order) == "table" and frames.order or {}) do
        if name ~= label and frames.sets[name] then
            order[#order + 1] = name
        end
    end
    order[#order + 1] = label
    while #order > MAX_LABELS do
        frames.sets[table.remove(order, 1)] = nil
    end
    frames.sets[label] = dump
    frames.order = order
end

function ProbeFrames.Run(label)
    if C.inCombat() then
        Print(L("Die Fenster-Probe läuft nur außerhalb des Kampfes. Bitte nach dem Kampf erneut /zui probe frames eingeben.",
            "The window probe runs out of combat only. Type /zui probe frames again after the fight."))
        return false
    end
    local store = target()
    if not store then
        return false
    end
    local ok, dump = pcall(ProbeFrames.Collect)
    if not ok or type(dump) ~= "table" then
        Print(L("Die Fenster-Probe ist fehlgeschlagen.", "The window probe failed."))
        return false
    end
    local version, build, date, toc = GetBuildInfo()
    dump.client = { version = version, build = build, date = date, toc = toc }
    dump.time = stamp()
    if label then
        storeLabelled(store, label, dump)
    else
        -- the plain dump replaces the previous plain one and keeps the labelled sets
        local old = type(store.frames) == "table" and store.frames or {}
        dump.sets, dump.order = old.sets, old.order
        store.frames = dump
    end
    Print(format(L("Fenster-Probe%s: %d Knoten aus %d Fenstern gelesen. Jetzt /reload eingeben, damit die Daten gespeichert werden.",
        "Window probe%s: %d nodes read from %d windows. Now /reload so the data is saved."),
        label and (" [" .. label .. "]") or "", dump.count, #dump.windows))
    return true
end

function ProbeFrames.Clear()
    local db = ZenialUIDB
    if type(db) == "table" and type(db.probe) == "table" then
        db.probe.frames = nil
    end
    Print(L("Die gespeicherte Fenster-Probe wurde gelöscht.", "The stored window probe was cleared."))
end

-- The pages of the character window, one labelled dump each.
ProbeFrames.PAGES = {
    { "char", "Charakter", "Character" }, { "ruf", "Ruf", "Reputation" }, { "skills", "Fertigkeiten", "Skills" },
    { "marken", "Abzeichen", "Currencies" }, { "stats", "Statistiken", "Statistics" }, { "zu", "Werte eingeklappt", "Stats collapsed" },
}

local window

local function refreshWindow()
    if not window then
        return
    end
    local frames = ZenialUIDB and type(ZenialUIDB.probe) == "table" and ZenialUIDB.probe.frames
    local sets = type(frames) == "table" and type(frames.sets) == "table" and frames.sets or {}
    local done = 0
    for _, page in ipairs(ProbeFrames.PAGES) do
        local has = sets[page[1]] ~= nil
        done = done + (has and 1 or 0)
        window.marks[page[1]]:SetText(has and "|cff59d98cOK|r" or "")
    end
    window.state:SetText(format(L("%d von %d gelesen", "%d of %d read"), done, #ProbeFrames.PAGES))
end

local function buildWindow()
    local pages = ProbeFrames.PAGES
    local f = CreateFrame("Frame", "ZenialUIProbeFrames", UIParent)
    f:SetSize(230, 96 + #pages * 26)
    f:SetPoint("LEFT", UIParent, "LEFT", 40, 60)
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
    title:SetText(L("Charakterfenster lesen", "Read the character window"))
    local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", f, "TOPRIGHT", 2, 2)
    f.buttons, f.marks = {}, {}
    for i, page in ipairs(pages) do
        local button = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        button:SetSize(170, 22)
        button:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -32 - (i - 1) * 26)
        button:SetText(L(page[2], page[3]))
        button:SetScript("OnClick", function()
            ProbeFrames.Run(page[1])
            refreshWindow()
        end)
        f.buttons[page[1]] = button
        local mark = f:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
        mark:SetPoint("LEFT", button, "RIGHT", 8, 0)
        f.marks[page[1]] = mark
    end
    f.state = f:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    f.state:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -36 - #pages * 26)
    f.reload = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    f.reload:SetSize(210, 22)
    f.reload:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 10, 10)
    f.reload:SetText(L("Speichern (Neu laden)", "Save (reload)"))
    f.reload:SetScript("OnClick", function()
        if not C.inCombat() and type(ReloadUI) == "function" then
            ReloadUI()
        end
    end)
    f:SetScript("OnShow", refreshWindow)
    return f
end

-- Small window: open a page of the character window, click its button, save at the end.
function ProbeFrames.Open()
    if not window then
        window = buildWindow()
    end
    window:Show()
    refreshWindow()
    return window
end

-- Called by /zui probe with the rest of the line after "frames".
function ProbeFrames.Handle(rest)
    rest = string.lower(rest or "")
    if rest == "clear" then
        ProbeFrames.Clear()
        refreshWindow()
    elseif rest == "window" or rest == "fenster" then
        ProbeFrames.Open()
    elseif rest:match("%S") then
        local label = ProbeFrames.CleanLabel(rest)
        if not label then
            Print(L("Ungültiges Label. Erlaubt: a-z, 0-9 und Bindestrich, höchstens 24 Zeichen.",
                "Invalid label. Allowed: a-z, 0-9 and hyphen, at most 24 characters."))
            return
        end
        ProbeFrames.Run(label)
    else
        ProbeFrames.Run()
    end
end
