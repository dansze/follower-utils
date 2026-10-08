-- test-levelup.lua — offline checks for the Level Up ratio method (autocalc helpers).
-- Run: lua scripts/follower-utils/test-levelup.lua

local autocalc = require('scripts.follower-utils.autocalc')

local failures = 0
local function check(name, cond)
    if cond then
        print('ok   ' .. name)
    else
        failures = failures + 1
        print('FAIL ' .. name)
    end
end

-- roundAway: up when above baseline, down when below.
check('roundAway above rounds up', autocalc.roundAway(10.2, 10) == 11)
check('roundAway below rounds down', autocalc.roundAway(9.8, 10) == 9)
check('roundAway exact stays', autocalc.roundAway(10, 10) == 10)

-- ratioStat: pure autocalc NPC (current == old baseline) lands exactly on new baseline.
check('ratioStat untrained hits new baseline', autocalc.ratioStat(30, 30, 35) == 35)
-- Trained NPC: +10 over a 20 baseline at level N; baseline grows to 25 -> 30 * (25/20) = 37.5 -> rounds away (up) = 38.
check('ratioStat trained scales proportionally', autocalc.ratioStat(30, 20, 25) == 38)
-- Below baseline (drained): 15 vs old 20, new 25 -> 18.75 -> rounds away (down) = 18.
check('ratioStat drained scales proportionally', autocalc.ratioStat(15, 20, 25) == 18)
-- Zero old baseline: ratio falls back to 1.
check('ratioStat zero old baseline -> new baseline', autocalc.ratioStat(0, 0, 30) == 30)

-- End-to-end shape: a full level-up step on synthetic data keeps the trained delta
-- proportional (uses the real compute() for baselines).
local function makeData(level)
    return {
        level = level,
        male = true,
        race = {
            attributes = {
                Strength = { male = 25, female = 20 },
                Intelligence = { male = 10, female = 15 },
                Agility = { male = 15, female = 15 },
                Willpower = { male = 10, female = 10 },
                Endurance = { male = 20, female = 20 },
            },
            skills = { Sword = 5 },
        },
        class = {
            attributes = { 'Strength' },
            majorSkills = { 'Sword' },
            minorSkills = {},
            specialization = 'combat',
        },
        skills = { { id = 'Sword', attribute = 'Strength', specialization = 'combat' } },
    }
end

local oldB = autocalc.compute(makeData(5))
local newB = autocalc.compute(makeData(6))
-- NPC trained +10 Sword over baseline: delta should scale by new/old baseline ratio.
local curSword = oldB.skills['Sword'] + 10
local nextSword = autocalc.ratioStat(curSword, oldB.skills['Sword'], newB.skills['Sword'])
local expected = math.ceil(newB.skills['Sword'] * (curSword / oldB.skills['Sword']))
check('ratioStat e2e sword', nextSword == expected)
check('ratioStat e2e grows level step', nextSword > curSword or nextSword == curSword) -- growth positive for combat class

if failures > 0 then
    print(failures .. ' test(s) FAILED')
    os.exit(1)
end
print('\nAll level-up ratio tests passed.')
