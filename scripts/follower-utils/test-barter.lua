-- test-barter.lua — standalone self-tests for barter.lua + castchance.lua
-- Run: lua scripts/follower-utils/test-barter.lua
--
-- Expected values hand-computed from the Research wiki formulae and
-- MWMechanics::SpellUtil (spellutil.cpp, master).

package.path = arg[0]:match('^(.*)/[^/]+$') .. '/?.lua;' .. package.path
local barter = require('barter')
local castchance = require('castchance')

local failures = 0

local function check(name, got, want, eps)
    eps = eps or 1e-9
    local ok = (type(got) == 'number' and type(want) == 'number')
        and math.abs(got - want) <= eps
        or got == want
    if not ok then
        failures = failures + 1
        print(('FAIL %s: got %s, want %s'):format(name, tostring(got), tostring(want)))
    else
        print(('ok   %s = %s'):format(name, tostring(got)))
    end
end

-- ---------------------------------------------------------------- barter.int
check('int(96.875)', barter.int(96.875), 96)
check('int(-6.25) truncates toward zero', barter.int(-6.25), -6)
check('int(-0.5)', barter.int(-0.5), 0)

-- ------------------------------------------------------- barter.fatigueTerm
local FB, FM = 1.25, 0.25 -- vanilla fFatigueBase / fFatigueMult
check('fatigueTerm full', barter.fatigueTerm(FB, FM, 100, 100), 1.25)
check('fatigueTerm empty', barter.fatigueTerm(FB, FM, 0, 100), 1.0)
check('fatigueTerm half', barter.fatigueTerm(FB, FM, 50, 100), 1.125)
check('fatigueTerm max==0 treated full', barter.fatigueTerm(FB, FM, 0, 0), 1.25)
check('fatigueTerm fortified >1 uncapped', barter.fatigueTerm(FB, FM, 120, 100), 1.3)

-- ------------------------------------------------------------- barter.offer
-- Case A/B: DESIGN defaults — customer disposition 40 / merc 50 / luck 40 /
-- pers 40 at full fatigue vs NPC merc 35 / luck 40 / pers 40 (no-target defaults).
-- pcTerm = (40-50+50+4+8)*1.25 = 65; npcTerm = (35+4+8)*1.25 = 58.75
local pcA = { disposition = 40, mercantile = 50, luck = 40, personality = 40, fatigueTerm = 1.25 }
local npcA = { mercantile = 35, luck = 40, personality = 40, fatigueTerm = 1.25 }
check('buyTerm', 0.01 * (100 - 0.5 * (barter.pcTerm(pcA) - barter.npcTerm(npcA))), 0.96875)
check('sellTerm', 0.01 * (50 - 0.5 * (barter.npcTerm(npcA) - barter.pcTerm(pcA))), 0.53125)
-- buying: x=0.96875 < 1 → int(96.875) = 96
check('offer buy 100', barter.offer(pcA, npcA, 100, true), 96)
-- selling: x=min(0.96875, 0.53125)=0.53125 → int(53.125) = 53
check('offer sell 100', barter.offer(pcA, npcA, 100, false), 53)

-- Case C: x >= 1 branch — weak customer, strong NPC merchant.
-- pcTerm = (0-50)*1.25 = -62.5; npcTerm = (100+10+10)*1.25 = 150 (pers term capped at 10)
-- buyTerm = 0.01*(100 + 106.25) = 2.0625 → 100 + int(1.0625*100) = 206
local pcC = { disposition = 0, mercantile = 0, luck = 0, personality = 0, fatigueTerm = 1.25 }
local npcC = { mercantile = 100, luck = 100, personality = 100, fatigueTerm = 1.25 }
check('offer buy x>=1', barter.offer(pcC, npcC, 100, true), 206)

-- Case D: negative offer clamps to 1 (pc much stronger than npc while buying).
-- pcTerm = 212.5; npcTerm = 0 → buyTerm = -0.0625 → int(-6.25) = -6 → max(1, -6)
local pcD = { disposition = 100, mercantile = 100, luck = 100, personality = 100, fatigueTerm = 1.25 }
local npcD = { mercantile = 0, luck = 0, personality = 0, fatigueTerm = 1.25 }
check('offer clamps to 1', barter.offer(pcD, npcD, 100, true), 1)

-- Term caps: merc capped at 100, luck term at 10, personality term at 10,
-- disposition clamped into [0,100].
local pcE = { disposition = 150, mercantile = 200, luck = 200, personality = 200, fatigueTerm = 1 }
check('pcTerm caps', barter.pcTerm(pcE), (100 - 50 + 100 + 10 + 10))
local npcE = { mercantile = 200, luck = 200, personality = 200, fatigueTerm = 1 }
check('npcTerm caps', barter.npcTerm(npcE), 100 + 10 + 10)

-- ---------------------------------------------------------- castchance.base
local actor50 = { willpower = 50, luck = 50 }
-- Single effect: dur 30, mag 20/20, area 0, baseCost 1, schoolSkill 50.
-- x = 30*0.1*1 * 0.5*(40) = 60; s = 100; lowestSkill 100.
-- base = 100 - 40 + 10 + 5 = 75
local spell1 = {
    magickaCost = 40,
    effects = { { duration = 30, magnitudeMin = 20, magnitudeMax = 20, area = 0, baseCost = 1, schoolSkill = 50 } },
}
check('baseChance single effect', castchance.baseChance(spell1, actor50, 1.0), 75)

-- Target range: x = 60*1.5 = 90 (weakest-effect tracking changes, but the
-- formula uses lowestSkill + magickaCost): base still 100-40+15... no:
-- lowestSkill is still 100 → 75. The x term only picks the weakest school.
local spellT = {
    magickaCost = 40,
    effects = { { duration = 30, magnitudeMin = 20, magnitudeMax = 20, area = 0, baseCost = 1,
                  schoolSkill = 50, targetRange = true } },
}
check('baseChance target range same school', castchance.baseChance(spellT, actor50, 1.0), 75)

-- Two effects: weakest by (2*skill - x) wins.
-- e1: skill 50 → s=100, x=60 → 40; e2: skill 30 → s=60, x=30 → 30 (weakest).
-- base = 60 - 50 + 10 + 5 = 25
local spell2 = {
    magickaCost = 50,
    effects = {
        { duration = 30, magnitudeMin = 20, magnitudeMax = 20, area = 0, baseCost = 1, schoolSkill = 50 },
        { duration = 30, magnitudeMin = 10, magnitudeMax = 10, area = 0, baseCost = 1, schoolSkill = 30 },
    },
}
check('baseChance weakest effect', castchance.baseChance(spell2, actor50, 1.0), 25)

-- Duration floor: dur 0 → treated as 1 (not AppliedOnce).
-- x = 1*0.1 * 0.5*(40) = 2; base = 100 - 40 + 15 = 75? no: +0.2*50+0.1*50=15 → 75
local spellDur0 = {
    magickaCost = 40,
    effects = { { duration = 0, magnitudeMin = 20, magnitudeMax = 20, area = 0, baseCost = 1, schoolSkill = 50 } },
}
check('baseChance duration floored to 1', castchance.baseChance(spellDur0, actor50, 1.0), 75)

-- fEffectCostMult scales x: mult 2 → x=120 > s=100 → weakest still this effect,
-- lowestSkill unchanged → base unchanged (x only selects the school).
check('baseChance fEffectCostMult scales x', castchance.baseChance(spell1, actor50, 2.0), 75)

-- Area term: area 10 adds 10*0.05*1 = 0.5 to x (school selection only).
local spellArea = {
    magickaCost = 40,
    effects = { { duration = 30, magnitudeMin = 20, magnitudeMax = 20, area = 10, baseCost = 1, schoolSkill = 50 } },
}
check('baseChance area term', castchance.baseChance(spellArea, actor50, 1.0), 75)

-- ----------------------------------------------------------- castchance.full
check('chance with fatigue', castchance.chance(spell1, actor50, 1.0, { fatigueTerm = 1.25 }), 93.75)
check('chance castBonus penalty', castchance.chance(spell1, actor50, 1.0,
    { fatigueTerm = 1.0, castBonus = -10 }), 65)
check('chance floors at 0', castchance.chance(
    { magickaCost = 200, effects = spell1.effects }, actor50, 1.0, { fatigueTerm = 1.0 }), 0)
check('chance silenced', castchance.chance(spell1, actor50, 1.0,
    { fatigueTerm = 1.0, silenced = true }), 0)
check('chance magicka check fails', castchance.chance(spell1, actor50, 1.0,
    { fatigueTerm = 1.0, checkMagicka = true, magickaCurrent = 39 }), 0)
check('chance magicka check passes', castchance.chance(spell1, actor50, 1.0,
    { fatigueTerm = 1.0, checkMagicka = true, magickaCurrent = 40 }) > 0, true)
check('chance alwaysSucceeds', castchance.chance(
    { magickaCost = 40, alwaysSucceeds = true, effects = spell1.effects }, actor50, 1.0,
    { fatigueTerm = 1.0 }), 100)

if failures > 0 then
    print(('\n%d FAILURES'):format(failures))
    os.exit(1)
end
print('\nAll barter/castchance tests passed.')
