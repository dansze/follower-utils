# Follower Utils

Follower Utils adds baseile functionality to both vanilla and mod-added followers to make them more generally useful, and to give the player greater control over their companions.

## Level Up

Any NPC following you can be leveled up, as long as they are lower level than you. To level up an NPC, talk to them, ask about the `fund training` topic. The NPC will name a price, and if you pay it, they will go up a level. The price to level up is 10x the average cost of training their major and minor skills. Every 4 points of your mercantile skill, or theirs if it's higher, reduces that cost by 1%.

When leveling up, the NPC's autocalculated base stats for their level are calculated. Any differences between their current base stats are noted as percentages, rounded away from 0. Then, the NPC's level is increased, their new autocalculated stats applied, and then the differences applied to that new base, rounding up on the results.

