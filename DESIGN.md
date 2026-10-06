# Follower Utils

Follower Utils adds baseile functionality to both vanilla and mod-added followers to make them more generally useful, and to give the player greater control over their companions.

## Inspect

Asking an NPC follower about the topic `tell me about yourself` will bring up a menu that lists their level, class, birthsign, attributes, skills, and their rank in any factions they are a member of.

## Level Up

NPC followers can be leveled up, as long as they are lower level than you. When leveling up, their attributes, skills, and derived stats are computed as though they were autocalculated. Any differences from this baseline are recorded as a ratio. Their stats at the next level are the autocalculated stats for that NPC at the new level, with the recorded differences applied. Any non-integer stats that result from this adjustment are rounded away from the autocalculated baseline (up if higher, down if lower.)

Asking to `fund their training` will have the NPC ask if you're sure, and name the cost of that training. The cost is the 10x the average base cost of training each of their major and minor skills. Every 2 points of their mercantile reduce this cost by 1%. If you agree, and have the money, then the required sum is removed from your inventory and their new level and stats are applied.

## Teach Spells

Any NPC following you can be taught a spell that you know. Talking to them about the `teach spell` topic will bring up a menu where you can select a spell you know to teach them. NPCs can only learn spells they have at least a 50% chance to cast. 

## Automatic Downtime Behaviors

Followers perform the following actions automatically during "downtime", which includes any situation where time passes due to a player action, such as traveling, waiting, training, or any mod-added interactions.

### Repair

Your followers will try to keep their equipment in shape. During downtime, any of your followers with a repair skill of at least 25 that have repair tools in their inventory will try to repair your party's equipment, if any of it is below 

When this triggers, your most skilled qualifiying follower will use some of their tool's durability to repair the most damaged items you or your followers have equipped. The steps are:

1. Build a list of the party's equipped items that are missing at least `repairThreshold`% durability, where `repairThreshold` is a configurable threshold that can be set via the mod's settings.
2. Consume one durability from the NPC's worst tool and repair `fRepairAmountMult * hammerQuality * effectiveArmorer/100 * effectiveArmorer/2` durability to the most damaged item on that list, where `fRepairAmountMult` is the GMST, `hammerQuality` is the quality of the tool used, and `effectiveArmorer` is `armorer + luck / 10 + strength/10`.
3. If the item is now over `repairThreshold`% durability, evict it from the repair list. If that was the last item, repairs are done.
4. If the NPC still has repair tools, and there are still items to repair, go back to step 2. If the NPC does not have tools, repeat the process for the next highest Armorer NPC that has tools.

As an alternative, when you talk to an actor that offers repair services, your followers will also spend money from their inventory to repair their gear. Followers use a default disposition of 40 and their own mercantile skill to calculate the cost of the repair using the same formulas that are used for players.

### Training

