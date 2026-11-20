local ADDON, ns = ...

local L = ns.L
local Editor = ns.Editor
local Panel = Editor and Editor.Panel
if not Panel then
    return -- the panel file is not loaded (tests that leave out editor files)
end
local View = Editor.View

-- The section "Smart Layout" of the side bar: for a member of the smart column (minimap, quest tracker, damage meter)
-- one button takes it out of the column, for one that was taken out one button takes it back in. The element keeps the
-- place it has in the layout; only the setting smart.members.<id> changes (Stack.Detach, Stack.Adopt). Not an undo step
-- of the editor, like the other settings of the bar.
local Smart = {}
Panel.Smart = Smart

local button

local function isMemberId(id)
    for _, member in ipairs(ns.Stack.ORDER) do
        if member == id then
            return true
        end
    end
    return false
end

function Smart.Hide()
    if button then
        button.frame:Hide()
    end
end

-- Puts the section under offset `y` when the column is on and `id` is one of its elements; returns the offset below it.
function Smart.Arrange(id, y)
    local Stack, S = ns.Stack, Panel.Shared
    if not (Stack and Stack.Enabled() and isMemberId(id)) then
        return y
    end
    if not button then
        button = S.kit().Button(S.frame())
    end
    local members = Stack.Cfg().members
    local inColumn = type(members) == "table" and members[id] == true
    y = S.heading("smart", L("Smart Layout", "Smart Layout"), y)
    button:Configure({ width = S.WIDTH - 2 * S.PAD,
        label = inColumn and L("Aus Smart Layout lösen", "Detach from Smart Layout")
            or L("In Smart Layout aufnehmen", "Add to Smart Layout"),
        run = function()
            if inColumn then
                Stack.Detach(id)
            else
                Stack.Adopt(id)
            end
            -- the tiles, the hint of the toolbar and the bar show the new state at once
            View.Refresh()
            if Editor.Toolbar then
                Editor.Toolbar.Refresh()
            end
            Panel.Refresh()
        end })
    button.frame:ClearAllPoints()
    button.frame:SetPoint("TOPLEFT", S.frame(), "TOPLEFT", S.PAD, -y)
    button.frame:Show()
    return y + S.ROW_H + S.GAP
end

-- The built parts for the tests (nil before the first use).
function Smart.Parts()
    return button and { button = button } or nil
end
