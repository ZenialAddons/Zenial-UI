local ADDON, ns = ...

local D, Controls = ns.D, ns.Controls
local Config = ns.Config
local CHIP_H = 22

-- A chip: a small switch button (the strip here and the canvas of the nameplate designer use it). frame.zuiGold says that it is on.
-- onClick(chip) runs on a click; the caller sets chip.key, the text and the width.
local function paintChip(chip)
    local on = chip.frame.zuiGold == true
    chip.text:SetTextColor(D.color(on and "accent" or "text"))
    Controls.StyleField(chip.frame, nil)
end
Config.PaintChip = paintChip

function Config.NewChip(parent, onClick, height)
    local frame = CreateFrame("Button", nil, parent)
    frame:SetHeight(height or CHIP_H)
    frame:RegisterForClicks("LeftButtonUp")
    Controls.Field(frame)
    local chip = { frame = frame, key = nil }
    chip.text = D.text(frame, "body", "tiny")
    chip.text:SetPoint("CENTER", frame, "CENTER", 0, 0)
    frame:SetScript("OnEnter", function()
        if frame.zuiGold ~= true then
            Controls.StyleField(frame, "hover")
        end
    end)
    frame:SetScript("OnLeave", function()
        Controls.StyleField(frame, nil)
    end)
    frame:SetScript("OnClick", function()
        onClick(chip)
    end)
    D.register(frame, Controls.Deferred(frame, function()
        paintChip(chip)
    end))
    return chip
end
