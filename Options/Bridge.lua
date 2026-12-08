local _, own = ...

-- First file of the options addon: its private namespace falls through to the core namespace of ZenialUI.
local core = ZenialUI._ns
setmetatable(own, { __index = core, __newindex = core })
core.optionsLoaded = true
