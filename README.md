# Follower Utils

OpenMW Lua mod that makes your companions useful. Features:

- **Follower Stats** — dialogue topic: the NPC recites their auto-calculated
  stats (what the CS *Autocalculate* checkbox would produce) and flags any
  difference from their actual base stats.
- **Inspect** — dialogue topic: full stat sheet (attributes, vitals, skills,
  birthsign, faction).
- **Teach Spells** — dialogue topic: pick a spell you know; the follower learns
  it if they have ≥50% cast chance with their live stats.
- **Level Up** — dialogue topic (*fund their training*): pay 10× the average
  major/minor training cost (barter-priced) and the follower gains a level with
  auto-calc stats, preserving your percentage differences from baseline.
- **Downtime behaviors** — while you wait/rest/travel, followers keep gear in
  shape (armorer ≥30 + repair tool) and brew potions (alchemy ≥30 + apparatus)
  for the party, paying from their own barter gold.
- **Shopping repair** — talk to a merchant who offers Repair: your followers'
  sub-threshold gear is fully repaired at the vanilla merchant price (barter-
  priced with your real terms), each follower paying from their own barter
  gold if they can afford it. Your own gear uses the vanilla merchant window.

All prices use the vanilla barter-offer formula with live GMSTs and live actor
stats — no hardcoded vanilla values. See [DESIGN.md](DESIGN.md) for design and
[PLAN.md](PLAN.md) for implementation notes and verified API facts.

## Requirements

- OpenMW 0.52+ (tested against master-era Lua bindings; `openmw.types` record
  access, `world.createRecord`, local-script engine handlers)
- Morrowind (vanilla skill set; mod-added skills are omitted from reports)
- [OpenMW-UIToolkit](https://github.com/EnderWiggin/OpenMW-UIToolkit) — the
  teach-spell list and fund-training confirm windows are toolkit windows so
  they match the base-game styling. Install it as a sibling Data Files entry.
  Without it those two windows are disabled (an in-game notice is shown); the
  rest of the mod still works.
- Follower Detection Util (optional) — source of follower status for gating
  the dialogue topics. Without it the gate falls back to each NPC's own
  `companion` local variable.

## Installation

1. Unzip `follower-utils.zip` into your OpenMW **Data Files** folder. This
   installs:
   - `FollowerUtils.esp` — dialogue topics + companion gating
   - `follower-utils.omwscripts` — Lua script manifest (GLOBAL + PLAYER + NPC)
   - `scripts/follower-utils/` — the Lua scripts
   - `l10n/FollowerUtils/en.yaml` — localizable strings
2. In the OpenMW launcher, **enable `FollowerUtils.esp`** (it must be loaded
   for the topics to exist). No other configuration is needed.

## How it works

### Architecture: three script contexts

| Context | Script | Role |
|---|---|---|
| PLAYER | `player.lua` | UI, all reads/planning, all user-visible messages |
| GLOBAL | `global.lua` | Controller; the only place that may create records and spawn/move items |
| NPC-local | `npc-local.lua` | Attached to every NPC; applies stat/gold/item mutations **on self** |

Mutations are safest from the affected actor's own local context, so the flow
is: PLAYER (or the merchant's own local script) sends a global event → GLOBAL
orchestrates and forwards work orders to each affected actor's local script →
that script mutates itself. Player-visible messages are always rendered by the
PLAYER script (GLOBAL reports via an event carrying text or an l10n key).

### The ESP (static, no scripting)

`FollowerUtils.esp` defines four dialogue topics: *Follower Stats*,
*Tell me about yourself*, *Teach me a spell*, *Fund my training*. The stats
topic has a fallback; the feature topics are single INFOs gated on
`Local companion >= 1` (no fallback — they simply don't appear for
non-companions):

| INFO record | Condition | Result |
|---|---|---|
| `FollowerStatsInfo` / `FollowerUtilsInspect` / `FollowerUtilsTeach` / `FollowerUtilsTrain` | `Local companion >= 1` | Fires the Lua handler |
| `FollowerStatsRefusal` | *(none — fallback for the stats topic)* | Static "I am not your companion." line |

Companion detection deliberately lives in the ESP condition, not Lua: local
script variables are not readable from the PLAYER context.

### Feature notes

- **Auto-calc** (`autocalc.lua`): line-for-line port of OpenMW's C++
  `autoCalculateAttributes` / `autoCalculateSkills`, including IEEE 754
  round-half-to-even; `fNPCbaseMagickaMult` read live via `core.getGMST`.
- **Teach Spells** (`castchance.lua`): vanilla spell cast-chance port
  (lowest skill vs. cost, per-effect cost × `fEffectCostMult`, fatigue term).
  Eligible = ≥50%. The grant is applied by the follower's own local script
  (`ActorSpells:add` on self).
- **Level Up** (`levelup.lua`): ratios are non-persistent — each level-up
  recomputes `currentBase / autoCalc(level)` per stat, applies it to
  `autoCalc(newLevel)`, and rounds away from the baseline. Attributes first,
  then derived vitals (the engine's own INT→magicka / S-W-A-E→fatigue
  recalculation is overridden with the ratio values), level last.
- **Downtime** (`downtime.lua`, `repair-plan.lua`, `alchemy-plan.lua`):
  triggered by `player-events.lua`'s `timePassed` (>30 game-minute jump).
  A follower that qualifies for both repair and alchemy does the one it
  exceeds the minimum skill for the most (DESIGN). Repair: shared party item
  list, most damaged first, followers in armorer order, worst tool consumed
  per op, `fRepairAmountMult * quality * effArmorer/100 * effArmorer/2` per op.
  Alchemy: effective strength `(alc + int/10 + luck/10) * apparatusQuality *
  fPotionStrengthMult`; magnitude/duration from the vanilla single-effect
  formula with live MagicEffect `baseCost`; tier (Cheap/Standard/Quality/
  Exclusive, two of them above 80) sets the item's name/model; stock is kept
  per party member per effect (health → magicka for magic-major members →
  fatigue), lowest stock first. Potion records are created once (deduped by
  deterministic name) and reused.
- **Shopping repair**: the merchant's own local script fires on player
  activation when its record offers `Repair`. GLOBAL prices each item with the
  vanilla merchant-repair formula (`p=max(1,value)`, `r=max(1,int(maxDur/p))`,
  `x=int(fRepairMult*int((maxDur-dur)/r))`, barter-priced with the player's
  real terms and the merchant's real stats), checks each owner's barter gold,
  and dispatches repair+payment to the owners' local scripts.

### Barter pricing ("Follower Barter")

`barter.lua` is a pure port of the Research wiki barter function. Per DESIGN,
NPCs have no disposition — 40 is assumed when simulating NPC-side trade;
service prices against a specific NPC use that NPC's real stats for the
npcTerm. Used by Level Up (training cost) and Shopping repair (merchant
prices).

## Player events

`scripts/follower-utils/player-events.lua` detects out-of-play time passage
(wait / rest / travel fast-forward), which OpenMW has no Lua event for: a
>30-game-minute jump between `onFrame` ticks, reported once as
`timePassed(hours)` when normal flow resumes.

## Localization

All user-visible strings live in `l10n/FollowerUtils/en.yaml` (ICU
MessageFormat). To add a language, copy it to `<lang>.yaml`, translate, and
point `core.l10n('FollowerUtils', ...)` at the new locale in the scripts that
render text (`player.lua`; the GLOBAL script sends l10n keys for the PLAYER
script to render). The `stat_name_*` keys are display names for the 8
attributes, 3 vitals, and 27 skills.

The static ESP refusal lines are baked into the ESP; edit the constants in
`tools/make_esp.py` and regenerate if you localize them.

## Building & testing

```sh
./package.sh                          # -> dist/follower-utils.zip
python3 tools/make_esp.py out.esp     # standalone ESP regeneration
lua scripts/follower-utils/test-autocalc.lua
lua scripts/follower-utils/test-barter.lua
lua scripts/follower-utils/test-levelup.lua
lua scripts/follower-utils/test-repair-plan.lua
lua scripts/follower-utils/test-alchemy-plan.lua
```

- `tools/make_esp.py` generates the ESP from scratch (no Construction Set).
  Sanity check with `esmtool -t DIAL dump FollowerUtils.esp` (and `-t INFO`).
- The `test-*.lua` files are standalone offline self-tests for the pure
  formula ports (auto-calc, barter, cast chance, repair planning, alchemy
  planning) — no game required.

## Notes & limitations

- **Vanilla skills only** in stat reports (27-skill table; mod-added skills
  are omitted).
- **Companion variable convention.** Gating uses the standard local script
  variable `companion` (Tribunal/TR mercenaries and most follower mods).
- **Gold wallet = barter gold.** Followers spend from their barter-gold pool,
  which the engine only fills during service windows. In practice the mod
  deposits it when followers earn money; until then shopping/downtime
  alchemy may report "can't afford" — by design.
- **Potion records persist** in the world database (deduped by name); a finite
  set per effect × tier, no unbounded growth.
- Downtime settings (`repairsPerHour`, `repairThreshold`, `minArmorerSkill`,
  `potionsPerHour`, `minAlchemySkill`, `potionsCost`, `potionStock`) are
  module-local defaults in `downtime.lua` — no settings UI yet.
