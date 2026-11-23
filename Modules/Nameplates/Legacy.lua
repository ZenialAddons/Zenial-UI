local ADDON, ns = ...

local C, Pixel, NP = ns.C, ns.Pixel, ns.NP

local type = type
local max, min = math.max, math.min
local px = Pixel.px

-- The design of the look the nameplates always had, as data: the flat settings (NP.M.db) of one plate view go in, a design table
-- in the format of the layout engine (WidgetLayout.lua) comes out. This is the only place that knows the old constants and the
-- old rules (what gives way to what); NP.Style only styles a plate from the plan that is compiled from it.
--   NP.LegacyView(P)    the part of a plate that the layout depends on besides the settings, and a key that is equal for equal views
--   NP.LegacyDesign(v)  the design of that view
--   NP.PlanFor(P)       the compiled plan, built once per settings version and view and shared by all plates with that view
-- What the automatic zones stack is what can only be measured at run time (the aura rows); every place that is known from the
-- settings alone is a number in a fixed placement. The stacking bounds and the visual extent of the old code hold numbers that
-- are not the union of the parts (the symmetric reserve beside a name that is not shortened, side icons that count with an
-- extra bar height at the top): they are pinned on purpose and written as `reserve`.

local LEVEL_W = 28 -- room for the level text left of the name
local NAME_H = 14  -- height reserved for one line of name text (size "normal")
local NAME_OVER = 40 -- how far a name that is not shortened reaches over each side of the bar
local NUM_W = 36   -- room for the number of the DoT forecast
local BADGE = 14   -- the classification badge before the name
-- the name row renderer (NP.PlaceName) needs these two as well
NP.NAME_OVER, NP.BADGE = NAME_OVER, BADGE
-- name sizes: font size key and the height of the line
local NAME_SIZES = { small = { font = "tiny", h = 12 }, normal = { font = "small", h = NAME_H }, large = { font = "label", h = 16 } }
-- width of the health text per format
local HEALTH_W = { percent = 34, current = 38, both = 70, deficit = 42 }
local HEALTH_FORMATS = { none = true, percent = true, current = true, both = true, deficit = true }
local POS_NAME = { above = true, inside = true, below = true }
local POS_HEALTH = { left = true, center = true, right = true }
local POS_RAID = { above = true, left = true, right = true }
local POS_CROWD = { above = true, left = true, right = true }
local COLORS_NAME = { default = true, white = true, class = true, reaction = true }

-- View ---------------------------------------------------------------------------------------------------------------------

-- P.noCast / P.noAuras: the creation of that element failed on this plate (NP.Style sets them), so the plate is laid out as if
-- it had none.
function NP.LegacyView(P)
    local Text = ns.UF and ns.UF.Text
    local dot = NP.DotNumberPlace()
    NP.dotSig = dot or false
    local view = {
        mode = P.mode, hostile = P.hostile == true, detail = P.detail,
        text = Text ~= nil and Text.available == true,
        cast = NP.CastAvailable() and not P.noCast,
        auras = NP.AurasAvailable() and not P.noAuras,
        dot = dot or "none", preview = P.preview == true,
    }
    local key = view.mode .. (view.hostile and "|h|" or "|f|") .. view.detail .. (view.text and "|t" or "|-")
        .. (view.cast and "|c" or "|-") .. (view.auras and "|a|" or "|-|") .. view.dot
    return view, key
end

-- Design -------------------------------------------------------------------------------------------------------------------

local NONE = {} -- bounds of a part that adds nothing to the stack, the visual extent or the click area

local function aurasWanted(db, hostile)
    local a = NP.sub(db, "auras")
    if hostile then
        return NP.DebuffMode(db) ~= "off" or a.removable == true or a.important == true or db.pvpAuras == true
    end
    return a.friendlyDispel == true
end

local function zone(name, gap, align, offset)
    return { mode = "zone", zone = name, gap = gap, align = align or "start", offset = offset or 0 }
end

function NP.LegacyDesign(view)
    local db = NP.M.db
    local clamp, pick, sub = NP.clamp, NP.pick, NP.sub
    local bar, hostile, detail = view.mode == "bar", view.hostile, view.detail
    local w = clamp(db.width, 120, 40, 400)
    local h = clamp(db.height, 12, 4, 40)
    local nm, au, cb, target = sub(db, "name"), sub(db, "auras"), sub(db, "castbar"), sub(db, "target")

    -- what is switched on
    local format = pick(HEALTH_FORMATS, db.healthText, "percent")
    local namePos = pick(POS_NAME, nm.position, "above")
    local nameSize = NAME_SIZES[nm.size] or NAME_SIZES.normal
    local nameH = nameSize.h
    local showName = (not bar) or db.showName == true
    local showLevel = bar and detail >= 2 and db.showLevel == true
    local levelRight = db.levelPosition == "right"
    local showHealth = bar and detail >= 2 and format ~= "none" and view.text
    local raidOn = bar and db.raidTarget == true
    local castOn = bar and detail >= 2 and cb.enabled == true and view.cast
    local castTargetOn = castOn and cb.targetName == true
    local aurasOn = bar and detail >= 2 and aurasWanted(db, hostile) and view.auras
    local crowdOn = aurasOn and hostile and db.pvpAuras == true
    local questOn = bar and hostile and detail >= 2 and db.questMark == true
    local classOn = bar and detail >= 2 and db.highlightElite == true
    local outline = bar and target.outline == true
    local arrowOn = bar and target.arrows == true
    local hoverOn = bar and detail >= 2 and db.hoverHighlight == true
    local rowOn = bar and (showName or showLevel)
    local dotNumber = view.dot ~= "none" and view.dot or nil
    local dotPlace = (bar and hostile) and dotNumber or nil

    -- sizes and places chosen by the settings
    local castPos = cb.position == "above" and "above" or "below"
    local castH = clamp(cb.height, 10, 4, 30)
    local targetH = castTargetOn and px(12) or 0
    local auraPos = au.position == "below" and "below" or "above"
    local crowdS = clamp(au.crowdSize, 32, 14, 64)
    local crowdPos = pick(POS_CROWD, au.crowdPosition, "left")
    local raidPos = pick(POS_RAID, db.raidTargetPosition, "above")
    local raidSize = clamp(h * 1.6, 16, 14, 24)
    if type(db.raidTargetSize) == "number" and db.raidTargetSize > 0 then
        raidSize = clamp(db.raidTargetSize, 12, 12, 32)
    end
    local qsize = clamp(NAME_H, 14, 10, 20)
    local arrowSize = clamp(h + 4, 12, 10, 20)
    local arrowsW = arrowOn and (arrowSize + px(3)) or 0
    -- a name that is not shortened reaches over the sides of the bar: everything on the sides starts behind it
    local rowWide = rowOn and namePos ~= "inside" and nm.shorten == false
    local side0 = rowWide and NAME_OVER or 0
    local nameShift = (rowOn and namePos == "above") and (nameH + px(2)) / 2 or 0

    -- how far the sides are taken by the time a part is placed (the zones stack the same way; the quest mark and the number of
    -- the forecast stand behind what is on the right, the raid marker only needs a gap that depends on what is before it)
    local leftEnd, rightEnd = side0 + arrowsW, side0 + arrowsW
    if crowdOn and crowdPos == "left" then
        leftEnd = leftEnd + px(4) + crowdS
    end
    local raidGapL = leftEnd > 0 and px(2) or px(3)
    if raidOn and raidPos == "left" then
        leftEnd = leftEnd + raidGapL + raidSize
    end
    if crowdOn and crowdPos == "right" then
        rightEnd = rightEnd + px(4) + crowdS
    end
    local raidGapR = rightEnd > 0 and px(2) or px(3)
    if raidOn and raidPos == "right" then
        rightEnd = rightEnd + raidGapR + raidSize
    end
    local questNear = rightEnd > side0 + arrowsW and rightEnd + px(2) or side0 + px(2)
    if dotPlace == "above" then
        questNear = max(questNear, px(2) + rightEnd + NUM_W + px(2))
    end

    -- the name row: where the name and the level stand (inside the bar: together with the health text); the name row of a
    -- plate that has the name below the bar stands below the cast bar when that is below as well
    local rowY
    if rowOn and namePos == "above" then
        rowY = px(2)
    elseif rowOn and namePos == "below" then
        rowY = ((castOn and castPos == "below") and (px(3) + castH + targetH) or 0) + px(2)
    end
    local pad = px(3)
    local healthPos = pick(POS_HEALTH, db.healthTextPosition, "center")
    if rowOn and namePos == "inside" then
        healthPos = "right" -- the name takes the left, the health text goes right
    end
    local healthW = HEALTH_W[format] or HEALTH_W.percent
    local bandR = w - ((dotPlace == "inside") and (NUM_W + pad) or 0)
    local rowX0, rowX1, rowBadge = 0, w, BADGE
    local levelPoint, levelRel, levelX, levelY
    if rowOn and namePos == "inside" then
        -- from the left: level (or not), name; from the right: number of the forecast, health text, level (or not). The health
        -- text gives way when the bar is too narrow for all of it, the name keeps what is left
        rowBadge = min(BADGE, max(h - 2, 8))
        local right = bandR - pad
        rowX0 = pad
        if not levelRight then
            levelPoint, levelRel, levelX, levelY = "LEFT", "LEFT", pad, 0
            rowX0 = pad + LEVEL_W
        end
        local tail = levelRight and (LEVEL_W + px(2)) or 0
        if showHealth then
            healthW = max(1, min(healthW, right - rowX0 - tail - px(3)))
            right = right - healthW - px(2)
        end
        if levelRight then
            levelPoint, levelRel, levelX, levelY = "RIGHT", "RIGHT", -(w - right), 0
            right = right - LEVEL_W - px(2)
        end
        rowX1 = max(right, rowX0 + 1)
    else
        if showLevel then
            if levelRight then
                rowX1 = w - LEVEL_W
            else
                rowX0 = LEVEL_W
            end
        end
        local y = rowY or px(2)
        if rowOn and namePos == "below" then
            levelPoint, levelRel, levelX, levelY = levelRight and "TOPRIGHT" or "TOPLEFT",
                levelRight and "BOTTOMRIGHT" or "BOTTOMLEFT", 0, -y
        else
            levelPoint, levelRel, levelX, levelY = levelRight and "BOTTOMRIGHT" or "BOTTOMLEFT",
                levelRight and "TOPRIGHT" or "TOPLEFT", 0, y
        end
    end

    local widgets = {}
    local function add(inst)
        inst.visible = true
        widgets[#widgets + 1] = inst
    end

    add({ id = "health", kind = "health", enabled = bar, width = w, height = h, bounds = NONE,
        placement = { mode = "fixed" }, point = "BOTTOMLEFT", relativePoint = "BOTTOMLEFT", x = 0, y = 0 })

    -- name
    local nameOptions = { row = rowOn and namePos or "none", x0 = rowX0, x1 = rowX1, badge = rowBadge, wide = rowWide == true,
        show = showName, font = bar and nameSize.font or "body", colorMode = bar and pick(COLORS_NAME, nm.color, "default") or "default" }
    if not bar then
        -- a name plate: the name is wider than the frame and stands in its middle
        add({ id = "name", kind = "name", enabled = true, width = w + 60, height = nameH, bounds = NONE,
            reserve = { hit = { l = 30, r = 30 } }, placement = { mode = "fixed" }, point = "CENTER",
            relativePoint = "CENTER", x = 0, y = 0, options = nameOptions })
    elseif namePos == "inside" then
        add({ id = "name", kind = "name", enabled = rowOn, width = max(rowX1 - rowX0, 1), height = nameH, bounds = NONE,
            reserve = { stack = { l = side0, r = side0 }, visual = { l = side0, r = side0 } }, placement = { mode = "fixed" },
            point = "LEFT", relativePoint = "LEFT", x = rowX0, y = 0, options = nameOptions })
    else
        local above = namePos == "above"
        add({ id = "name", kind = "name", enabled = rowOn, width = w, height = nameH,
            priority = above and 0 or 10, placement = zone(above and "above" or "below", above and 0 or px(2)),
            bounds = { stack = "y", visual = "y", hit = showName and "y" or nil },
            reserve = { stack = { l = side0, r = side0 }, visual = { l = side0, r = side0 } }, options = nameOptions })
    end

    -- level and health text
    add({ id = "level", kind = "level", enabled = showLevel, width = LEVEL_W, height = nameH, bounds = NONE,
        placement = { mode = "fixed" }, point = levelPoint, relativePoint = levelRel, x = levelX, y = levelY,
        options = { right = levelRight, justify = levelPoint:find("RIGHT") and "RIGHT" or "LEFT" } })
    -- (the band beside a number inside a narrow bar can be nothing: the text gives way, it never gets a negative width)
    local hPoint, hX, hW, hJustify = "CENTER", (bandR - w) / 2, max(1, bandR), "CENTER"
    if healthPos == "left" then
        hPoint, hX, hW, hJustify = "LEFT", pad, healthW, "LEFT"
    elseif healthPos == "right" then
        hPoint, hX, hW, hJustify = "RIGHT", -(w - bandR + pad), healthW, "RIGHT"
    end
    add({ id = "healthText", kind = "healthText", enabled = showHealth == true, width = hW, height = h, bounds = NONE,
        placement = { mode = "fixed" }, point = hPoint, relativePoint = hPoint, x = hX, y = 0,
        options = { format = format, justify = hJustify } })

    add({ id = "classification", kind = "classification", enabled = classOn, width = w, height = h, bounds = NONE,
        placement = { mode = "fixed" }, point = "BOTTOMLEFT", relativePoint = "BOTTOMLEFT", x = 0, y = 0 })

    -- the highlight around the bar and the arrows beside it; the frame is shown while either of them is on
    local o = px(1)
    add({ id = "targetHighlight", kind = "targetHighlight", enabled = outline or arrowOn, width = w + 2 * o,
        height = h + 2 * o, bounds = NONE, placement = { mode = "fixed" }, point = "BOTTOMLEFT",
        relativePoint = "BOTTOMLEFT", x = -o, y = -o, options = { outline = outline } })
    local arrowBounds = arrowOn and { visual = "x" } or NONE
    add({ id = "arrowLeft", kind = "targetArrows", enabled = outline or arrowOn, width = arrowSize, height = arrowSize,
        bounds = arrowBounds, reserve = arrowOn and { visual = { l = side0 + arrowsW } } or nil,
        placement = { mode = "fixed" }, point = "RIGHT", relativePoint = "LEFT", x = -px(3), y = 0,
        options = { side = "left", show = arrowOn } })
    add({ id = "arrowRight", kind = "targetArrows", enabled = outline or arrowOn, width = arrowSize, height = arrowSize,
        bounds = arrowBounds, reserve = arrowOn and { visual = { r = side0 + arrowsW } } or nil,
        placement = { mode = "fixed" }, point = "LEFT", relativePoint = "RIGHT", x = px(3), y = 0,
        options = { side = "right", show = arrowOn } })
    add({ id = "hoverHighlight", kind = "hoverHighlight", enabled = hoverOn, width = w + 2 * o, height = h + 2 * o,
        bounds = NONE, placement = { mode = "fixed" }, point = "BOTTOMLEFT", relativePoint = "BOTTOMLEFT", x = -o, y = -o })

    -- cast bar with its target line, aura rows
    add({ id = "castbar", kind = "castbar", enabled = castOn, width = w, height = castH + targetH,
        priority = castPos == "above" and 10 or 0, placement = zone(castPos, castPos == "above" and px(2) or px(3)),
        bounds = { stack = "y", visual = "y" }, options = { target = castTargetOn, large = cb.large == true } })
    add({ id = "auras", kind = "auras", enabled = aurasOn, width = w, priority = 20,
        placement = zone(auraPos, auraPos == "above" and 0 or px(2)), bounds = { stack = "y", visual = "y" } })

    -- crowd control icon: above the bar it stacks with the rows, on the sides it is centred on the name and the bar
    if hostile and db.pvpAuras == true then
        local inst = { id = "crowdControl", kind = "crowdControl", enabled = crowdOn == true, width = crowdS, height = crowdS }
        if not crowdOn then
            -- the slot of the aura display keeps the place it would have beside the bar (the spec holds it)
            inst.bounds, inst.placement = NONE, { mode = "fixed" }
            if crowdPos == "left" then
                inst.point, inst.relativePoint, inst.x, inst.y = "RIGHT", "LEFT", -px(4), nameShift
            elseif crowdPos == "right" then
                inst.point, inst.relativePoint, inst.x, inst.y = "LEFT", "RIGHT", px(4), nameShift
            else
                inst.point, inst.relativePoint, inst.x, inst.y = "BOTTOM", "TOP", 0, 0
            end
        elseif crowdPos == "above" then
            inst.priority, inst.placement, inst.bounds = 30, zone("above", px(2), "center"), { stack = "y", visual = "y" }
        else
            local reach = h / 2 + nameShift + crowdS / 2
            inst.priority, inst.placement = 0, zone(crowdPos, px(4), "center", nameShift)
            inst.bounds, inst.reserve = { stack = "y", visual = "xy" }, { stack = { t = reach }, visual = { t = reach } }
        end
        add(inst)
    end

    -- raid marker (outermost on the sides); one that is off is not in the stack: it stands where its zone starts
    do
        local inst = { id = "raidMarker", kind = "raidMarker", enabled = raidOn, width = raidSize, height = raidSize }
        if not raidOn then
            local start = raidPos == "above" and px(2) or side0 + arrowsW
            inst.bounds, inst.placement = NONE, { mode = "fixed" }
            if raidPos == "above" then
                inst.point, inst.relativePoint, inst.x, inst.y = "BOTTOM", "TOP", 0, start + px(2)
            elseif raidPos == "left" then
                inst.point, inst.relativePoint, inst.x, inst.y = "RIGHT", "LEFT", -(start + raidGapL), 0
            else
                inst.point, inst.relativePoint, inst.x, inst.y = "LEFT", "RIGHT", start + raidGapR, 0
            end
        elseif raidPos == "above" then
            inst.priority, inst.placement, inst.bounds = 40, zone("above", px(2), "center"), { stack = "y", visual = "y" }
        else
            local reach = h / 2 + raidSize / 2
            inst.priority = 10
            inst.placement = zone(raidPos, raidPos == "left" and raidGapL or raidGapR, "center")
            inst.bounds, inst.reserve = { stack = "y", visual = "xy" }, { stack = { t = reach }, visual = { t = reach } }
        end
        add(inst)
    end

    -- quest mark: right of the bar at the height of the name, behind what stands on the right
    local reach = h + px(2) + qsize
    add({ id = "questMark", kind = "questMark", enabled = questOn, width = qsize, height = qsize,
        bounds = { stack = "y", visual = "xy" }, reserve = { stack = { t = reach }, visual = { t = reach } },
        placement = { mode = "fixed" }, point = "BOTTOMLEFT", relativePoint = "TOPRIGHT", x = questNear, y = px(2) })

    -- the forecast of the DoTs stands behind everything on the right: it takes no room itself, its place is the end of the zone
    add({ id = "dotForecast", kind = "dotForecast", enabled = true, width = (dotPlace == "right" or dotPlace == "above")
        and (px(2) + NUM_W + 24) or 0, height = h, priority = 100, placement = zone("right", 0), bounds = { visual = "x" },
        options = { place = dotPlace or "none" } })

    return { id = "legacy", name = "Legacy", revision = 1, schemaVersion = 1,
        zones = { above = { start = px(2) }, below = { start = 0 }, left = { start = side0 + arrowsW },
            right = { start = side0 + arrowsW } },
        widgets = widgets }
end

-- Plan ---------------------------------------------------------------------------------------------------------------------

local cache, cacheVersion = {}, nil

-- The compiled plan of a plate's view and the set of kinds it holds (the others are released on every plate that is styled). The
-- design is the one the profile's design book names for the view (DesignBook.lua), else the legacy design. A plan is immutable and
-- shared: the cache key holds the view and the id and revision of a stored design, and a settings change (NP.version, which every
-- write to the book causes) empties the cache. The example plate of the settings page always compiles afresh: its page may show
-- settings of a module that is off.
-- nil and a text when the legacy design does not compile: that is a mistake of the code, it is logged once. A stored design that
-- does not compile never gets here: it is passed over for legacy and logged by the book.
function NP.PlanFor(P)
    local view, key = NP.LegacyView(P)
    if cacheVersion ~= NP.version then
        cacheVersion = NP.version
        for k in pairs(cache) do
            cache[k] = nil
        end
    end
    local stored = NP.ResolveStored(view)
    if stored then
        key = key .. "|" .. stored.design.id .. "@" .. stored.design.revision
    end
    local entry = (not view.preview) and cache[key] or nil
    if entry then
        return entry.plan, entry.kinds
    end
    if stored then
        entry = { plan = stored.plan, kinds = stored.kinds }
        cache[key] = entry
        return entry.plan, entry.kinds
    end
    local plan, errors = NP.Layout.Compile(NP.LegacyDesign(view))
    if not plan then
        local first = errors and errors[1]
        local text = "the legacy design does not compile: " .. (first and (tostring(first.code) .. " " .. tostring(first.widget)
            .. " " .. tostring(first.field)) or "?")
        if not NP.legacyLogged then
            NP.legacyLogged = true
            C.LogFailure("plates.legacy", text)
        end
        return nil, text
    end
    local kinds = {}
    for _, inst in ipairs(plan.widgets) do
        kinds[inst.kind] = true
    end
    if not view.preview then
        cache[key] = { plan = plan, kinds = kinds }
    end
    return plan, kinds
end
