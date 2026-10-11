-- test-autocalc.lua — standalone self-test for autocalc.lua
-- Run: lua scripts/follower-utils/test-autocalc.lua
--
-- Test case: male Redguard Warrior, level 6 — real vanilla race/class/skill
-- data from Morrowind.esm, expected values hand-computed from the CS formulae.

package.path = arg[0]:match('^(.*)/[^/]+$') .. '/?.lua;' .. package.path
local autocalc = require('autocalc')

local skills = {
    { id = 'Block',         attribute = 'Agility',      specialization = 'combat' },
    { id = 'Armorer',       attribute = 'Strength',     specialization = 'combat' },
    { id = 'MediumArmor',   attribute = 'Endurance',    specialization = 'combat' },
    { id = 'HeavyArmor',    attribute = 'Endurance',    specialization = 'combat' },
    { id = 'BluntWeapon',   attribute = 'Strength',     specialization = 'combat' },
    { id = 'LongBlade',     attribute = 'Strength',     specialization = 'combat' },
    { id = 'Axe',           attribute = 'Strength',     specialization = 'combat' },
    { id = 'Spear',         attribute = 'Endurance',    specialization = 'combat' },
    { id = 'Athletics',     attribute = 'Speed',        specialization = 'combat' },
    { id = 'Enchant',       attribute = 'Intelligence', specialization = 'magic' },
    { id = 'Destruction',   attribute = 'Willpower',    specialization = 'magic' },
    { id = 'Alteration',    attribute = 'Willpower',    specialization = 'magic' },
    { id = 'Illusion',      attribute = 'Personality',  specialization = 'magic' },
    { id = 'Conjuration',   attribute = 'Intelligence', specialization = 'magic' },
    { id = 'Mysticism',     attribute = 'Willpower',    specialization = 'magic' },
    { id = 'Restoration',   attribute = 'Willpower',    specialization = 'magic' },
    { id = 'Alchemy',       attribute = 'Intelligence', specialization = 'magic' },
    { id = 'Unarmored',     attribute = 'Speed',        specialization = 'magic' },
    { id = 'Security',      attribute = 'Intelligence', specialization = 'stealth' },
    { id = 'Sneak',         attribute = 'Agility',      specialization = 'stealth' },
    { id = 'Acrobatics',    attribute = 'Strength',     specialization = 'stealth' },
    { id = 'LightArmor',    attribute = 'Agility',      specialization = 'stealth' },
    { id = 'ShortBlade',    attribute = 'Speed',        specialization = 'stealth' },
    { id = 'Marksman',      attribute = 'Agility',      specialization = 'stealth' },
    { id = 'Mercantile',    attribute = 'Personality',  specialization = 'stealth' },
    { id = 'Speechcraft',   attribute = 'Personality',  specialization = 'stealth' },
    { id = 'HandToHand',    attribute = 'Speed',        specialization = 'stealth' },
}

local data = {
    level = 6,
    male = true,
    race = {
        attributes = {
            Strength     = { male = 50, female = 40 },
            Intelligence = { male = 30, female = 30 },
            Willpower    = { male = 30, female = 30 },
            Agility      = { male = 40, female = 40 },
            Speed        = { male = 40, female = 40 },
            Endurance    = { male = 50, female = 50 },
            Personality  = { male = 30, female = 30 },
            Luck         = { male = 40, female = 40 },
        },
        skills = { Athletics = 5, Axe = 5, BluntWeapon = 5, HeavyArmor = 5, LongBlade = 15, MediumArmor = 5, ShortBlade = 5 },
    },
    class = {
        attributes     = { 'Strength', 'Endurance' },
        majorSkills    = { 'LongBlade', 'MediumArmor', 'HeavyArmor', 'Athletics', 'Block' },
        minorSkills    = { 'Armorer', 'Spear', 'Marksman', 'Axe', 'BluntWeapon' },
        specialization = 'combat',
    },
    skills = skills,
}

local r = autocalc.compute(data)

local function expect(name, actual, want)
    if actual ~= want then
        print(('FAIL %s: got %s, want %s'):format(name, tostring(actual), tostring(want)))
        os.exit(1)
    end
end

-- attributes (hand-computed; note round-half-to-even on 73.5/72.5/49.5)
expect('Strength',     r.attributes['strength'],     74)
expect('Endurance',    r.attributes['endurance'],    72)
expect('Agility',      r.attributes['agility'],      50)
expect('Speed',        r.attributes['speed'],        48)
expect('Intelligence', r.attributes['intelligence'], 34)
expect('Willpower',    r.attributes['willpower'],    34)
expect('Personality',  r.attributes['personality'],  33)
expect('Luck',         r.attributes['luck'],         40)

-- derived
expect('health',  r.derived.health,  103) -- floor((74+72)/2) + (3+2+1)*(6-1)
expect('magicka', r.derived.magicka, 68)  -- 2 * INT
expect('fatigue', r.derived.fatigue, 230) -- STR+WIL+AGI+END

-- skills
expect('LongBlade (major, spec)',    r.skills['longblade'],   58) -- 5+15+25+5 + 5*1.5 = 57.5 -> 58
expect('MediumArmor (major, spec)',  r.skills['mediumarmor'], 48)
expect('HeavyArmor (major, spec)',   r.skills['heavyarmor'],  48)
expect('Athletics (major, spec)',    r.skills['athletics'],   48)
expect('Block (major, spec)',        r.skills['block'],       42) -- 35 + 7.5 = 42.5 -> 42
expect('Armorer (minor, spec)',      r.skills['armorer'],     28) -- 5+0+10+5 + 7.5 = 27.5 -> 28
expect('Spear (minor, spec)',        r.skills['spear'],       28) -- 27.5 -> 28
expect('Marksman (minor, no spec)',  r.skills['marksman'],    20) -- 15 + 5*1.0
expect('Axe (minor, spec)',          r.skills['axe'],         32)
expect('BluntWeapon (minor, spec)',  r.skills['bluntweapon'], 32)
for _, id in ipairs({ 'Enchant', 'Destruction', 'Alteration', 'Illusion', 'Conjuration', 'Mysticism',
                      'Restoration', 'Alchemy', 'Unarmored', 'Security', 'Sneak', 'Acrobatics',
                      'LightArmor', 'Mercantile', 'Speechcraft', 'HandToHand' }) do
    expect('misc ' .. id, r.skills[id:lower()], 6) -- 5 + 5*0.1 = 5.5 -> 6
end
expect('ShortBlade (misc, race +5)', r.skills['shortblade'], 10) -- 5+5 + 0.5 = 10.5 -> 10

-- GMST override: modded fNPCbaseMagickaMult flows through (unrounded, like the engine)
local r2 = autocalc.compute(setmetatable({ magickaMult = 1.5 }, { __index = data }))
expect('magicka (mult 1.5)', r2.derived.magicka, 1.5 * 34) -- 51
assert(r2.derived.health == r.derived.health and r2.attributes['strength'] == r.attributes['strength'], 'mult only affects magicka')

-- rounding sanity
assert(autocalc.round(2.5) == 2 and autocalc.round(3.5) == 4 and autocalc.round(2.4) == 2 and autocalc.round(2.6) == 3, 'round')

print('OK: all auto-calc expectations pass (level 6 male Redguard Warrior)')
