local ADDON, ns = ...

local D, DB, L, Schema, Controls = ns.D, ns.DB, ns.L, ns.Schema, ns.Controls
local Config = ns.Config

-- The tab row and the pill row of a main page with sub pages: under the header, above the lane strip and the preview. The tab
-- row shows the tabs of the main page (Schema.Tabs), the pill row the pages that share the chosen tab. Both are pooled and
-- built once; a click opens a page with Config.Select. Config.ApplyTabs (on every render) sets W.tabsH and W.pillsH, which
-- Config.PlaceView adds to the offsets of everything below.
-- A main page with an element tab (Schema.ElementTab: player, target ... / bar 1 ... / the cast bars) has one row instead: the
-- elements first, behind a gap the other tabs as chips ("General" last). A tab with several pages of its own (pet and stance bar)
-- shows its pages in a second row under it; the tab row is not drawn then (W.tabsH is 0, W.pillsH is the height of both rows).

local SIDE_W, HEADER_H = Config.SIDE_W, Config.HEADER_H
local TABS_H, PILLS_H = 32, 30
local TAB_PAD, TAB_MIN = 14, 40
local EDGE = 23 -- the left edge of rows and strips (the title stands at 24 from the window edge)
local CHIP_PAD, CHIP_GAP, CHIP_MIN, CHIP_SPLIT = 8, 4, 28, 14 -- CHIP_SPLIT: the extra gap before an item with gapBefore
local DIM_ALPHA = 0.5

local function window()
    return Config.W
end

-- Pill row ---------------------------------------------------------------------------------------------------------------------

-- A row of chips. row:Set({ { label, selected, dim, run }, ... }) shows them left to right (a chosen one has the accent border, a
-- dim one is pale, one with gapBefore stands apart from the one before it), row:Width() is the width they use. The caller places row.frame.
function Config.PillRow(parent)
    local row = { frame = CreateFrame("Frame", nil, parent), chips = {}, used = 0, width = 0 }
    local function chipAt(i)
        local chip = row.chips[i]
        if not chip then
            chip = Config.NewChip(row.frame, function(c)
                if c.run then
                    c.run()
                end
            end)
            chip.dim = false
            row.chips[i] = chip
        end
        return chip
    end

    function row:Set(items)
        row.items = items
        local widths, total = {}, 0
        local function gap(i)
            return i > 1 and (CHIP_GAP + (items[i].gapBefore and CHIP_SPLIT or 0)) or 0
        end
        for i = 1, #items do
            local item, chip = items[i], chipAt(i)
            chip.run = item.run
            chip.dim = item.dim == true
            chip.text:SetText(item.label or "")
            chip.frame.zuiGold = item.selected == true
            chip.frame:SetAlpha(chip.dim and DIM_ALPHA or 1)
            Config.PaintChip(chip)
            widths[i] = math.max(CHIP_MIN, (chip.text:GetStringWidth() or 0) + 2 * CHIP_PAD)
            total = total + widths[i] + gap(i)
        end
        row.natural = total -- what the chips need before they give up room
        -- more than the room: every chip gives up the same share
        local room = row.frame:GetWidth() or 0
        if room > 0 and total > room and #items > 0 then
            local cut = (total - room) / #items
            total = 0
            for i = 1, #items do
                widths[i] = math.max(CHIP_MIN, widths[i] - cut)
                total = total + widths[i] + gap(i)
            end
        end
        local x = 0
        for i = 1, #items do
            local chip = row.chips[i]
            x = x + (i > 1 and gap(i) - CHIP_GAP or 0)
            chip.frame:SetWidth(widths[i])
            chip.frame:ClearAllPoints()
            chip.frame:SetPoint("LEFT", row.frame, "LEFT", x, 0)
            chip.frame:Show()
            x = x + widths[i] + CHIP_GAP
        end
        for i = #items + 1, #row.chips do
            row.chips[i].frame:Hide()
        end
        row.used, row.width = #items, total
    end

    function row:Width()
        return row.width
    end

    -- a new width of the row changes how much room the chips have
    row.frame:SetScript("OnSizeChanged", function()
        if row.items then
            row:Set(row.items)
        end
    end)

    return row
end

-- Build ------------------------------------------------------------------------------------------------------------------------

local function paintTab(btn)
    local on = btn.selected == true
    btn.text:SetTextColor(D.color(on and "accent" or "muted"))
    btn.line:SetColorTexture(D.color("accent"))
    btn.line:SetShown(on)
end

local function newTab(T, i)
    local frame = CreateFrame("Button", nil, T.frame)
    frame:SetHeight(TABS_H)
    frame:RegisterForClicks("LeftButtonUp")
    local btn = { frame = frame, selected = false }
    btn.text = D.text(frame, "strong", "label")
    btn.text:SetPoint("CENTER", frame, "CENTER", 0, 1)
    btn.line = frame:CreateTexture(nil, "OVERLAY")
    btn.line:SetHeight(2)
    btn.line:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
    btn.line:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
    frame:SetScript("OnEnter", function()
        if not btn.selected then
            btn.text:SetTextColor(D.color("text"))
        end
    end)
    frame:SetScript("OnLeave", function()
        paintTab(btn)
    end)
    frame:SetScript("OnClick", function()
        if btn.target then
            Config.Select(btn.target, true)
        end
    end)
    D.register(frame, Controls.Deferred(frame, function()
        paintTab(btn)
    end))
    T.buttons[i] = btn
    return btn
end

function Config.BuildTabs(W, frame)
    W = W or window()
    frame = frame or W.frame
    local bar = CreateFrame("Frame", nil, frame)
    bar:SetPoint("TOPLEFT", frame, "TOPLEFT", SIDE_W + 1, -HEADER_H - 1)
    bar:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, -HEADER_H - 1)
    bar:SetHeight(TABS_H)
    bar:Hide()
    local line = D.line(bar)
    line:SetPoint("BOTTOMLEFT", bar, "BOTTOMLEFT", 0, 0)
    line:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", 0, 0)

    local function newBand(offset)
        local band = CreateFrame("Frame", nil, frame)
        band:SetPoint("TOPLEFT", frame, "TOPLEFT", SIDE_W + 1, -HEADER_H - 1 - offset)
        band:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, -HEADER_H - 1 - offset)
        band:SetHeight(PILLS_H)
        band:Hide()
        local bandLine = D.line(band)
        bandLine:SetPoint("BOTTOMLEFT", band, "BOTTOMLEFT", 0, 0)
        bandLine:SetPoint("BOTTOMRIGHT", band, "BOTTOMRIGHT", 0, 0)
        local row = Config.PillRow(band)
        row.frame:SetPoint("TOPLEFT", band, "TOPLEFT", EDGE, 0)
        row.frame:SetPoint("BOTTOMRIGHT", band, "BOTTOMRIGHT", -EDGE, 0)
        return band, row
    end
    local pillsFrame, pills = newBand(TABS_H)
    local subFrame, subPills = newBand(PILLS_H)

    local T = { frame = bar, pillsFrame = pillsFrame, pills = pills, subFrame = subFrame, subPills = subPills, buttons = {}, widths = {},
        count = 0, pillPaths = {} }
    -- "Copy to others" at the right end of the pill row (Config/WindowCopy.lua)
    T.copyLink = Controls.Link(pillsFrame, function()
        if not ns.C.inCombat() then
            Config.OpenCopy(Config.GetPage())
        end
    end)
    T.copyLink.frame:SetPoint("RIGHT", pillsFrame, "RIGHT", -EDGE, 0)
    T.copyLink.frame:Hide()
    W.tabs = T
    W.tabsH, W.pillsH = 0, 0
    -- a new window width changes how much room the tabs have
    bar:SetScript("OnSizeChanged", function()
        Config.LayoutTabs()
    end)
end

-- Placement of the tabs: natural width, together shorter than the row; more than the room, every tab gives up the same share.
function Config.LayoutTabs()
    local W = window()
    local T = W and W.tabs
    if not T or T.count == 0 then
        return
    end
    local widths, total = {}, 0
    for i = 1, T.count do
        widths[i] = math.max(TAB_MIN, (T.buttons[i].text:GetStringWidth() or 0) + 2 * TAB_PAD)
        total = total + widths[i]
    end
    local room = (T.frame:GetWidth() or 0) - EDGE
    if room > 0 and total > room then
        local cut = (total - room) / T.count
        for i = 1, T.count do
            widths[i] = math.max(TAB_MIN, widths[i] - cut)
        end
    end
    local x = EDGE
    for i = 1, T.count do
        local frame = T.buttons[i].frame
        frame:SetWidth(widths[i])
        frame:ClearAllPoints()
        frame:SetPoint("TOPLEFT", T.frame, "TOPLEFT", x, 0)
        x = x + widths[i]
    end
end

-- State -------------------------------------------------------------------------------------------------------------------------

-- The pages of a tab that can be opened now; the main page itself is the first page of its own tab.
local function pagesOf(rootId, tab)
    local list = {}
    if tab.key == "_root" then
        list[1] = rootId
    end
    for i = 1, #tab.pages do
        if Schema.IsVisible(tab.pages[i]) then
            list[#list + 1] = tab.pages[i]
        end
    end
    return list
end

-- The label of a page in the pill row: the tab title for the main page, else page.pill, else the page title.
local function labelOf(rootId, tab, id)
    local page = Schema.GetPage(id)
    local label = page.title or id
    if id == rootId then
        label = tab.title or label
    elseif page.pill and page.pill ~= "" then
        label = page.pill
    end
    return label
end

-- The name of the shown page in the pill row (the footer names it); nil while no pill row is visible.
function Config.EntryName()
    local W = window()
    local T = W and W.tabs
    if not W or (W.pillsH or 0) <= 0 or not T or not T.pages then
        return nil
    end
    local id = Config.GetPage()
    if id ~= T.rootId then
        local page = Schema.GetPage(id)
        if page and page.title and page.title ~= "" then
            return page.title -- the title of the sub page, not its short pill label
        end
    end
    return labelOf(T.rootId, T.tab, id)
end

-- The chips of the pages of one tab.
local function pillItems(rootId, tab, ids)
    local pageId = Config.GetPage()
    local items = {}
    for i = 1, #ids do
        local id = ids[i]
        local page = Schema.GetPage(id)
        local dim = page.pillState ~= nil and DB.Get(page.pillState) == false
        items[i] = { label = labelOf(rootId, tab, id), selected = id == pageId, dim = dim, run = function()
            Config.Select(id, true)
        end }
    end
    return items
end

-- The link "Copy to others" shows while the pill row does and the shown page has pages to copy to; the pills end before it. Pale in
-- combat (a click does nothing then).
function Config.RefreshCopyLink()
    local W = window()
    local T = W and W.tabs
    local link = T and T.copyLink
    if not link then
        return
    end
    local pageId = Config.GetPage()
    local on = pageId ~= nil and T.pillsFrame:IsShown() and #Schema.CopySiblings(pageId) > 0
    link.frame:SetShown(on)
    local right = EDGE
    local inFooter = false
    if on then
        link:Set(L("Auf andere übertragen", "Copy to others"))
        link.frame:SetAlpha(ns.C.inCombat() and 0.5 or 1)
        local linkW = link.frame:GetWidth()
        local rowW = (T.pillsFrame:GetWidth() or 0) - 2 * EDGE
        -- the chips do not fit next to the link (narrow window, many elements): the link moves to the footer, left of the reset button
        inFooter = rowW > 0 and (T.pills.natural or 0) + linkW + 12 > rowW and W.footer ~= nil and W.resetButton ~= nil
        if inFooter then
            link.frame:SetParent(W.footer)
            link.frame:ClearAllPoints()
            link.frame:SetPoint("RIGHT", W.resetButton, "LEFT", -16, 0)
        else
            link.frame:SetParent(T.pillsFrame)
            link.frame:ClearAllPoints()
            link.frame:SetPoint("RIGHT", T.pillsFrame, "RIGHT", -EDGE, 0)
            right = EDGE + linkW + 12
        end
    end
    T.copyInFooter = inFooter and link.frame:GetWidth() or nil
    T.pills.frame:ClearAllPoints()
    T.pills.frame:SetPoint("TOPLEFT", T.pillsFrame, "TOPLEFT", EDGE, 0)
    T.pills.frame:SetPoint("BOTTOMRIGHT", T.pillsFrame, "BOTTOMRIGHT", -right, 0)
    if T.pills.items then
        T.pills:Set(T.pills.items) -- the room changed
    end
    if Config.LayoutFooter then
        Config.LayoutFooter()
    end
end

-- Called on every render, before the lane and the preview are placed.
function Config.ApplyTabs()
    Config.ApplyTabsRows()
    -- the dialog belongs to one page
    if Config.CopyOpen() and Config.CopyFrom() ~= Config.GetPage() then
        Config.CloseCopy()
    end
    Config.RefreshCopyLink()
end

-- The page a tab opens: the one that was shown in it last, else its first.
local function tabTarget(W, rootId, entry)
    local target = entry.pages[1]
    local lastId = W.lastPill and W.lastPill[rootId .. "|" .. entry.tab.key]
    for k = 1, #entry.pages do
        if entry.pages[k] == lastId then
            target = lastId
        end
    end
    return target
end

local function rememberStates(T, ids)
    for i = 1, #ids do
        local state = Schema.GetPage(ids[i]).pillState
        if state then
            T.pillPaths[state] = true
        end
    end
end

local function placeBand(T, band, offset)
    band:ClearAllPoints()
    band:SetPoint("TOPLEFT", T.frame:GetParent(), "TOPLEFT", SIDE_W + 1, -HEADER_H - 1 - offset)
    band:SetPoint("TOPRIGHT", T.frame:GetParent(), "TOPRIGHT", 0, -HEADER_H - 1 - offset)
end

-- One row for the module: the elements, then the other tabs as chips; the pages of the tab that is shown, when it has several, in a
-- second row. `el` is the entry (tab, pages) of the element tab.
local function applyElements(W, T, rootId, tabs, shownTabs, el)
    local pageId = Config.GetPage()
    local current = Schema.TabOf(pageId)
    local currentTab = tabs[current or 1]
    T.count = 0
    T.frame:Hide()
    for i = 1, #T.buttons do
        T.buttons[i].frame:Hide()
    end
    local others, general = {}, nil
    for i = 1, #shownTabs do
        local entry = shownTabs[i]
        if entry ~= el then
            if entry.tab.key == "_root" then
                general = entry
            else
                others[#others + 1] = entry
            end
        end
    end
    if general then
        others[#others + 1] = general
    end
    local sub = nil
    for i = 1, #others do
        if others[i].tab == currentTab and #others[i].pages > 1 then
            sub = others[i]
        end
    end
    rememberStates(T, el.pages)
    if sub then
        rememberStates(T, sub.pages)
    end
    T.rootId = rootId
    T.tab, T.pages = nil, nil
    if currentTab == el.tab then
        T.tab, T.pages = el.tab, el.pages
    elseif sub then
        T.tab, T.pages = sub.tab, sub.pages
    end
    T.build1 = function()
        local items = pillItems(rootId, el.tab, el.pages)
        for k = 1, #others do
            local entry = others[k]
            local target = tabTarget(W, rootId, entry)
            local shownTab = Schema.Tabs(rootId)[Schema.TabOf(Config.GetPage()) or 1]
            items[#items + 1] = { label = entry.tab.short or entry.tab.title or entry.tab.key, selected = entry.tab == shownTab,
                gapBefore = k == 1, run = function()
                    Config.Select(target, true)
                end }
        end
        return items
    end
    T.build2 = sub and function()
        return pillItems(rootId, sub.tab, sub.pages)
    end or nil
    placeBand(T, T.pillsFrame, 0)
    T.pillsFrame:Show()
    Config.RefreshCopyLink()
    T.pills:Set(T.build1())
    Config.RefreshCopyLink() -- now that the chips know their natural width
    W.tabsH, W.pillsH = 0, PILLS_H
    if sub then
        placeBand(T, T.subFrame, PILLS_H)
        T.subFrame:Show()
        T.subPills:Set(T.build2())
        W.pillsH = 2 * PILLS_H
    else
        T.subFrame:Hide()
    end
end

function Config.ApplyTabsRows()
    local W = window()
    local T = W and W.tabs
    if not T then
        return
    end
    local pageId = Config.GetPage()
    local rootId = not W.searching and not Config.HeadModuleOff() and pageId and Schema.Root(pageId) or nil -- module off: no tabs
    local tabs = rootId and Schema.Tabs(rootId) or {}
    local shownTabs = {}
    for i = 1, #tabs do
        local pages = pagesOf(rootId, tabs[i])
        if #pages > 0 then
            shownTabs[#shownTabs + 1] = { tab = tabs[i], pages = pages }
        end
    end
    T.pillPaths = {}
    T.pages = nil
    T.subFrame:Hide()
    T.build1, T.build2 = nil, nil
    if #shownTabs == 0 then
        W.tabsH, W.pillsH = 0, 0
        T.count = 0
        T.frame:Hide()
        T.pillsFrame:Hide()
        return
    end
    local elTab = Schema.ElementTab(rootId)
    for i = 1, #shownTabs do
        if elTab and shownTabs[i].tab == elTab and #shownTabs[i].pages > 1 then
            applyElements(W, T, rootId, tabs, shownTabs, shownTabs[i])
            return
        end
    end
    placeBand(T, T.pillsFrame, TABS_H)
    local current = Schema.TabOf(pageId)
    local chosen
    for i = 1, #shownTabs do
        local btn = T.buttons[i] or newTab(T, i)
        local entry = shownTabs[i]
        btn.target = tabTarget(W, rootId, entry)
        btn.text:SetText(entry.tab.title or entry.tab.key)
        btn.selected = entry.tab == tabs[current or 1]
        if btn.selected then
            chosen = entry
        end
        paintTab(btn)
        btn.frame:Show()
    end
    for i = #shownTabs + 1, #T.buttons do
        T.buttons[i].frame:Hide()
    end
    T.count = #shownTabs
    Config.LayoutTabs()
    W.tabsH = TABS_H
    T.frame:Show()
    chosen = chosen or shownTabs[1]
    if #chosen.pages > 1 then
        T.rootId, T.tab, T.pages = rootId, chosen.tab, chosen.pages
        rememberStates(T, chosen.pages)
        T.build1 = function()
            return pillItems(rootId, chosen.tab, chosen.pages)
        end
        -- shown before Set: the row measures its room there
        T.pillsFrame:Show()
        Config.RefreshCopyLink()
        T.pills:Set(T.build1())
        W.pillsH = PILLS_H
    else
        W.pillsH = 0
        T.pillsFrame:Hide()
    end
end

-- A setting changed: the rows follow the switches of their pages (only the rows, no render).
function Config.TabsOnSetting(path)
    local W = window()
    local T = W and W.tabs
    if T and T.build1 and T.pillPaths[path] and T.pillsFrame:IsShown() then
        T.pills:Set(T.build1())
        if T.build2 and T.subFrame:IsShown() then
            T.subPills:Set(T.build2())
        end
    end
end
