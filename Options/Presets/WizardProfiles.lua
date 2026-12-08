local ADDON, ns = ...

local E, DB, L, Setup = ns.E, ns.DB, ns.L, ns.Setup
local Kit, Cards = ns.Config.Kit, ns.SetupCards

-- The start page of the setup assistant for a character that is not set up while another one is: use one of its
-- profiles and start the interface in one click. Nothing of Presets.Apply runs; the profile brings its own settings.

local TOP, GAP = 64, 6
-- the rows that fit below the heading (the content area is HEIGHT - 64 - 60 - 20 high); a longer list shows a note in the last row instead
local MAX_ROWS = math.floor((Setup.HEIGHT - 144 - TOP) / (Kit.ROW_H + GAP))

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
    function page:Refresh()
        local names = DB.SetUpProfiles()
        -- more profiles than rows: the last row makes room for the note, so no profile is silently missing
        local shown = #names > MAX_ROWS and MAX_ROWS - 1 or MAX_ROWS
        if #names > shown then
            note:ClearAllPoints()
            note:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -(TOP + shown * (Kit.ROW_H + GAP) + 8))
            note:SetPoint("TOPRIGHT", parent, "TOPRIGHT", 0, -(TOP + shown * (Kit.ROW_H + GAP) + 8))
            note:Show()
        else
            note:Hide()
        end
        for i = 1, math.max(#names, #self.rows) do
            local row = self.rows[i]
            local name = i <= shown and names[i]
            if name then
                if not row then
                    row = Kit.ListRow(parent)
                    row.frame:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -(TOP + (i - 1) * (Kit.ROW_H + GAP)))
                    row.frame:SetPoint("TOPRIGHT", parent, "TOPRIGHT", 0, -(TOP + (i - 1) * (Kit.ROW_H + GAP)))
                    row.frame:SetHeight(Kit.ROW_H)
                    self.rows[i] = row
                end
                row.frame:Show()
                row:Set({ title = name,
                    sub = string.format(L("Wird von %d Charakter(en) verwendet.", "Used by %d character(s)."), DB.UsedBy(name)),
                    buttons = { { label = L("Verwenden und starten", "Use and start"), primary = i == 1, run = function()
                        Setup.UseProfile(name)
                    end } } })
            elseif row then
                row.frame:Hide()
            end
        end
    end
    return page
end
