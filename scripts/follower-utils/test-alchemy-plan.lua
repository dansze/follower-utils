-- test-alchemy-plan.lua — offline checks for the downtime alchemy planner.
-- Run: lua scripts/follower-utils/test-alchemy-plan.lua

package.path = arg[0]:match('^(.*)/[^/]+$') .. '/?.lua;' .. package.path
local plan = require('alchemy-plan')

local failures = 0
local function check(name, cond)
    if cond then
        print('ok   ' .. name)
    else
        failures = failures + 1
        print('FAIL ' .. name)
    end
end

-- strength: (50 + 0.1*20 + 0.1*10) * 2 * 1.0 = 53 * 2 = 106
check('strength formula', math.abs(plan.strength(50, 20, 10, 2, 1.0) - 106) < 1e-9)

-- magDur: x=106, baseCost=20, fPotionT1MagMult=0.13 -> (106/0.13)/20 = 40.77 -> 41
local mag, dur = plan.magDur(106, 20, 0.13, 0.5)
check('magnitude floor(v+0.5)', mag == 41)
check('duration floor(v+0.5)', dur == math.floor((106 / 0.5) / 20 + 0.5))

-- nullified when too weak
local m2, d2 = plan.magDur(0.01, 20, 1.0, 1.0)
check('nullified effect -> (0,0)', m2 == 0 and d2 == 0)

-- cost: 0.5 * int(20 * 106) = 0.5 * 2120 = 1060
check('cost = potionsCost * int(iAlchemyMod * x)', plan.cost(106, 20, 0.5) == 1060)

-- tiers
check('tier <25 cheap', select(1, plan.tier(24.9)) == 'cheap')
check('tier 25 standard', select(1, plan.tier(25)) == 'standard')
check('tier 40 quality', select(1, plan.tier(40)) == 'quality')
check('tier 60 exclusive', select(1, plan.tier(60)) == 'exclusive')
local t80, q80 = plan.tier(81)
check('tier >80 two exclusives (count as one)', t80 == 'exclusive' and q80 == 2)

-- plan: two members, health stock 3 and 9 (cap 10), budget 5 -> fills A to 10
-- then B to 10 (7 more needed but budget left is 2) -> total 5 orders.
local A, B = 'A', 'B'
local orders = plan.plan({
    budget = 5,
    stockCap = 10,
    qty = 1,
    effects = { 'restorehealth' },
    eligible = { restorehealth = { [A] = true, [B] = true } },
    stocks = { restorehealth = { [A] = 3, [B] = 9 } },
})
check('lowest stock first', #orders == 5 and orders[1].member == A)
local aCount, bCount = 0, 0
for _, o in ipairs(orders) do
    if o.member == A then aCount = aCount + 1 else bCount = bCount + 1 end
end
check('budget runs out while filling A first', aCount == 5 and bCount == 0)

-- budget exhausted on first effect -> second effect untouched
local orders2 = plan.plan({
    budget = 1,
    stockCap = 2,
    qty = 1,
    effects = { 'restorehealth', 'restoremagicka' },
    eligible = { restorehealth = { [A] = true }, restoremagicka = { [A] = true } },
    stocks = { restorehealth = { [A] = 0 }, restoremagicka = { [A] = 0 } },
})
check('budget spent on first effect type', #orders2 == 1 and orders2[1].effect == 'restorehealth')

-- all stocked -> no orders
local orders3 = plan.plan({
    budget = 5,
    stockCap = 10,
    qty = 1,
    effects = { 'restorehealth' },
    eligible = { restorehealth = { [A] = true } },
    stocks = { restorehealth = { [A] = 10 } },
})
check('fully stocked -> no orders', #orders3 == 0)

-- qty=2 adds 2 to tracked stock per order
local orders4 = plan.plan({
    budget = 3,
    stockCap = 5,
    qty = 2,
    effects = { 'restorehealth' },
    eligible = { restorehealth = { [A] = true } },
    stocks = { restorehealth = { [A] = 0 } },
})
check('qty tracked in stock (0->2->4, third order at 4<5)', #orders4 == 3)

if failures > 0 then
    print(failures .. ' test(s) FAILED')
    os.exit(1)
end
print('\nAll alchemy-plan tests passed.')
