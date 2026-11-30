local ADDON, ns = ...

local L, Schema, Controls = ns.L, ns.Schema, ns.Controls
local Config = ns.Config

-- Search entries of the pages that are built in code (Kit pages, registered with Config.RegisterCustomPage). The schema
-- pages are indexed by Schema.Search itself. The entries are collected on the first search, not when the addon loads and
-- not when the window opens:
--   * every such page gets an entry for its own title, so it is found by name;
--   * a page that was never shown is built once, hidden, so that the settings it creates become known. The built page
--     is kept and shown later like any other, nothing is built twice. A page that lists its settings in `items`
--     ({ def = ... } entries, as the notification pages do) is searched through them; `advanced` names the items that sit
--     in the collapsed `section`, which a result opens.
-- Not found: lists that are filled at display time (detected abilities)
-- and settings a page draws without listing them in `items`.

local normalize = Schema.Normalize
local entries
local skipped = {} -- pages that were not built for the index because their module was off

local function text(value)
    return Controls.Resolve(value)
end

-- Builds the page without showing it; returns its object or nil.
local function built(W, pageId)
    local entry = W.customPages[pageId]
    if entry then
        return entry.obj
    end
    local custom = Config.custom[pageId]
    if not custom or custom.static or not W.host then
        return nil
    end
    if Schema.ModuleOff(pageId) then -- no frames for a disabled module
        skipped[pageId] = true
        return nil
    end
    local frame = CreateFrame("Frame", nil, W.host)
    frame:SetAllPoints(W.host)
    local ok, obj = pcall(custom.build, frame)
    frame:Hide()
    if not ok or type(obj) ~= "table" then
        -- not kept: showing the page later builds it again and reports the failure there
        return nil
    end
    W.customPages[pageId] = { frame = frame, obj = obj }
    return obj
end

local function sectionName(obj)
    local label = obj.section and obj.section.text
    return label and label.GetText and label:GetText() or nil
end

local function collect(W, page, list)
    if Config.custom[page.id] and Schema.IsVisible(page.id) then
        local title = text(page.title)
        list[#list + 1] = { pageId = page.id, control = { type = "page", label = title, desc = page.desc },
            label = normalize(title), desc = normalize(text(page.desc)), page = normalize(title), section = "",
            root = page.module ~= nil and not page.parent }
        local obj = built(W, page.id)
        local items = obj and obj.items
        if type(items) == "table" then
            local advanced = {}
            for i = 1, #(obj.advanced or {}) do
                advanced[obj.advanced[i]] = true
            end
            local name = sectionName(obj)
            for i = 1, #items do
                local def = items[i].def
                if def and def.label then
                    local shown = advanced[items[i]] and name or nil
                    list[#list + 1] = { pageId = page.id, control = def, label = normalize(text(def.label)),
                        desc = normalize(text(def.desc)), page = normalize(title), section = normalize(shown),
                        shownSection = shown }
                end
            end
        end
    end
    if not Config.custom[page.id] and page.module and not page.parent and Schema.IsVisible(page.id) then
        -- a schema main page of a module is found by its title as well (its settings are in the schema index)
        local title = text(page.title)
        list[#list + 1] = { pageId = page.id, control = { type = "page", label = title, desc = page.desc },
            label = normalize(title), desc = normalize(text(page.desc)), page = normalize(title), section = "", root = true }
    end
    for i = 1, #page.children do
        collect(W, page.children[i], list)
    end
end

-- The extra entries for Schema.Search, collected once and kept until ResetSearchIndex.
Schema.SetExtraIndex(function()
    local W = Config.W
    for pageId in pairs(skipped) do
        if not Schema.ModuleOff(pageId) then -- a module was switched on: its page can be searched now
            entries = nil
            skipped = {}
            break
        end
    end
    if entries or not W then
        return entries
    end
    local list = {}
    local roots = Schema.Pages()
    for i = 1, #roots do
        collect(W, roots[i], list)
    end
    for i = 1, #list do
        list[i].seq = 100000 + i
    end
    entries = list
    return entries
end)

-- Drops the entries (the built pages stay); the next search collects them again.
function Config.ResetSearchIndex()
    entries = nil
    skipped = {}
end

-- A result on a built page: opens the collapsed section that holds the setting, scrolls to its row and flashes it.
function Config.ScrollToKitControl(def)
    local W = Config.W
    local obj = W and W.active and W.active.obj
    local items = obj and obj.items
    if type(items) ~= "table" or not obj.scroll then
        return false
    end
    for i = 1, #items do
        local item = items[i]
        if item.def == def then
            local advanced = obj.advanced or {}
            for k = 1, #advanced do
                if advanced[k] == item and obj.section and not obj.section.open then
                    obj.section:SetOpen(true)
                end
            end
            local y = item.c.frame.zuiY
            if y then
                obj.scroll:SetScroll(y - 56)
                item.c:Flash()
            end
            return true
        end
    end
    return false
end
