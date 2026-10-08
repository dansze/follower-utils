# Implementation Plan — DESIGN.md features

Expands the existing scaffold (Follower Stats topic + autocalc + timePassed detection)
to implement all five DESIGN.md feature groups.

## Guiding principles

1. **Game data from the Lua API, never from files.** Every tunable comes live from
   `core.getGMST(...)` or a record/stat accessor at use time. No vanilla-value
   constants in code (the existing `NPC_MAGICKA_MULT` fallback pattern is the only
   exception, and only when a GMST is missing).
2. **Context split enforced by the engine.** Verified against OpenMW mwlua source:
   - *Reads* work anywhere: stats, inventories (`countOf/find/findAll/getAll`),
     records, GMSTs, spells lists, factions, disposition.
   - *Mutations on other actors are global-only*: `setBarterGold`,
     `ActorSpells:add/remove/clear`, item `remove/split/moveInto`,
     `world.createRecord/createObject`, owner/faction setters, and the stat
     setters (`AttributeStat.base`, `SkillStat.base`, `DynamicStat.base`,
     `LevelStat.current` — all settable, "value modification is delayed").
   - So: **PLAYER script = UI + reads + planning; GLOBAL script = controller.**
     They communicate via `core.sendGlobalEvent(name, table)` (GLOBAL script
     receives it in `eventHandlers[name]`, same pattern alchemy-helper uses).
     NPC identity crosses the boundary as RefId (`actor.id`); the global side
     resolves it with `world.getObjectsByRecordId`.
3. **Mutations execute in local context wherever possible.** A stat/item change is
   safest when applied by the affected actor's own script (self), so the global
   controller's preferred pattern is: receive request → send an event to the
   target's local script → that script mutates self. Global-only APIs (record
   creation, item spawn/`moveInto`) stay in the global script; everything else
   routes through the holder. Player-visible messages are always rendered by the
   PLAYER script — global/local scripts report via events, never directly.
   Exact event names and signatures are implementation details.

## GMSTs used (all via `core.getGMST`, vanilla values shown for reference only)

| GMST | Vanilla | Used by |
|---|---|---|
| `fFatigueBase` / `fFatigueMult` | 1.25 / 0.25 | fatigueTerm → barter, cast chance |
| `fRepairAmountMult` | 3.0 | downtime repair amount |
| `fRepairMult` | 0.5 | merchant repair cost |
| `iTrainingMod` | 100 | training base cost (Level Up) |
| `iAlchemyMod` | 20 | potion base cost (downtime alchemy) |
| `fPotionStrengthMult` | 1.0 | effective potion strength |
| `fPotionT1MagMult` / `fPotionT1DurMult` | — | potion magnitude/duration from vanilla formula |
| `fEffectCostMult` | 1.0 | spell cost → cast chance (Teach Spells) |

## New files

```
scripts/follower-utils/
  player.lua            # existing; grows: new topics, downtime trigger, UI
  global.lua            # NEW (GLOBAL context): controller — orchestrates via
                        #   events; owns global-only ops (record creation, item
                        #   spawn/moveInto)
  npc-local.lua         # NEW (NPC local context): repairs items in own inventory
                        #   on event; fires merchant-repair event when activated by player
  barter.lua            # NEW: pure formulas (fatigueTerm, barterOffer), unit-testable
  castchance.lua        # NEW: pure spell cast-chance port, unit-testable
  autocalc.lua          # existing, reused as-is
  player-events.lua     # existing; timePassed already fires for wait/rest/travel
  test-barter.lua       # NEW: standalone self-tests (pattern of test-autocalc.lua)
tools/make_esp.py       # extend: 3 new topics + companion-gated INFOs
l10n/FollowerUtils/en.yaml  # extend
follower-utils.omwscripts   # add GLOBAL + NPC lines
```

`omwscripts` becomes:

```
GLOBAL:    scripts/follower-utils/global.lua
PLAYER:    scripts/follower-utils/player.lua
NPC:       scripts/follower-utils/npc-local.lua
```

---

## Feature specs

### 1. Inspect — topic `tell me about yourself`

Read-only; no global script needed.

- ESP: new Topic + INFO gated on `companion >= 1` (same pattern as FollowerStatsInfo).
- PLAYER handler reuses `buildData()`/actual-stat readers from the existing report,
  plus:
  - **Birthsign**: NOT on NpcRecord (verified in `types/npc.cpp`). Derive it from
    the spellbook: index all Power-type spells from `core.magic.spells.records`
    (`spell.type == core.magic.SPELL_TYPE.Power`), intersect with
    `types.Actor.spells(npc)`. Vanilla has exactly 12 powers = the 12 signs;
    mod-added powers would list every match. (NOTE: `birthsignbindings.cpp`
    exists on master but is not mounted on any package — do not rely on it.)
  - **Factions**: `types.NPC.getFactions(actor)` + `getFactionRank(actor, faction)`
    (NPCs: primary faction only — fine for followers). Rank display name from the
    Faction record's rank list.
- Output: `ui.showMessage` in-dialogue (proven pattern), same line format as the
  existing report.

### 2. Teach Spells — topic `teach spell`

- Eligibility (computed in PLAYER context):
  - player knows it: iterate `types.Actor.spells(selfObj)`;
  - NPC doesn't: `types.Actor.spells(npc)[spellId] == nil`;
  - **cast chance ≥ 50** — port of `MWMechanics::SpellUtil::getSpellSuccessChance`
    (verified in spellutil.cpp) into `castchance.lua`: per effect
    `x = max(1,dur) * 0.1*baseCost * 0.5*(magMin+magMax) + area*0.05*baseCost`
    (`×1.5` if target range, `× fEffectCostMult`; no min-clamp on magnitudes,
    min-duration only when not AppliedOnce); track the effect minimizing
    `2*schoolSkill - x`; then
    `chance = (lowestSchoolSkill - spellMagickaCost + castBonus + 0.2*willpower + 0.1*luck) * fatigueTerm`,
    floored at 0, gates in engine order (silence → type → magicka check → always-succeeds).
    All inputs from live API data (spell records, effect `baseCost`/school,
    NPC modified stats).
- Selection UI: `ui.create` list in PLAYER context (alchemy-helper proves this
  works without menu scripts or external deps). Rows = eligible spells; click →
  global event with NPC RefId + spell id.
- GLOBAL controller: resolve NPC, send event to the NPC's local script;
  `npc-local.lua` adds the spell to **self** (`ActorSpells:add` is self-permitted)
  and reports back via event; PLAYER renders the "I learned X" message.

### 3. Follower Barter — `barter.lua` (shared module)

Pure port of Research:Trading_and_Services, parameterized per DESIGN.md:

```lua
fatigueTerm(actorStats) = fFatigueBase - fFatigueMult * (1 - normFatigue)   -- GMSTs live
-- normFatigue = current/max (clamped >= 0; 1 if max == 0)

barterOffer(side, basePrice, buying) where side = {
    disposition,  -- clamped int 0..100; DESIGN: assume 40 when simulating for an NPC
    mercantile, luck, personality,   -- a specific NPC's stats, or defaults 35/40/40
    fatigueTerm }
a=min(merc,100) b=min(0.1*luck,10) c=min(0.2*personality,10)  -- customer side
d=min(merc,100) e=min(0.1*luck,10) f=min(0.2*personality,10)  -- NPC side
pcTerm  = (disposition - 50 + a + b + c) * pcFatigueTerm
npcTerm = (d + e + f) * npcFatigueTerm
buyTerm  = 0.01 * (100 - 0.5*(pcTerm - npcTerm))
sellTerm = 0.01 * (50  - 0.5*(npcTerm - pcTerm))
x = buying and buyTerm or math.min(buyTerm, sellTerm)
offer = x < 1 and int(x*basePrice) or basePrice + int((x-1)*basePrice)
return max(1, offer)
```

Player side uses the player's real stats (mercantile/luck/personality from
`types.Actor.stats`, fatigue live). Two ready-made "sides" helpers:
`playerSide()` and `npcSide(npcStatsOrDefaults)`. Unit-tested in test-barter.lua
against hand-computed cases (incl. the x<1 / x>=1 branches).

### 4. Automatic Downtime Behaviors

Trigger: existing `playerEvents.on('timePassed', fn)` — already covers wait, rest,
and travel fast-forward. On fire, PLAYER script builds a plan and sends ONE global
event per action type (global executes; keeps all mutation code in one place).

**Action selection** (per DESIGN): a follower may do repair or alchemy; if they
qualify for both, pick the action with the larger `skill - minSkill` margin.

#### 4a. Repair

Settings (module-local defaults, no settings UI yet — ponytail: add when asked):
`repairsPerHour=2`, `repairThreshold=0.9`, `minArmorerSkill=30`.

Plan (PLAYER, reads only):
1. Qualifying followers: armorer base ≥ 30 AND own ≥1 Repair item
   (`inventory:getAll(types.Repair)`), not dead.
2. Repair list: for each party member (player + qualifying followers),
   `types.Actor.getEquipment(actor)` → items where
   `ItemData.durability < maxDur * repairThreshold` (i.e. below 90% of max by
   default), sorted most-damaged first.
3. Order followers by armorer desc; per follower, up to `repairsPerHour * hours`
   items (0 = unlimited): one item each round — tool = their lowest-uses Repair
   item, amount = `fRepairAmountMult * hammerQuality * effArmorer/100 * effArmorer/2`,
   `effArmorer = armorer + luck/10 + strength/10` (live stats), evict item once
   its durability reaches `maxDur * repairThreshold`.

Execute: `ItemData.condition` is writable from local context (user-confirmed), so
no global script needed:
- Player's own items: repaired directly by player.lua.
- Follower items: PLAYER sends an event to each follower with its per-item plan;
  `npc-local.lua` (NPC local context) applies condition gains and tool use
  consumption on its own inventory.

#### 4b. Alchemy

Settings: `potionsPerHour=1`, `minAlchemySkill=30`, `potionsCost=0.5`, `potionStock=10`.

Plan (PLAYER, reads only):
- Qualifying: alchemy base ≥ 30 AND own an Apparatus (`inventory:getAll(types.Apparatus)`).
- Effective strength `x = (alchemy + int/10 + luck/10) * mortarQuality * fPotionStrengthMult`
  (apparatus quality from `ApparatusRecord.quality`).
- Tier by x: <25 Cheap, 25–40 Standard, 40–60 Quality, 60–80 Exclusive, >80 two Exclusives.
- Potion magnitude/duration from the **vanilla single-effect formula** (no hardcoded
  tier table): `magnitude = floor(x/fPotionT1MagMult / baseMagickaCost + 0.5)`,
  `duration = floor(x/fPotionT1DurMult / baseMagickaCost + 0.5)` — effect's
  `baseMagickaCost` from the MagicEffect record (API). Effect ids: `restorehealth`,
  `restoremagicka`, `restorefatigue`.
- Stock check per DESIGN: count each party member's potions whose
  `PotionRecord.effects` include the effect id (`inventory:getAll(types.Potion)` →
  record lookup); fill lowest-stock first, health → magicka (only members with a
  magic-school major skill) → fatigue; stop when everything is at `potionStock`.
- Cost per potion: `potionsCost * int(iAlchemyMod * x)` — paid from the NPC's own
  barter gold (`getBarterGold`); skip potions they can't afford.

Execute (GLOBAL): for each planned potion:
1. **Verified API facts** (master source, this session):
   - `types.Potion.createRecordDraft(table)` reads ONLY name/model/icon/mwscript/
     weight/value/effects/isAutocalc (+ optional `template` record). **No `id`
     field** — a templated draft would keep the template's id and clobber it on
     insert. So: blank draft, all fields set; `world.createRecord(draft)` assigns
     the id (returned record has `.id`).
   - Effect entries: `{ id=<MagicEffect RefId>, range=0|1|2, area=, magnitudeMin=,
     magnitudeMax=, duration= }`.
   - MagicEffect records: `core.magic.effects.record('restorehealth')` → `.baseCost`
     (NOT baseMagickaCost), `.name`, `.school`, flags. Vanilla formula:
     mag = floor((x/fPotionT1MagMult)/baseCost + 0.5), dur likewise with
     fPotionT1DurMult; nullified if ≤ 0.
   - `types.Apparatus` exists (`.quality`).
   - Dedupe across sessions by exact record NAME (deterministic:
     "FollowerUtils <Tier> Potion of <Effect>") — scan `types.Potion.records`
     before creating; no storage package needed in GLOBAL.
   - Affordability checked in GLOBAL (`getBarterGold` is global-permitted); the
     maker's local script pays via fuPay (self setBarterGold).
2. `world.createObject(recordId, n)` → `item:moveInto(types.Actor.inventory(dest))`
   (both global-only; no local equivalent). Model/icon:
   `m/misc_potion_<tier>_01.nif` / `m/tx_potion_<tier>_01.tga` (vanilla visual set).
3. Gold: event to the NPC's local script → `setBarterGold(self, gold - cost)`.

### 5. Shopping — repair at merchants

- Merchant detection: `types.NPC.record(npc).servicesOffered.Repair` (verified:
  readonly property on NPC/creature record types, `types/actor.hpp`; autocalc NPCs
  fall back to their class's services; keys per `ServiceNames`: "Repair",
  "Training", "Barter", ...).
- **Verified: engine handlers vs script events** (`components/lua/scriptscontainer.hpp`):
  the returned table uses `engineHandlers = { onActivated=..., onLoad=... }` for
  ENGINE events and `eventHandlers = { Name=... }` for script-to-script
  `sendEvent`s. Local `onActivated(actor)` receives the activating LObject
  (engineevents.cpp). npc-local.lua returns both tables; player.lua already did.
- `types.NPC.getDisposition(merchant, player)` works from GLOBAL: verifyPlayer
  compares ptrs, so a player GObject is accepted.
- **Trigger**: when the player activates an NPC, `npc-local.lua` (attached to
  every NPC) fires a global event; if the NPC's record has
  `servicesOffered.Repair`, the shopping-repair flow runs. (User decision: fire on
  activation of a relevant NPC.)
- Cost per item (Research:Merchant repair): `p = max(1, basePrice)`,
  `r = max(1, int(maxDur/p))`, `x = int((maxDur - dur)/r)`, `x = int(fRepairMult * x)`,
  `cost = barterOffer(merchantSide, x, buying)` — merchant's real stats for npcTerm,
  player side per DESIGN (this is the player paying; use player's real terms).
- Who pays: DESIGN says followers spend their own gold when *they* use services —
  each follower repairs their own sub-threshold gear from their own barter gold if
  they can afford it; message box summarizes who paid what / who couldn't.
- Execution: GLOBAL prices + checks affordability (`getBarterGold` is
  global-permitted), then each owner's local script does both mutations on self:
  `fuRepairFull { items=[{id,max}], pay }` → repair-apply.applyFull (condition =
  max, no tool use) + barter-gold deduction. Player-owned gear goes to
  player.lua's own fuRepairFull handler. Summary message: global sends
  `{ key=, args= }` via FollowerUtilsMessage; PLAYER renders l10n.
- **Gold-wallet caveat** (verified in source): `mGoldPool` defaults to 0 and is
  only populated by service windows (trade/training/dialogue/repair GUIs). A
  follower's pool is whatever the mod deposited (e.g. Follower Barter payouts);
  if it's 0, shopping repair reports "too expensive" — expected behavior.

### 6. Level Up — topic `fund their training`

Gate: NPC level < player level (`types.Actor.stats.level(...).current`).

Cost (PLAYER, via barter.lua):
- Per major/minor skill s of the NPC's class: `baseCost_s = int(skillBase(s) * iTrainingMod)`
  (skill base from live stats; per the wiki note, base value avoids the drain exploit).
- `total = barterOffer(npcSide(npc), 10 * avg(baseCost_s), buying)`.

Dialogue flow: first use → NPC states total + per-skill breakdown (`showMessage`);
second use (confirm topic or re-pick) with player gold ≥ total → proceed.

Apply: player pays from own gold (self, PLAYER context); the GLOBAL controller
then sends the full new-stat table to the NPC's local script, which applies it to
**self** — local-context modification is the safest path (user decision):
1. **Ratios, no persistence**: for every stat s,
   `ratio_s = currentBase_s / autoCalc_s(currentLevel)` — recomputed each level-up
   from live data (self-healing; nothing stored).
2. `newLevel = level + 1`; `target_s = autoCalc_s(newLevel) * ratio_s`
   (autocalc.lua with the same data table, level bumped).
3. Round **away from the autocalculated baseline**: `ratio >= 1 → ceil`, else `floor`.
4. `npc-local.lua` writes on self: `AttributeStat.base` (8), `SkillStat.base`
   (27), derived vitals via `DynamicStat.base` (health/magicka/fatigue — magicka
   as unrounded float, like the engine), then `LevelStat.current = newLevel`,
   plus `setBarterGold(self, +total)`. Reports back; PLAYER renders confirmation.

---

## ESP changes (tools/make_esp.py) — DONE

Three more Topic+INFO pairs, each a single INFO gated `companion >= 1` with NO
fallback, so the topic only appears for companions (no Lua-side refusal needed):

| Topic | INFO id | Handler |
|---|---|---|
| `Tell me about yourself` | `FollowerUtilsInspect` | Inspect report |
| `Teach me a spell` | `FollowerUtilsTeach` | eligibility + UI list |
| `Fund my training` | `FollowerUtilsTrain` | cost / confirm flow |

(Shopping repair trigger is activation, not a topic.)

## Verified API notes (master, this session)

- `core.magic.spells`: `.record(id)`, `.records` (ipairs/pairs store — works in
  GLOBAL/LOCAL/PLAYER contexts, unlike `openmw.content` which is LOAD-only),
  `.createRecordDraft`; constants `core.magic.SPELL_TYPE` / `EFFECT_TYPE` / `RANGE`.
- Spell record fields: `id`, `name`, `type` (int vs SPELL_TYPE.*), `cost`
  (magicka cost), `effects[i]` = `{id, affectedSkill, affectedAttribute, range,
  area, magnitudeMin, magnitudeMax, duration, index, effect=<MagicEffect rec>}`;
  MagicEffect record has `school`, `baseCost`, `name`, `hasDuration`, `hasMagnitude`.
- `types.Actor.spells(o)`: ipairs/pairs/#, `[spellId]` lookup, `:add(id)` /
  `:remove(id)` — local scripts may only modify the actor they're attached to
  (self), which is exactly what spell-grant needs from npc-local.lua.
- **Global→player channel**: player script receives LOCAL events sent to the
  player object (`playerObj:sendEvent(name, data)` → `eventHandlers[name]` in
  player.lua). No menu script needed. Implemented as `FollowerUtilsMessage`
  (global.lua `notifyPlayer`).
- Local scripts have an `onActivated` engine handler — the merchant-repair
  trigger hook (data shape to confirm in-game).
- Record ids may surface as strings or RefId userdatas depending on the binding;
  player.lua uses a `rid()` tostring+lower helper for comparisons.
- `core.l10n('FollowerUtils','en')` loads `l10n/FollowerUtils/en.yaml` from VFS
  (mod root); missing keys fall back to the raw key string (no crash). The file
  was MISSING from the scaffold — now created (also fixed the existing stats
  report, which previously printed raw keys).

## l10n — STARTED

`l10n/FollowerUtils/en.yaml` created with all Follower-Stats report keys (the
scaffold was missing the file entirely) + Inspect keys. Remaining: teach-spell
menu/confirm, level-up cost lines, downtime summaries ("X repaired Y", "Z made
N potions"), shopping summary — added as each feature lands.

## Phases (in order; each ships testable)

Target: **OpenMW master** (user decision — assume upstream bindings; handle any
inconsistencies when they surface in testing).

ALL PHASES DONE in code; in-game verification pending for every feature.

1. **De-risk / foundation** — DONE: `global.lua` + `npc-local.lua`, omwscripts
   GLOBAL/NPC lines, `barter.lua` + `castchance.lua` + `test-barter.lua`.
2. **Inspect** — DONE (ESP topic, player handler, birthsign/faction derivation,
   l10n file).
3. **Teach Spells** — DONE (`teach.lua` UI, cast-chance gate, global grant via
   npc-local `fuLearnSpell`).
4. **Level Up** — DONE (`levelup.lua` confirm window; cost = 10×avg training
   via barterOffer; ratio method in npc-local `fuLevelUp`; `test-levelup.lua`).
5. **Downtime repair** — DONE (`downtime.lua` plan on timePassed;
   `repair-plan.lua` pure planner + `test-repair-plan.lua`; execution split
   player-self / follower-local via `repair-apply.lua`).
6. **Downtime alchemy** — DONE (`alchemy-plan.lua` + `test-alchemy-plan.lua`;
   global potion record pipeline, deduped by name; fuPay on maker).
7. **Shopping repair** — DONE (merchant local `onActivated` → global event;
   vanilla merchant-repair pricing with player terms; followers-only per
   DESIGN; fuRepairFull + pay on each owner's local script).
8. **Polish** — DONE: l10n keys complete, README rewritten, package.sh verified,
   all 5 offline test suites pass.

## Resolved decisions (user)

- Target OpenMW **master**; handle binding inconsistencies when testing surfaces them.
- `ItemData.condition` writable from local context → downtime repair executes in
  PLAYER + NPC-local contexts, not global.
- Hammer quality: `RepairRecord.quality` via `types.Repair.record(item)`.
- Shopping trigger: fire an event when the player activates a relevant NPC.
- Potion templates: scan potion records for name-pattern matches instead of
  hardcoding record ids — survives mods that change vanilla potion availability.
- `repairThreshold=0.9` is a fraction of MAX durability remaining — pick up items
  below 90%, evict at ≥90%.

## Remaining probes

None blocking. Stat/gold modifications route through the affected actor's local
script (self context) — no global-context mutation probes needed. Exact event
names and signatures (including the player-activates-NPC hook for the merchant
trigger) are implementation details, decided during phase 1.
