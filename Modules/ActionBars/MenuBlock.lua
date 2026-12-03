local ADDON, ns = ...

local E, DB, L, AB, Layout = ns.E, ns.DB, ns.L, ns.AB, ns.Layout

-- Micro menu and bag bar as one block (modules.actionbars.menuBlock): the micro menu stands right-aligned above the bag
-- bar (the place and scale of the bag bar decide the block), the line with money and ammunition above the micro menu, and
-- the narrower row spreads its buttons to the width of the wider one. Only while both are own bars, both horizontal and
-- neither is hidden in the layout. Like the smart column it never writes a layout: the micro menu gets an automatic state
-- (Layout.RegisterAuto), switched off everything stands where the layout puts it. In the smart column
-- (smart.members.menuBlock, Layout/Stack.lua) the column places both rows; the block then arranges them the same way, the
-- narrower row spread to the width the column asks for (Stack.PairTarget).
local Block = {}
AB.MenuBlock = Block

local GAP = 4 -- between the rows
local EPS = 1e-6
-- What the client measures on a button (GetWidth, GetHeight) differs by rounding noise with every scale and place of the
-- holder. Below this (as in Layout/Systems.lua) a report is the size that is already known: taken as new, it arranged the
-- other row and planned the column again, which changed the scale by a hair, and the next measurement differed again.
local SAME = 0.05
local KEY = "zui_ab_menublock"
local natural = {} -- key -> the width of the row with its own spacing, reported by its arrangement
local rowHeight = {} -- key -> the height of the tallest button of the row
local lineWidth -- the width of the line with money and ammunition (nil without one)
local state = {}

function Block.On()
    local db = DB.profile and DB.profile.modules and DB.profile.modules.actionbars
    return type(db) == "table" and db.menuBlock == true
end

local function stack()
    return ns.Stack
end

-- True while both rows can form the block: own bars, both horizontal, neither hidden in the layout.
function Block.Eligible()
    local menu, bags = AB.extras.micromenu, AB.extras.bagbar
    if not (menu and bags and menu.active and bags.active and menu.holder and bags.holder) then
        return false
    end
    local mc, bc = AB.Cfg("micromenu"), AB.Cfg("bagbar")
    return mc ~= nil and bc ~= nil and mc.orientation ~= "vertical" and bc.orientation ~= "vertical"
        and not Layout.IsHidden("micromenu") and not Layout.IsHidden("bagbar")
end

-- The reason the rows cannot form the block, or nil (for the row of the smart layout page).
function Block.Reason()
    if Block.Eligible() then
        return nil
    end
    if Layout.IsHidden("micromenu") or Layout.IsHidden("bagbar") then
        return L("Mikromenü oder Taschenleiste ist im Layout ausgeblendet.", "The micro menu or the bag bar is hidden in the layout.")
    end
    return L("Mikromenü und Taschenleiste müssen eingeschaltet und waagerecht sein.",
        "The micro menu and the bag bar must be switched on and horizontal.")
end

-- True while the block is in force: its own switch, or the smart column that placed the pair in its last plan (the last
-- plan only: this is asked while the rows are arranged, never a new plan).
function Block.Active()
    local S = stack()
    if not (Block.On() or (S and S.PairPlaced())) then
        return false
    end
    return Block.Eligible()
end

-- What the rows reported: natural width and button height per row, the width of the line (nil until reported).
function Block.Natural(key)
    return natural[key]
end

function Block.RowHeight(key)
    return rowHeight[key]
end

function Block.LineWidth()
    return lineWidth
end

local function relayoutOf(key)
    local el = AB.extras[key]
    if el and el.active and el.relayout then
        el.relayout()
    end
end

-- Both rows arranged again (the second pass of the micro menu takes the width the bag bar just reported), and the micro
-- menu placed again. Out of combat.
local function refresh()
    relayoutOf("micromenu")
    relayoutOf("bagbar")
    relayoutOf("micromenu")
    Layout.ApplyItems({ "bagbar", "micromenu" })
end

function Block.Refresh()
    AB.Defer(KEY, refresh)
end

-- An arrangement reports the width its row has with its own spacing, the height of its tallest button and (the bag bar)
-- the width of its line; a new width arranges the other row again, and the smart column plans again when it holds the pair.
-- Returns the width that counts: the known one while the report differs from it by measuring noise only (SAME).
function Block.Report(key, width, height, line)
    local S0 = stack()
    if S0 and S0.Invalidate then
        S0.Invalidate() -- the plan of the column reads the row height and the width of the line
    end
    if type(height) == "number" and not (rowHeight[key] ~= nil and math.abs(rowHeight[key] - height) < SAME) then
        rowHeight[key] = height
    end
    if key == "bagbar" then
        lineWidth = line
    end
    if natural[key] ~= nil and math.abs(natural[key] - width) < SAME then
        return natural[key]
    end
    natural[key] = width
    local S = stack()
    if S and S.PairChosen() then
        S.Refresh()
    end
    if Block.Active() then
        local other = key == "micromenu" and "bagbar" or "micromenu"
        E.NextFrame(KEY .. "_" .. other, function()
            E.AfterCombat(KEY .. "_" .. other, function()
                relayoutOf(other)
                Layout.ApplyItems({ "micromenu" })
            end)
        end)
    end
    return width
end

-- The extra width per gap with which a row of `count` buttons and natural width `width` is as wide as the block; 0 when
-- there is no block, the row is the wider one or it has one button.
function Block.Spread(count, width)
    if count < 2 or not Block.Active() then
        return 0
    end
    local S = stack()
    local target = math.max(natural.micromenu or 0, natural.bagbar or 0, S and S.PairTarget() or 0)
    if target <= width + EPS then
        return 0
    end
    return (target - width) / (count - 1)
end

-- The gap before button k + 1 (k = 1 ... count - 1) of a spread row: the spacing plus whole pixels, so that the sums of
-- the gaps land on the pixel grid and the row ends exactly at the width of the block. A sum that falls right on half a pixel
-- (an odd difference of the widths) is rounded the same way every time: without the small push, a width the client measures
-- a hair different from one layout to the next can make the buttons left of the backpack jump by a pixel.
local NOISE = 1e-4

local function gridSum(v)
    if v <= 0 then
        return 0
    end
    return ns.Pixel.snap(v + NOISE)
end

function Block.Gap(gap, extra, k)
    if extra == 0 then
        return gap
    end
    return gap + gridSum(k * extra) - gridSum((k - 1) * extra)
end

-- The room the micro menu keeps above its buttons for the line of the bag bar (0 without the block or without a line).
function Block.LineTop()
    if not Block.Active() then
        return 0
    end
    local bc = AB.Cfg("bagbar")
    if bc and (bc.money == true or bc.ammo == true) then
        return AB.BAG_LINE_TOP or 0
    end
    return 0
end

-- Automatic place of the micro menu: right-aligned a gap above the bag bar, with its scale.
function Block.StateOf(id, env, ov)
    if id ~= "micromenu" or not Block.Active() then
        return nil
    end
    local item = Layout.Item("micromenu")
    if not item then
        return nil
    end
    local l, b, ew, eh, _, _, _, _, scale = Layout.Rect("bagbar", env, ov)
    if not l then
        return nil
    end
    local point, anchor, x, y, w, h, own = Layout.Get("micromenu")
    local _
    _, _, _, _, _, _, state.w, state.h = Layout.Resolve(item, point, anchor, x, y, w, h, own, env)
    state.anchor, state.point = "screen", "BOTTOMRIGHT"
    state.x, state.y, state.scale = l + ew - env.W, b + eh + GAP, scale
    return state
end

local peers = { "micromenu" }
local none = {}

function Block.Peers(id)
    if id == "bagbar" and Block.Active() then
        return peers
    end
    return none
end

Layout.RegisterAuto("menublock", Block)

-- The layout changed (an element hidden, another layout): the block may start or end.
E.On("ZUI_LAYOUT_CHANGED", function()
    if Block.On() then
        Block.Refresh()
    end
end, "menublock")
