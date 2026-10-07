# Follower Utils

Follower Utils adds baseile functionality to both vanilla and mod-added followers to make them more generally useful, and to give the player greater control over their companions. All of these features apply to any NPC who is following you, but are generally meant for those that do so on a permanent basis rather than for one quest. When referring to party members, this doc the player and any NPCs following them.

## Inspect

Asking an NPC follower about the topic `tell me about yourself` will bring up a menu that lists their level, class, birthsign, attributes, skills, and their rank in any factions they are a member of, if any.

## Teach Spells

Any NPC following you can be taught a spell that you know. Talking to them about the `teach spell` topic will bring up a menu where you can select a spell that you know but they don't to teach them. NPCs can only learn spells they have at least a 50% chance to cast. 

## Follower Barter

For some features, followers may spend gold from their inventory. The actual prices paid should always be adjusted by the normal barter offer price formula. Since NPCs don't have their own disposition, assume a disposition of 40. When simulating trade or service use against a specific NPC, use their stats for the npcTerm part of the formula, but if there's no specific target, assume a mercantile skill of 35 and a personality and luck of 40.

The vanilla barter function is documented [here](https://wiki.openmw.org/index.php?title=Research:Trading_and_Services#Barter_function)

## Automatic Downtime Behaviors

Followers perform the following actions automatically during "downtime", which includes any situation where time passes due to a player action, such as traveling, waiting, training, or any mod-added interactions. Most of these interactions require a minimum skill level, are performed per hour passed, and have some associated material cost. If a follower would qualify for multiple downtime actions, they choose the one they exceed the required skill for the most.

### Repair

Your followers will try to keep their equipment in shape. During downtime, any of your followers with high enough armorer skill that have repair tools will help repair your party's equipment.

#### Settings

`repairsPerHour`  - How many items a follower will attempt to repair for each hour passed. 0 means unlimited. Default 2
`repairThreshold` - How damaged the item needs to be for a follower to try and repair it, as a fraction of max. Default 0.9
`minArmorerSkill` - Minimum armourer skill for a follower to repair items during downtime. Default 30

#### Details

When this triggers, your most skilled qualifying follower will use some of their tool's durability to repair the most damaged items you or your followers have equipped. The steps are:

1. Build a list of the party's equipped items that are missing at least `repairThreshold`% durability.
2. Consume one durability from the NPC's worst tool and repair `fRepairAmountMult * hammerQuality * effectiveArmorer/100 * effectiveArmorer/2` durability to the most damaged item on that list, where `fRepairAmountMult` is the GMST, `hammerQuality` is the quality of the tool used, and `effectiveArmorer` is `armorer + luck / 10 + strength/10`.
3. If the item is now over `repairThreshold`% durability, evict it from the repair list. If that was the last item, repairs are done.
4. If the NPC still has repair tools, there are still items to repair, and they can still repair more items, go back to step 2. Otherwise, repeat the process for the next highest Armorer NPC that has tools as long as there are still items below the threshold.

### Alchemy

NPCs will make potions when they wait, given they have an alchemy tool, they will make potions for themselves and other party members.

#### Settings

`potionsPerHour`  - How many potions a follower will make per hour of downtime. Default 1
`minAlchemySkill` - Minimum alchemy skill for a follower to make potions during downtime. Default 30
`potionsCost`     - What fraction of base potion cost to pay when making a potion. Default 0.5
`potionStock`     - How many of each type of potion to maintain for party members before moving on to less important potions. Default 10

##### Details

During each downtime, each alchemist will create `potionsPerHour` potions for each hour of downtime, as long as they have an alchemy tool. Making a potion has a base cost of `potionCost * baseCost`, where `baseCost` is the base cost of the generic potion being made. The quality of potion made depend on effective potion strength, which is calculated as `(alchemy + intelligence/10 + luck/10) * mortarStrength * fPotionStrengthMult`.

- Below 25 potion strength, make a Cheap potion.
- Between 25 and 40 potion strength, make a Standard potion.
- Between 40 and 60 potion strength, make a Quality potion.
- Between 60 and 80 potion strength, make an Exclusive.
- Above 80 potion strength, make two Exclusive potions. This counts as one potion for the purposes of `potionsPerHour`.

When making potions, the follower will first check if any party member has less than `potionStock` potions with a Restore Health effect. If there is, they will make them a generic Restore Health potion at their current quality level (and quantity, if above 80 effective potion strength), prioritizing the party member with the lowest stock of such potions first. If no such party member exists, they will repeat the process for Restore Magicka potions, this time only counting party members who have a magic skill among their major skills. If all such party members also have at least `potionStock` Restore Magicka potions, then the NPC will repeat the process for Restore Fatigue potions, counting all party members again. Finally, if all three types of potion are fully stocked for all qualifying party members, the NPC will just make no potions.

## Shopping

When you interact with NPCs that provide services, NPCs will also use those services if they have the funds available.

### Repair

When you talk to an actor that offers repair services, your followers will also repair any of their gear under the repair threshold, as long as they can afford it.

## Level Up

NPC followers can be leveled up, as long as they are lower level than you. When leveling up, their attributes, skills, and derived stats are computed as though they were autocalculated. Any differences from this baseline are recorded as a ratio. Their stats at the next level are the autocalculated stats for that NPC at the new level, with the recorded differences applied. Any non-integer stats that result from this adjustment are rounded away from the autocalculated baseline (up if higher, down if lower.)

Asking to `fund their training` will have the NPC ask if you're sure, and name the cost of that training. The base cost is the 10x the average base cost of training each of their major and minor skills, modified by the normal follower barter formula. If you agree, and have the money, then the required sum is removed from your inventory and their new level and stats are applied.