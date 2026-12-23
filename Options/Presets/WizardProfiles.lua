local ADDON, ns = ...

local E, DB, L, Setup = ns.E, ns.DB, ns.L, ns.Setup
local Kit, Cards = ns.Config.Kit, ns.SetupCards

-- The start page of the setup assistant for a character that is not set up while another one is: use one of its
-- profiles and start the interface in one click. Nothing of Presets.Apply runs; the profile brings its own settings.

local TOP, GAP = 64, 6
local NOTE_H = 28 -- the room of the note under the rows

-- Uses the profile for this character, marks the setup done and starts the modules (they wait for the end of combat
-- themselves).
function Setup.UseProfile(name)
    local ok, err = DB.SetProfile(name)
    if not ok then
        ns.Print(err)
        return false
    end
    local combat = ns.C.inCombat()
    DB.Char().setupDone = true
    ns.Modules.EnableAll()
    E.Fire("ZUI_SETUP_DONE") -- closes the assistant and drops the pending choice
    Setup.choice = nil
    Setup.Close()
    ns.Print(string.format(L("Das Profil „%s“ gilt jetzt für diesen Charakter. Die Oberfläche ist aktiviert.",
        "The profile “%s” now applies to this character. The interface is now active."), name))
    if combat then
        Setup.CombatHint()
    end
    return true
end

function Setup.StartPage(parent)
    Cards.Heading(parent, L("Vorhandenes Profil verwenden", "Use an existing profile"),
        L("Du hast ZENIAL UI schon auf einem anderen Charakter eingerichtet.",
            "You have already set up ZENIAL UI on another character."))
    local page = { frame = parent, rows = {} }
    local note = Cards.Line(parent, 0, 0, nil, "body", "body", "muted")
    note:SetPoint("TOPRIGHT", parent, "TOPRIGHT", 0, 0)
    note:SetText(L("Weitere Profile wählst du nach der Einrichtung auf der Seite „Profile“.",
        "You can pick further profiles on the Profiles page after setup."))
    note:Hide()
    -- the rows stand at their own height (Kit.ListRow: a long sub line or a narrow window makes a row taller); as many as
    -- fit below the heading, and when not every profile fits, the note says where the others are
    function page:Refresh()
        local names = DB.SetUpProfiles()
        local width = math.max(1, parent:GetWidth() > 0 and parent:GetWidth() or Setup.CONTENT_W)
        local room = Setup.CONTENT_H - TOP
        local y = TOP
        local shown = 0
        for i = 1, math.max(#names, #self.rows) do
            local row = self.rows[i]
            local name = names[i]
            local placed = false
            if name then
                if not row then
                    row = Kit.ListRow(parent)
                    self.rows[i] = row
                end
                local h = row:Set({ title = name,
                    sub = string.format(L("Wird von %d Charakter(en) verwendet.", "Used by %d character(s)."), DB.UsedBy(name)),
                    buttons = { { label = L("Verwenden und starten", "Use and start"), primary = i == 1, run = function()
                        Setup.UseProfile(name)
                    end } } }, width) or row.height or Kit.ROW_H
                local reserve = i < #names and NOTE_H or 0
                if y - TOP + h + reserve <= room then
                    row.frame:ClearAllPoints()
                    row.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -y)
                    row.frame:SetPoint("TOPRIGHT", parent, "TOPRIGHT", 0, -y)
                    row.frame:SetHeight(h)
                    row.frame:Show()
                    y = y + h + GAP
                    shown = shown + 1
                    placed = true
                end
            end
            if row and not placed then
                row.frame:Hide()
            end
            if name and not placed then
                -- the rows after one that did not fit stay hidden too: the list keeps its order
                for j = i + 1, #self.rows do
                    self.rows[j].frame:Hide()
                end
                break
            end
        end
        self.shown = shown
        if shown < #names then
            note:ClearAllPoints()
            note:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -(y + 2))
            note:SetPoint("TOPRIGHT", parent, "TOPRIGHT", 0, -(y + 2))
            note:Show()
        else
            note:Hide()
        end
    end
    return page
end
