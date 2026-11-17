local ADDON, ns = ...

local D, L, Schema, Controls = ns.D, ns.L, ns.Schema, ns.Controls
local Config = ns.Config

-- Sidebar navigation, the search field and the search results page.

local NAV_TOP, NAV_BOTTOM = 106, 76
local SEARCH_TOP = 62
local ITEM_H = 34
local GROUP_H = 30
local RESULT_H = 68

-- Navigation -------------------------------------------------------------------------------------------------------

local function visibleChildren(page)
    local out = {}
    for i = 1, #page.children do
        if Schema.IsVisible(page.children[i].id) then
            out[#out + 1] = page.children[i]
        end
    end
    return out
end

local function insideRoot(root, pageId)
    local page = Schema.GetPage(pageId)
    while page do
        if page.id == root.id then
            return true
        end
        page = page.parent and Schema.GetPage(page.parent)
    end
    return false
end

local function isExpanded(W, root)
    local state = W.expanded[root.id]
    if state ~= nil then
        return state
    end
    return insideRoot(root, Config.GetPage())
end

local function paintItem(item)
    local selected = item.selected
    local r, g, b = D.color("raised")
    item.bg:SetColorTexture(r, g, b, selected and 0.8 or (item.hot and 0.5 or 0))
    item.bg:SetShown(selected or item.hot == true)
    item.edge:SetColorTexture(D.color("accent"))
    item.edge:SetShown(selected)
    item.title.zuiColor = selected and "text" or "muted"
    Controls.Paint(item.title)
    item.icon:SetVertexColor(D.color(selected and "accent" or "muted"))
    item.chevron:SetVertexColor(D.color("muted"))
end

local function getItem(W, i)
    local nav = W.nav
    local item = nav.items[i]
    if item then
        return item
    end
    item = CreateFrame("Button", nil, nav.scroll.child)
    item:SetHeight(ITEM_H)
    item.bg = item:CreateTexture(nil, "BACKGROUND")
    item.bg:SetAllPoints(item)
    item.edge = item:CreateTexture(nil, "ARTWORK")
    item.edge:SetPoint("TOPLEFT", item, "TOPLEFT", 0, -4)
    item.edge:SetPoint("BOTTOMLEFT", item, "BOTTOMLEFT", 0, 4)
    item.edge:SetWidth(ns.Pixel.px(3))
    item.icon = item:CreateTexture(nil, "OVERLAY")
    item.icon:SetSize(16, 16)
    item.title = D.text(item, "strong", "body")
    item.title:SetJustifyH("LEFT")
    item.title:SetWordWrap(false)
    item.chevron = item:CreateTexture(nil, "OVERLAY")
    item.chevron:SetSize(12, 12)
    item.chevron:SetPoint("RIGHT", item, "RIGHT", -14, 0)
    item:SetScript("OnEnter", function()
        item.hot = true
        paintItem(item)
    end)
    item:SetScript("OnLeave", function()
        item.hot = false
        paintItem(item)
    end)
    item:SetScript("OnClick", function()
        Config.NavClick(item.pageId)
    end)
    D.register(item, function()
        if not Controls.suspended then
            paintItem(item)
        end
    end)
    nav.items[i] = item
    return item
end

-- A group row: small capitals, dimmed, a plain frame (no mouse, no click) so that nothing can select it.
local function getGroup(W, i)
    local nav = W.nav
    local group = nav.groups[i]
    if group then
        return group
    end
    group = CreateFrame("Frame", nil, nav.scroll.child)
    group:SetHeight(GROUP_H)
    group.text = D.text(group, "strong", "tiny")
    group.text:SetJustifyH("LEFT")
    group.text:SetPoint("BOTTOMLEFT", group, "BOTTOMLEFT", 16, 6)
    group.text:SetPoint("RIGHT", group, "RIGHT", -12, 0)
    group.text:SetWordWrap(false)
    group.text.zuiColor = "muted"
    Controls.Paint(group.text)
    D.register(group, function()
        if not Controls.suspended then
            Controls.Paint(group.text)
        end
    end)
    nav.groups[i] = group
    return group
end

-- The top-level pages have no group of their own. The pages of the modules (page.module) are the group "Module",
-- everything before them is "Einstellungen", everything after them "System"; a page without a module between two
-- module pages (Notifications) belongs to the modules.
local GROUP_TITLES = {
    settings = function() return L("Einstellungen", "Settings") end,
    modules = function() return L("Module", "Modules") end,
    system = function() return L("System", "System") end,
}

local function groupIds(roots)
    local first, last
    for i = 1, #roots do
        if roots[i].module then
            first, last = first or i, i
        end
    end
    local ids = {}
    for i = 1, #roots do
        ids[i] = (first and i >= first and i <= last) and "modules" or (first and i > last and "system" or "settings")
    end
    return ids
end

-- Rebuilds the visible entries from the schema (module pages appear and disappear with their module).
function Config.RefreshNav()
    local W = Config.W
    local nav = W.nav
    local list = {}
    local roots = {}
    local allRoots = Schema.Pages()
    for i = 1, #allRoots do
        if Schema.IsVisible(allRoots[i].id) then
            roots[#roots + 1] = allRoots[i]
        end
    end
    local ids = groupIds(roots)
    local lastGroup
    for i = 1, #roots do
        local root = roots[i]
        if ids[i] ~= lastGroup then
            lastGroup = ids[i]
            list[#list + 1] = { group = ids[i] }
        end
        local kids = visibleChildren(root)
        list[#list + 1] = { page = root, depth = 0, kids = #kids }
        if #kids > 0 and isExpanded(W, root) then
            for k = 1, #kids do
                list[#list + 1] = { page = kids[k], depth = 1, kids = 0 }
            end
        end
    end
    local selected = Config.GetPage()
    for i = 1, #nav.items do
        nav.items[i]:Hide()
    end
    for i = 1, #nav.groups do
        nav.groups[i]:Hide()
    end
    local y = 6
    local count, groups = 0, 0
    for i = 1, #list do
        local entry = list[i]
        if entry.group then
            groups = groups + 1
            local group = getGroup(W, groups)
            group.text:SetText(Controls.Upper(GROUP_TITLES[entry.group]()))
            group:ClearAllPoints()
            group:SetPoint("TOPLEFT", nav.scroll.child, "TOPLEFT", 0, -y)
            group:SetPoint("TOPRIGHT", nav.scroll.child, "TOPRIGHT", 0, -y)
            group:Show()
            y = y + GROUP_H
        else
            count = count + 1
            local item = getItem(W, count)
            local page = entry.page
            item.pageId = page.id
            item.selected = not W.searching and page.id == selected
            item:ClearAllPoints()
            item:SetPoint("TOPLEFT", nav.scroll.child, "TOPLEFT", 0, -y)
            item:SetPoint("TOPRIGHT", nav.scroll.child, "TOPRIGHT", 0, -y)
            item.icon:ClearAllPoints()
            item.title:ClearAllPoints()
            if entry.depth == 0 then
                D.setIcon(item.icon, page.icon or "settings")
                item.icon:SetPoint("LEFT", item, "LEFT", 16, 0)
                item.icon:Show()
                item.title:SetPoint("LEFT", item, "LEFT", 42, 0)
            else
                item.icon:Hide()
                item.title:SetPoint("LEFT", item, "LEFT", 42, 0)
            end
            item.title:SetPoint("RIGHT", item, "RIGHT", -32, 0)
            item.title:SetText(page.title or page.id)
            if entry.kids > 0 then
                D.setIcon(item.chevron, isExpanded(W, page) and "down" or "right")
                item.chevron:Show()
            else
                item.chevron:Hide()
            end
            paintItem(item)
            item:Show()
            y = y + ITEM_H
        end
    end
    nav.count = count
    nav.scroll:SetContentHeight(y + 8)
end

function Config.NavClick(pageId)
    local W = Config.W
    local page = Schema.GetPage(pageId)
    if not page then
        return
    end
    if #visibleChildren(page) > 0 then
        if Config.GetPage() == pageId and not W.searching then
            W.expanded[pageId] = not isExpanded(W, page)
        else
            W.expanded[pageId] = true
        end
    end
    Config.Select(pageId)
    Config.RefreshNav()
end

function Config.BuildNav(W, side)
    local scroll = Config.NewScroll(side)
    scroll.frame:SetPoint("TOPLEFT", side, "TOPLEFT", 0, -NAV_TOP)
    scroll.frame:SetPoint("BOTTOMRIGHT", side, "BOTTOMRIGHT", -1, NAV_BOTTOM)
    W.nav = { scroll = scroll, items = {}, groups = {}, count = 0 }
end

-- Search ---------------------------------------------------------------------------------------------------------------

local function chrome(W)
    local text = W.search:GetText()
    W.placeholder:SetShown(text == "")
    W.clear:SetShown(text ~= "")
end

local function clearSearch(W)
    W.search:SetText("")
    Config.SetSearch("")
end

-- The field sits at the top of the sidebar, over the full width, so it is seen before the page list.
function Config.BuildSearch(W, side)
    local box = CreateFrame("Frame", nil, side)
    box:SetHeight(30)
    box:SetPoint("TOPLEFT", side, "TOPLEFT", 12, -SEARCH_TOP)
    box:SetPoint("TOPRIGHT", side, "TOPRIGHT", -13, -SEARCH_TOP)
    Controls.Field(box)
    -- a visible hairline at rest (the plain field border vanishes on the sidebar surface)
    local function rest()
        box.zuiPanel:SetBorderColor(D.color("lineStrong"))
    end
    rest()
    local icon = box:CreateTexture(nil, "OVERLAY")
    D.setIcon(icon, "search")
    icon:SetSize(14, 14)
    icon:SetPoint("LEFT", box, "LEFT", 9, 0)
    icon:SetVertexColor(D.color("muted"))
    local edit = CreateFrame("EditBox", nil, box)
    edit:SetPoint("TOPLEFT", box, "TOPLEFT", 30, 0)
    edit:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -26, 0)
    edit:SetAutoFocus(false)
    D.font(edit, "body", "body")
    edit:SetTextColor(D.color("text"))
    local placeholder = D.text(box, "body", "body")
    placeholder:SetPoint("LEFT", box, "LEFT", 30, 0)
    placeholder.zuiColor = "muted"
    Controls.Paint(placeholder)
    placeholder:SetText(L("Suchen", "Search"))
    local clear = Config.IconButton(box, "close", 22)
    clear:SetPoint("RIGHT", box, "RIGHT", -3, 0)
    clear:Hide()
    W.searchBox, W.search, W.placeholder, W.clear, W.searchIcon = box, edit, placeholder, clear, icon
    edit:SetScript("OnTextChanged", function(self, userInput)
        chrome(W)
        if userInput then
            Config.SetSearch(self:GetText())
        end
    end)
    edit:SetScript("OnEnterPressed", function(self)
        Config.OpenFirstResult()
        self:ClearFocus()
    end)
    edit:SetScript("OnEscapePressed", function(self)
        if self:GetText() ~= "" then
            clearSearch(W)
        end
        self:ClearFocus()
    end)
    edit:SetScript("OnEditFocusGained", function()
        Controls.StyleField(box, "focus")
    end)
    edit:SetScript("OnEditFocusLost", rest)
    clear:SetScript("OnClick", function()
        clearSearch(W)
        edit:SetFocus()
    end)
    D.register(box, function()
        if not Controls.suspended then
            if not edit:HasFocus() then
                rest()
            end
            icon:SetVertexColor(D.color("muted"))
            edit:SetTextColor(D.color("text"))
            Controls.Paint(placeholder)
        end
    end)
end

-- Typing shows the results page; clearing the text returns to the page that was open. `changes`: the list of the settings that
-- differ from the default instead of a search (Config.ShowChanges); the field holds its name, editing it makes it a search.
function Config.SetSearch(text, changes)
    local W = Config.W
    if not W then
        return
    end
    local trimmed = string.match(text or "", "^%s*(.-)%s*$")
    chrome(W)
    W.changes = changes == true and trimmed ~= ""
    if trimmed == "" then
        if W.searching then
            W.searching, W.searchText = false, nil
            Config.Render()
            Config.RefreshNav()
        end
        return
    end
    local first = not W.searching
    W.searching, W.searchText = true, trimmed
    Config.Render()
    if first then
        Config.RefreshNav()
    end
end

-- "My changes": the results page lists the settings that differ from the default, the search field names the list.
function Config.ShowChanges()
    local W = Config.W
    if not W then
        return
    end
    local name = L("Meine Änderungen", "My changes")
    W.search:SetText(name)
    Config.SetSearch(name, true)
end

local function getResult(W, i)
    local list = W.resultItems
    if not list then
        list = {}
        W.resultItems = list
    end
    local item = list[i]
    if item then
        return item
    end
    item = CreateFrame("Button", nil, W.scroll.child)
    item:SetHeight(RESULT_H)
    item.bg = item:CreateTexture(nil, "BACKGROUND")
    item.bg:SetAllPoints(item)
    item.bg:Hide()
    item.line = D.line(item)
    item.line:SetPoint("BOTTOMLEFT", item, "BOTTOMLEFT", 12, 0)
    item.line:SetPoint("BOTTOMRIGHT", item, "BOTTOMRIGHT", -12, 0)
    item.label = D.text(item, "strong", "label")
    item.label:SetJustifyH("LEFT")
    item.label:SetPoint("TOPLEFT", item, "TOPLEFT", 24, -10)
    item.label:SetPoint("TOPRIGHT", item, "TOPRIGHT", -24, -10)
    item.label:SetWordWrap(false)
    item.crumb = D.text(item, "body", "small")
    item.crumb:SetJustifyH("LEFT")
    item.crumb:SetPoint("TOPLEFT", item, "TOPLEFT", 24, -28)
    item.crumb:SetPoint("TOPRIGHT", item, "TOPRIGHT", -24, -28)
    item.crumb:SetWordWrap(false)
    item.desc = D.text(item, "body", "small")
    item.desc:SetJustifyH("LEFT")
    item.desc:SetPoint("TOPLEFT", item, "TOPLEFT", 24, -45)
    item.desc:SetPoint("TOPRIGHT", item, "TOPRIGHT", -24, -45)
    item.desc:SetWordWrap(false)
    item:SetScript("OnEnter", function()
        item.bg:SetColorTexture(D.color("raised"))
        item.bg:Show()
    end)
    item:SetScript("OnLeave", function()
        item.bg:Hide()
    end)
    item:SetScript("OnClick", function()
        Config.HighlightControl(item.pageId, item.control)
    end)
    D.register(item, function()
        if not Controls.suspended then
            item.label:SetTextColor(D.color("text"))
            item.crumb:SetTextColor(D.color("accent"))
            item.desc:SetTextColor(D.color("muted"))
        end
    end)
    item.label:SetTextColor(D.color("text"))
    item.crumb:SetTextColor(D.color("accent"))
    item.desc:SetTextColor(D.color("muted"))
    list[i] = item
    return item
end

function Config.ReleaseResults()
    local W = Config.W
    for i = 1, #(W.resultItems or {}) do
        W.resultItems[i]:Hide()
    end
    if W.emptyTitle then
        W.emptyTitle:Hide()
        W.emptyHint:Hide()
    end
end

local function crumbText(pageId, section)
    local names = {}
    local chain = Schema.Crumb(pageId)
    for i = 1, #chain do
        names[#names + 1] = chain[i].title
    end
    if section and section ~= "" then
        names[#names + 1] = section
    end
    return table.concat(names, "  ›  ")
end

function Config.RenderResults()
    local W = Config.W
    local results = W.changes and Schema.Modified() or Schema.Search(W.searchText or "")
    W.results = results
    if W.changes then
        W.title:SetText(L("Meine Änderungen", "My changes"))
        Config.SetSubtitle(#results == 1 and L("Eine Einstellung weicht vom Standard ab.", "1 setting differs from the default.")
            or string.format(L("%d Einstellungen weichen vom Standard ab.", "%d settings differ from the default."), #results))
    else
        W.title:SetText(L("Suche", "Search"))
        Config.SetSubtitle(string.format(L("%d Treffer für „%s“", "%d results for \"%s\""), #results, W.searchText or ""))
    end
    local child, y = W.scroll.child, 6
    for i = 1, #results do
        local item = getResult(W, i)
        local r = results[i]
        item.pageId, item.control = r.pageId, r.control
        item:ClearAllPoints()
        item:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -y)
        item:SetPoint("TOPRIGHT", child, "TOPRIGHT", 0, -y)
        item.label:SetText(Controls.Resolve(r.control.label))
        item.crumb:SetText(crumbText(r.pageId, r.section or r.control.section))
        item.desc:SetText(Controls.Resolve(r.control.desc))
        item:Show()
        y = y + RESULT_H
    end
    if #results == 0 then
        if not W.emptyTitle then
            W.emptyTitle = D.text(child, "strong", "title")
            W.emptyTitle:SetPoint("TOP", child, "TOP", 0, -70)
            W.emptyHint = D.text(child, "body", "body")
            W.emptyHint:SetPoint("TOP", child, "TOP", 0, -102)
            W.emptyHint.zuiColor = "muted"
            Controls.Paint(W.emptyHint)
        end
        if W.changes then
            W.emptyTitle:SetText(L("Alle Einstellungen stehen auf dem Standard.", "All settings are at their default."))
            W.emptyHint:SetText("")
        else
            W.emptyTitle:SetText(L("Nichts gefunden", "Nothing found"))
            W.emptyHint:SetText(L("Versuche einen anderen Begriff, zum Beispiel „Größe“ oder „Animation“.",
                "Try another word, for example \"size\" or \"animation\"."))
        end
        W.emptyTitle:Show()
        W.emptyHint:Show()
        y = 160
    end
    W.scroll:SetContentHeight(y + 20)
end

function Config.OpenFirstResult()
    local W = Config.W
    local first = W and W.searching and W.results and W.results[1]
    if first then
        Config.HighlightControl(first.pageId, first.control)
    end
end
