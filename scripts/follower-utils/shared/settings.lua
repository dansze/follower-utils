-- follower-utils — Shared settings definition.
-- Single source of truth for the Settings registration (player.lua, PLAYER
-- context) and runtime reads (downtime.lua, global.lua). Section name ==
-- group key; values are read live from the permanent global storage section,
-- falling back to defaults.

local storage = require('openmw.storage')

local M = {
    -- Prefix matches the registering context (PLAYER), per engine convention.
    group = 'SettingsPlayerFollowerUtils',
    repairThreshold = 'RepairThreshold',
    repairsPerHour = 'RepairsPerHour',
    potionsPerHour = 'PotionsPerHour',
    singleEffectPotions = 'SingleEffectPotions',
    minRepairSkill = 'MinRepairSkill',
    minAlchemySkill = 'MinAlchemySkill',
}

-- Defaults are also the Settings UI defaults (registered by player.lua).
M.defaults = {
    [M.repairThreshold] = 0.9, -- repair items below this fraction of max
    [M.repairsPerHour] = 2, -- ops per hour of downtime; 0 = unlimited
    [M.potionsPerHour] = 1, -- potions per hour of downtime; 0 = unlimited
    [M.singleEffectPotions] = true, -- only brew single-effect stock potions
    [M.minRepairSkill] = 30, -- minimum Armorer for downtime repair
    [M.minAlchemySkill] = 30, -- minimum Alchemy for downtime brewing
}

-- Settings array for I.Settings.registerGroup (player.lua).
M.entries = {
    {
        key = M.repairThreshold,
        renderer = 'number',
        name = 'Repair Threshold',
        description = 'Repair items below this fraction of their maximum durability.',
        default = M.defaults[M.repairThreshold],
        argument = { min = 0, max = 1 },
    },
    {
        key = M.repairsPerHour,
        renderer = 'number',
        name = 'Repairs Per Hour',
        description = 'Downtime repair operations per hour (0 = unlimited).',
        default = M.defaults[M.repairsPerHour],
        argument = { integer = true, min = 0 },
    },
    {
        key = M.potionsPerHour,
        renderer = 'number',
        name = 'Potions Per Hour',
        description = 'Downtime potions brewed per hour (0 = unlimited).',
        default = M.defaults[M.potionsPerHour],
        argument = { integer = true, min = 0 },
    },
    {
        key = M.singleEffectPotions,
        renderer = 'checkbox',
        name = 'Single-Effect Potions Only',
        description = 'Limit downtime brewing to stock potions that carry exactly one effect.',
        default = M.defaults[M.singleEffectPotions],
    },
    {
        key = M.minRepairSkill,
        renderer = 'number',
        name = 'Minimum Repair Skill',
        description = 'Followers need at least this Armorer skill to do downtime repairs.',
        default = M.defaults[M.minRepairSkill],
        argument = { integer = true, min = 0 },
    },
    {
        key = M.minAlchemySkill,
        renderer = 'number',
        name = 'Minimum Alchemy Skill',
        description = 'Followers need at least this Alchemy skill to do downtime brewing.',
        default = M.defaults[M.minAlchemySkill],
        argument = { integer = true, min = 0 },
    },
}

--- Live value for a setting key (default when unset). Safe in global and
-- player contexts.
function M.get(key)
    return storage.globalSection(M.group):get(key) or M.defaults[key]
end

return M
