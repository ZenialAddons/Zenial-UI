local ADDON, ns = ...

local C, E, UF = ns.C, ns.E, ns.UF
local GF = ns.GroupFrames

local pcall, type = pcall, type

-- Missing buffs of a group member (setting missingBuffs, off by default): a small icon in the bottom right corner for each
-- buff the player can cast and the member does not carry. The families come from ns.BuffData (the shared data file): the
-- group entries of the player's class and the paladin's blessings. A family is covered by an aura of any rank of any of its
-- chains or by its group version (`also`), cast by whoever, found by spell ID. The player can cast a family when the client
-- knows one of its spells.
-- Nothing is judged unless the auras are readable: only out of combat and only while C_Secrets.ShouldAurasBeSecret() reads
-- false (without that function: out of combat). Every doubt (an unreadable value, an error, a unit that is offline, dead, out
-- of sight or not friendly) shows no icon. Checks come in batches: a short delay after UNIT_AURA, a roster change, the end of
-- combat or a change of the spell book, never a clock. The icons are plain textures: they stay out of combat's way, and they
-- go away when combat starts.

local DELAY = 0.4
local MAX_AURAS = 64
local ICON_GAP = 2
-- families that count besides the class entries of the group buffs
local EXTRA = { pala_blessing = true }

-- The families the player can cast ----------------------------------------------------------------------------------------

local families -- { { set = { [spellId] = true }, icon = spellId }, ... } in the order of ns.BuffData, nil: to be built again

local function known(id)
    local book = C_SpellBook
    if type(book) == "table" and type(book.IsSpellKnown) == "function" then
        return book.IsSpellKnown(id) == true
    end
    if type(IsSpellKnown) == "function" then
        return IsSpellKnown(id) == true
    end
    return false
end

local function isKnown(id)
    local ok, value = pcall(known, id)
    return ok and value == true
end

local function playerClass()
    if type(UnitClass) ~= "function" then
        return nil
    end
    local ok, _, token = pcall(UnitClass, "player")
    token = ok and C.plain(token) or nil
    return type(token) == "string" and token or nil
end

local function buildFamilies()
    local list = {}
    local data = ns.BuffData
    local entries = data and data.classes and data.classes[playerClass()]
    if type(entries) ~= "table" then
        return list
    end
    for i = 1, #entries do
        local entry = entries[i]
        -- only the default reminders: situational group buffs (shadow protection) would mark everyone
        if ((entry.group == true and entry.def == true) or EXTRA[entry.key]) and type(entry.ranks) == "table" then
            local set, icon, castable = {}, nil, false
            for c = 1, #entry.ranks do
                local chain, best = entry.ranks[c], nil
                for r = 1, #chain do
                    set[chain[r]] = true
                    if isKnown(chain[r]) then
                        best = chain[r]
                    end
                end
                if best then
                    castable = true
                    icon = icon or best
                end
            end
            local also = entry.also
            if type(also) == "table" then
                for a = 1, #also do
                    set[also[a]] = true
                    if isKnown(also[a]) then
                        castable = true
                        icon = icon or also[a]
                    end
                end
            end
            if castable then
                list[#list + 1] = { set = set, icon = icon }
            end
        end
    end
    return list
end

local function getFamilies()
    if not families then
        families = buildFamilies()
    end
    return families
end

-- The state of the world --------------------------------------------------------------------------------------------------

local function fighting()
    return C.inCombat() or C.fighting()
end

-- Are the auras readable now? Only a readable false counts.
local function aurasReadable()
    if fighting() then
        return false
    end
    local secrets = C_Secrets
    if type(secrets) == "table" and type(secrets.ShouldAurasBeSecret) == "function" then
        local ok, value = pcall(secrets.ShouldAurasBeSecret)
        return ok and not C.secret(value) and value == false
    end
    return true
end

-- A yes/no question about a unit: true or false for a readable answer, false for an error or a secret, nil when the client
-- has no such function (no judgement).
local function ask(name, a, b)
    local fn = _G[name]
    if type(fn) ~= "function" then
        return nil
    end
    local ok, value = pcall(fn, a, b)
    if not ok or C.secret(value) then
        return false
    end
    return value == true
end

local function judgeable(unit)
    if ask("UnitExists", unit) ~= true then
        return false
    end
    -- offline, dead, out of sight, or a unit the player cannot help (mind controlled, other faction): no judgement
    if ask("UnitIsConnected", unit) == false or ask("UnitIsDeadOrGhost", unit) ~= false then
        return false
    end
    if ask("UnitIsVisible", unit) == false or ask("UnitCanAssist", "player", unit) == false then
        return false
    end
    return true
end

-- Fills `set` with the spell IDs of the helpful auras of the unit; false when anything about them is not plain.
local function readAuras(unit, set)
    local api = C_UnitAuras
    if type(api) ~= "table" or type(api.GetAuraDataByIndex) ~= "function" then
        return false
    end
    for i = 1, MAX_AURAS do
        local ok, aura = pcall(api.GetAuraDataByIndex, unit, i, "HELPFUL")
        if not ok or C.secret(aura) then
            return false
        end
        if aura == nil then
            return true
        end
        if type(aura) ~= "table" then
            return false
        end
        local id = aura.spellId
        if C.secret(id) or type(id) ~= "number" then
            return false
        end
        set[id] = true
    end
    return true
end

local function textureOf(id)
    local fn = type(C_Spell) == "table" and C_Spell.GetSpellTexture or GetSpellTexture
    if type(fn) ~= "function" then
        return nil
    end
    local ok, tex = pcall(fn, id)
    if ok and not C.secret(tex) and tex ~= nil then
        return tex
    end
    return nil
end

-- The icons ---------------------------------------------------------------------------------------------------------------

local function size(frame)
    return math.min(14, math.max(9, math.floor(frame.zuiH * 0.34)))
end

-- Room for a second icon: a wide frame only.
local function capacity(frame)
    return frame.zuiW >= 100 and 2 or 1
end

local function iconAt(frame, n)
    local icons = frame.zuiMiss
    if not icons then
        icons = {}
        frame.zuiMiss = icons
    end
    local tex = icons[n]
    if not tex then
        tex = UF.TextLayer(frame):CreateTexture(nil, "OVERLAY", nil, 3)
        tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        tex:Hide()
        icons[n] = tex
    end
    return tex
end

-- The bottom right corner, inward past what the settings already put there.
local function place(frame)
    local icons = frame.zuiMiss
    if not icons then
        return
    end
    local s = size(frame)
    GF.IconSlots(frame)
    local reach = GF.CornerReach(frame, "bottomright")
    local x = reach > 0 and reach + ICON_GAP or 3
    local powerH = frame.zuiGeo and frame.zuiGeo.powerH or 0
    for n = 1, #icons do
        local tex = icons[n]
        tex:ClearAllPoints()
        tex:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -(x + (n - 1) * (s + ICON_GAP)), 3 + (powerH > 0 and powerH + 1 or 0))
        tex:SetSize(s, s)
    end
end

local function hideIcons(frame)
    local icons = frame.zuiMiss
    if icons then
        for n = 1, #icons do
            icons[n]:Hide()
        end
    end
    frame.zuiMissShown = 0
end

-- Judging ------------------------------------------------------------------------------------------------------------------

local function judge(frame)
    frame.zuiMissPending = false
    if frame.zuiGS.missingBuffs ~= true or frame.zuiPreview or frame.unit == nil
        or not aurasReadable() or not judgeable(frame.unit) then
        hideIcons(frame)
        return
    end
    local list = getFamilies()
    local have = frame.zuiMissSet
    if not have then
        have = {}
        frame.zuiMissSet = have
    end
    for k in pairs(have) do
        have[k] = nil
    end
    if #list == 0 or not readAuras(frame.unit, have) then
        hideIcons(frame)
        return
    end
    local shown, room = 0, capacity(frame)
    for i = 1, #list do
        local fam = list[i]
        local covered = false
        for id in pairs(fam.set) do
            if have[id] then
                covered = true
                break
            end
        end
        if not covered and shown < room then
            local tex = textureOf(fam.icon)
            if tex then
                shown = shown + 1
                local icon = iconAt(frame, shown)
                icon:SetTexture(tex)
                icon:Show()
            end
        end
    end
    local icons = frame.zuiMiss
    for n = shown + 1, icons and #icons or 0 do
        icons[n]:Hide()
    end
    frame.zuiMissShown = shown
    if shown > 0 then
        place(frame)
    end
end

-- One check per frame, a short moment after the first trigger; none in combat.
local function schedule(frame)
    if frame.zuiMissPending or frame.zuiGS.missingBuffs ~= true or fighting() then
        return
    end
    frame.zuiMissPending = true
    local run = frame.zuiMissRun
    if not run then
        run = function()
            local ok, err = pcall(judge, frame)
            if not ok then
                GF.report(err)
            end
        end
        frame.zuiMissRun = run
    end
    if type(C_Timer) == "table" and type(C_Timer.After) == "function" then
        C_Timer.After(DELAY, run)
    else
        E.NextFrame(frame.zuiMissKey, run)
    end
end

UF.Element("groupmissing", {
    events = { "UNIT_AURA", "UNIT_CONNECTION" },
    globalEvents = { "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "SPELLS_CHANGED" },

    Enabled = function(frame)
        return frame.zuiGS.missingBuffs == true
    end,

    Update = function(frame)
        schedule(frame)
    end,

    on = {
        -- combat starts: the icons go, nothing is judged until it ends
        PLAYER_REGEN_DISABLED = function(frame)
            hideIcons(frame)
        end,
        -- the spell book changed: the families are built again
        SPELLS_CHANGED = function(frame)
            families = nil
            schedule(frame)
        end,
    },

    Create = function(frame)
        frame.zuiMissKey = "zui_gf_miss_" .. frame.zuiKey
        frame.zuiMissShown = 0
    end,

    Style = function(frame)
        families = nil
        if frame.zuiGS.missingBuffs ~= true then
            hideIcons(frame)
        end
    end,

    Layout = function(frame)
        place(frame)
    end,

    Retarget = function(frame)
        hideIcons(frame)
    end,

    Preview = function(frame)
        hideIcons(frame)
    end,
})
