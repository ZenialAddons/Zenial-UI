local ADDON, ns = ...

local DB, E = ns.DB, ns.E
local Layout = ns.Layout
local Editor = ns.Editor or {}
ns.Editor = Editor

-- Undo and redo of the layout editor. A step stores, per changed item, the complete override before and after
-- (nil means "no override"), so undoing restores the exact previous state of the layout.
local History = { limit = 100, layout = nil, coalesceSeconds = 1 }
Editor.History = History

local undo, redo = {}, {}

local function changed()
    if Editor.OnHistory then
        Editor.OnHistory()
    end
end

function History.Clear()
    for i = #undo, 1, -1 do
        undo[i] = nil
    end
    for i = #redo, 1, -1 do
        redo[i] = nil
    end
    changed()
end

function History.CanUndo()
    return #undo > 0
end

function History.CanRedo()
    return #redo > 0
end

function History.Count()
    return #undo, #redo
end

-- Name of the layout the editor writes to, or nil while nothing may be written. The rule of the core (Layout.Set): only the
-- layout that was settled for this profile (Layout.owner); between a profile change and the activation of its layout nothing
-- is written, neither under the name of the old profile nor into "Default".
function History.LayoutName()
    local layouts = DB.profile and DB.profile.layouts
    if not layouts or Layout.owner ~= DB.profile then
        return nil
    end
    return layouts[Layout.active] and Layout.active or "Default"
end

-- Copy of the stored override of one item in the active layout (nil when there is none).
function History.Snapshot(id)
    local name = History.LayoutName()
    local layout = name and DB.profile.layouts[name]
    local override = layout and layout.items[id]
    return override and Layout.deepCopy(override) or nil
end

local same = Layout.Same
History.same = same

-- `changes` is a list of { id, before, after }. A step with the same non-nil `key` as the previous one, pushed
-- within a second, extends it (arrow key repeats, wheel turns) so that it undoes in one go.
function History.Push(changes, key)
    local name = History.LayoutName()
    if not name then
        return
    end
    local kept = {}
    for i = 1, #changes do
        local c = changes[i]
        if not same(c.before, c.after) then
            kept[#kept + 1] = c
        end
    end
    if #kept == 0 then
        return
    end
    History.layout = name
    for i = #redo, 1, -1 do
        redo[i] = nil
    end
    local now = GetTime()
    local last = undo[#undo]
    if key and last and last.key == key and now - last.time <= History.coalesceSeconds and last.layout == name
        and last.profile == DB.profile then
        last.time = now
        for i = 1, #kept do
            local c = kept[i]
            for j = 1, #last.changes do
                if last.changes[j].id == c.id then
                    last.changes[j].after = c.after
                    c = nil
                    break
                end
            end
            if c then
                last.changes[#last.changes + 1] = c
            end
        end
    else
        undo[#undo + 1] = { layout = name, profile = DB.profile, key = key, time = now, changes = kept }
        if #undo > History.limit then
            table.remove(undo, 1)
        end
    end
    changed()
end

-- Writes the stored overrides of one step back in a single commit: only into the layout and the profile the step was
-- made in, and only while the core lets the editor write there (History.LayoutName).
local function restore(step, field)
    if step.profile ~= DB.profile or step.layout ~= History.LayoutName() then
        return false
    end
    local layout = DB.profile.layouts[step.layout]
    if not layout then
        return false
    end
    local items = {}
    for id, value in pairs(layout.items) do
        items[id] = value
    end
    for i = 1, #step.changes do
        local c = step.changes[i]
        local value = c[field]
        items[c.id] = value ~= nil and Layout.deepCopy(value) or nil
    end
    local ok = Layout.Commit(step.layout, { base = layout.base, items = items })
    if ok then
        Layout.Refresh()
    end
    return ok
end

function History.Undo()
    local step = undo[#undo]
    if not step then
        return false
    end
    if not restore(step, "before") then
        return false
    end
    undo[#undo] = nil
    redo[#redo + 1] = step
    step.key = nil -- a later operation never extends an undone step
    changed()
    return true
end

function History.Redo()
    local step = redo[#redo]
    if not step then
        return false
    end
    if not restore(step, "after") then
        return false
    end
    redo[#redo] = nil
    undo[#undo + 1] = step
    step.key = nil
    changed()
    return true
end

-- The history belongs to one layout of one profile.
E.On("ZUI_LAYOUT_CHANGED", function(_, name)
    if History.layout ~= nil and History.layout ~= name and (#undo > 0 or #redo > 0) then
        History.Clear()
    end
    History.layout = name
end, "editor")

E.On("ZUI_PROFILE_CHANGED", function()
    History.Clear()
end, "editor")
