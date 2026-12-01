local ADDON, ns = ...

local Schema, Controls = ns.Schema, ns.Controls
local Config = ns.Config

-- "Copy to others": the settings of the shown sub page go to the pages of alike elements (Schema.CopySiblings). The logic is
-- a plain function over the schema rows; the dialog and the link live further down.

local function copyValue(value)
    if type(value) ~= "table" then
        return value
    end
    local out = {}
    for k, v in pairs(value) do
        out[k] = copyValue(v)
    end
    return out
end

-- The value for the row of the target: a number inside its range, a choice only when the target row knows it.
local function fit(to, value)
    if to.type == "slider" then
        if type(value) ~= "number" then
            return nil
        end
        return math.max(to.min, math.min(to.max, value))
    end
    if to.type == "select" then
        local values = Controls.Values(to)
        for i = 1, #values do
            local entry = values[i]
            if entry == value or (type(entry) == "table" and entry[1] == value) then
                return value
            end
        end
        return nil
    end
    return value
end

-- Writes the settings of `fromId` to every page of `toIds`. Returns written, skipped; false, "combat" in combat (nothing is
-- written). With a chosen role or situation the values become adjustments, else they go into the profile (Controls.Write).
function Config.CopyPage(fromId, toIds)
    if ns.C.inCombat() then
        return false, "combat"
    end
    local written, skipped = 0, 0
    for t = 1, #(toIds or {}) do
        local pairsList = Schema.CopyPairs(fromId, toIds[t])
        for i = 1, #pairsList do
            local from, to = pairsList[i].from, pairsList[i].to
            local value = fit(to, copyValue(Controls.Value(from.path)))
            if value == nil then
                skipped = skipped + 1
            elseif not Controls.Same(value, Controls.Value(to.path)) then
                if Controls.lane and not Controls.CanAdjust(to) then
                    skipped = skipped + 1
                else
                    Controls.Write(to, value)
                    written = written + 1
                end
            end
        end
    end
    return written, skipped
end
