-- vanilla-data.lua — Vanilla Morrowind attribute/skill tables (shared).
--
-- Fixed by the base game; mod-added skills/attributes are simply not listed.
-- Ids are lowercase (autocalc normalizes to this convention); `id` in SKILLS
-- keeps ESM-case for l10n key / stat-lookup convenience, `attribute` and
-- `spec` are lowercase.

local M = {}

M.ATTR_IDS = { 'strength', 'intelligence', 'willpower', 'agility', 'speed', 'endurance', 'personality', 'luck' }

--- The 27 vanilla skills: governing attribute + specialization (Morrowind.esm SKIL records).
M.SKILLS = {
    { id = 'Block',       attribute = 'agility',      spec = 'combat' },
    { id = 'Armorer',     attribute = 'strength',     spec = 'combat' },
    { id = 'MediumArmor', attribute = 'endurance',    spec = 'combat' },
    { id = 'HeavyArmor',  attribute = 'endurance',    spec = 'combat' },
    { id = 'BluntWeapon', attribute = 'strength',     spec = 'combat' },
    { id = 'LongBlade',   attribute = 'strength',     spec = 'combat' },
    { id = 'Axe',         attribute = 'strength',     spec = 'combat' },
    { id = 'Spear',       attribute = 'endurance',    spec = 'combat' },
    { id = 'Athletics',   attribute = 'speed',        spec = 'combat' },
    { id = 'Enchant',     attribute = 'intelligence', spec = 'magic' },
    { id = 'Destruction', attribute = 'willpower',    spec = 'magic' },
    { id = 'Alteration',  attribute = 'willpower',    spec = 'magic' },
    { id = 'Illusion',    attribute = 'personality',  spec = 'magic' },
    { id = 'Conjuration', attribute = 'intelligence', spec = 'magic' },
    { id = 'Mysticism',   attribute = 'willpower',    spec = 'magic' },
    { id = 'Restoration', attribute = 'willpower',    spec = 'magic' },
    { id = 'Alchemy',     attribute = 'intelligence', spec = 'magic' },
    { id = 'Unarmored',   attribute = 'speed',        spec = 'magic' },
    { id = 'Security',    attribute = 'intelligence', spec = 'stealth' },
    { id = 'Sneak',       attribute = 'agility',      spec = 'stealth' },
    { id = 'Acrobatics',  attribute = 'strength',     spec = 'stealth' },
    { id = 'LightArmor',  attribute = 'agility',      spec = 'stealth' },
    { id = 'ShortBlade',  attribute = 'speed',        spec = 'stealth' },
    { id = 'Marksman',    attribute = 'agility',      spec = 'stealth' },
    { id = 'Mercantile',  attribute = 'personality',  spec = 'stealth' },
    { id = 'Speechcraft', attribute = 'personality',  spec = 'stealth' },
    { id = 'HandToHand',  attribute = 'speed',        spec = 'stealth' },
}

M.SPECS = { 'combat', 'magic', 'stealth' }

return M
