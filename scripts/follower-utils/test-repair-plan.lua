-- test-repair-plan.lua — offline checks for the downtime repair planner.
-- Run: lua scripts/follower-utils/test-repair-plan.lua
--
-- amount = fRepairAmountMult * quality * eff/100 * eff/2
--   eff=50, q=50 -> 3*50*0.5*25 = 1875
--   eff=40, q=50 -> 3*50*0.4*20 = 1200

package.path = arg[0]:match('^(.*)/[^/]+$') .. '/?.lua;' .. package.path
local plan = require('repair-plan')

local failures = 0
local function check(name, cond)
    if cond then
        print('ok   ' .. name)
    else
        failures = failures + 1
        print('FAIL ' .. name)
    end
end

local FRA = 3.0 -- fRepairAmountMult vanilla

-- Big item needs multiple ops: 0/10000, amount 1875/op, budget 2.
local ops = plan.plan(
    { { id = 'sword', owner = 'P', cond = 0, max = 10000 } },
    { { owner = 'F1', armorerEff = 50, tools = { { quality = 50, uses = 5 } }, budget = 2 } },
    FRA, 0.9)
check('big item, budget 2 -> 2 ops', #ops == 2)
check('op targets the item', ops[1] and ops[1].itemId == 'sword' and ops[1].owner == 'F1')
check('amount = fRepairAmountMult*q*eff/100*eff/2', math.abs(ops[1].add - 1875) < 1e-9)

-- Item above threshold untouched.
local ops2 = plan.plan(
    { { id = 'sword', owner = 'P', cond = 95, max = 100 } },
    { { owner = 'F1', armorerEff = 50, tools = { { quality = 50, uses = 5 } }, budget = 2 } },
    FRA, 0.9)
check('item above threshold untouched', #ops2 == 0)

-- Clamp at max: item 88/100 (below 90), amount overshoots -> clamped to 12, then evicted.
local ops3 = plan.plan(
    { { id = 'sword', owner = 'P', cond = 88, max = 100 } },
    { { owner = 'F1', armorerEff = 50, tools = { { quality = 50, uses = 5 } }, budget = 2 } },
    FRA, 0.9)
check('clamped to max on first op', #ops3 >= 1 and math.abs(ops3[1].add - 12) < 1e-9)
check('evicted after reaching threshold (no second op)', #ops3 == 1)

-- Tool exhaustion: 2 uses -> at most 2 ops even with big budget.
local ops4 = plan.plan(
    { { id = 'a', owner = 'P', cond = 0, max = 100000 }, { id = 'b', owner = 'F1', cond = 5, max = 100000 } },
    { { owner = 'F1', armorerEff = 50, tools = { { quality = 50, uses = 2 } }, budget = 10 } },
    FRA, 0.9)
check('tool uses cap ops', #ops4 == 2)

-- Worst tool first: two tools (uses 3 q=10, uses 1 q=50) -> first op uses q=50.
local ops5 = plan.plan(
    { { id = 'a', owner = 'P', cond = 0, max = 100000 } },
    { { owner = 'F1', armorerEff = 50, tools = { { quality = 10, uses = 3 }, { quality = 50, uses = 1 } }, budget = 2 } },
    FRA, 0.9)
check('worst tool (lowest uses) used first', math.abs(ops5[1].add - 1875) < 1e-9)
check('next op falls back to other tool', math.abs(ops5[2].add - 375) < 1e-9)

-- Multiple repairers continue the shared list: F1 (budget 1) leaves the item
-- below threshold; F2 (lower armorer) picks it up next.
local ops6 = plan.plan(
    { { id = 'a', owner = 'P', cond = 0, max = 10000 } },
    {
        { owner = 'F1', armorerEff = 50, tools = { { quality = 50, uses = 1 } }, budget = 1 },
        { owner = 'F2', armorerEff = 40, tools = { { quality = 50, uses = 1 } }, budget = 1 },
    },
    FRA, 0.9)
check('two repairers -> two ops on same item', #ops6 == 2 and ops6[1].owner == 'F1' and ops6[2].owner == 'F2')
check('second repairer uses own armorer', math.abs(ops6[2].add - 1200) < 1e-9)

-- Most damaged first: b (0/100) before a (30/100).
local ops7 = plan.plan(
    { { id = 'a', owner = 'P', cond = 30, max = 100 }, { id = 'b', owner = 'P', cond = 0, max = 100 } },
    { { owner = 'F1', armorerEff = 50, tools = { { quality = 50, uses = 2 } }, budget = 2 } },
    FRA, 0.9)
check('most damaged item first', ops7[1].itemId == 'b' and ops7[2].itemId == 'a')

if failures > 0 then
    print(failures .. ' test(s) FAILED')
    os.exit(1)
end
print('\nAll repair-plan tests passed.')
