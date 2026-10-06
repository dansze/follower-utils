# Follower Utils

OpenMW Lua mod that adds a **"Follower Stats"** dialogue topic to every NPC.
Used on an active companion, the NPC recites their auto-calculated stats — what
the Construction Set's *Autocalculate* checkbox would produce at their current
level — and flags any difference from their actual base stats.

The same auto-calc engine powers the planned **Level Up** feature (see
[DESIGN.md](DESIGN.md)).

## Requirements

- OpenMW 0.51+ (Lua API with `types.NPC` record access)
- Morrowind (vanilla skill set; mod-added skills are not reported)

## Installation

1. Unzip `follower-utils.zip` into your OpenMW **Data Files** folder. This
   installs:
   - `FollowerUtils.esp` — the dialogue topic + companion gating
   - `follower-utils.omwscripts` — Lua script manifest
   - `scripts/follower-utils/` — the Lua scripts
   - `l10n/FollowerUtils/en.yaml` — localizable strings
2. In the OpenMW launcher, **enable `FollowerUtils.esp`** (it must be loaded
   for the topic to exist). No other configuration is needed.

## How it works

### The ESP (static, no scripting)

`FollowerUtils.esp` defines one dialogue topic, *Follower Stats* (type
Topic), with two responses:

| INFO record | Condition | Result |
|---|---|---|
| `FollowerStatsInfo` | `Local companion >= 1` on the NPC's script | Fires the Lua report |
| `FollowerStatsRefusal` | *(none — fallback)* | Static line: "I am not your companion." |

The engine picks the first matching response in order, so:

- **Companion** (their local script has `companion >= 1`, e.g. vanilla
  Tribunal/TR mercenaries or any mod that uses the standard variable) → the
  report fires.
- **Non-companion** → the refusal line is spoken by the engine itself; no Lua
  runs at all.

Companion detection deliberately lives in the ESP condition, not Lua:
`openmw.world` (global script access to local variables) is unavailable in the
PLAYER context where dialogue handlers run.

### The Lua (dynamic report)

`scripts/follower-utils/player.lua` (PLAYER context):

1. `onLoad` + lazily on every dialogue event: `types.Player.addTopic(...)` so
   *Follower Stats* appears in every NPC's topic list.
2. On `DialogueResponse` for the report INFO, it:
   - reads the NPC's race and class records (attribute/skill bonuses, favored
     attributes, major/minor skills, specialization),
   - runs `scripts/follower-utils/autocalc.lua`, a line-for-line port of
     OpenMW's C++ `autoCalculateAttributes` / `autoCalculateSkills`
     (`apps/openmw/mwclass/npc.cpp`), including IEEE 754 round-half-to-even,
   - reads `fNPCbaseMagickaMult` live via `core.getGMST(...)` so the magicka
     formula matches the engine even if a mod changes the GMST,
   - compares the result against the NPC's actual **base** stats (`.base`, not
     `.modified` — magic effects don't count) for all 8 attributes, 3 derived
     vitals, and 27 vanilla skills,
   - shows a message box with per-stat lines: plain value when matching,
     `actual (auto-calculated: N)` when differing, plus a summary line.

The report header also states the NPC's *Autocalculate* flag, so you can see
whether their stats were ever set by auto-calc in the first place.

## Player events

`scripts/follower-utils/player-events.lua` detects out-of-play time passage,
which OpenMW has no Lua event for, and is already wired into `player.lua`:

```lua
local events = require('scripts.follower-utils.player-events')
events.on('timePassed', function(hours) ... end)  -- wait / rest / travel time
```

Detection: waiting advances game time 1h per 1/60s and exterior travel
fast-forwards whole hours, so a >30-game-minute jump between frames means time
passed out-of-play. The total (wait + rest + travel) is reported once when
normal time flow resumes; detection is a single `core.getGameTime()` compare
per frame.

## Localization

All user-visible strings live in `l10n/FollowerUtils/en.yaml` (ICU
MessageFormat). To add a language:

1. Copy `en.yaml` to `l10n/FollowerUtils/<lang>.yaml`.
2. Translate every key. The `stat_name_*` keys are the display names of the 8
   attributes, 3 vitals, and 27 skills — translate these for natural language
   ("Long Blade" vs. "LongBlade").
3. In `player.lua`, change `core.l10n('FollowerUtils', 'en')` to load the new
   locale (or keep `'en'` as fallback; OpenMW falls back per-key).

Keys used:

| Key | Purpose |
|---|---|
| `report_header` | First line: name, level, race, class, autocalc flag |
| `report_attributes` / `report_derived` / `report_skills` | Section headers |
| `stat_line` | Matching stat: `{name}: {value}` |
| `stat_diff` | Differing stat: `{name}: {actual} (auto-calculated: {auto})` |
| `report_summary` | `{matching} of {total} stats match...` |
| `stat_name_*` | 38 display names (8 attrs + 3 vitals + 27 skills) |

The two static ESP lines ("You ask me about my abilities." / "I am not your
companion.") are baked into the ESP. If you localize them, edit the constants
at the top of `tools/make_esp.py` and regenerate (below).

## Building

```sh
./package.sh            # -> dist/follower-utils.zip
python3 tools/make_esp.py out.esp   # standalone ESP regeneration
lua scripts/follower-utils/test-autocalc.lua   # self-test the formula port
```

- `tools/make_esp.py` generates the ESP from scratch (no Construction Set
  needed). The binary layout is verified against `Morrowind.esm` and OpenMW's
  `esm3` loaders; run `esmtool -t DIAL dump FollowerUtils.esp` (and `-t INFO`)
  to sanity check any generated file.
- `test-autocalc.lua` checks the auto-calc port against hand-computed values
  for a level-6 male Redguard Warrior (all 8 attributes, 3 vitals, and all 27
  skills).

## Notes & limitations

- **Vanilla skills only.** The 27-skill table is hardcoded in `player.lua`
  (no skill record store is accessible from the PLAYER context). NPCs with
  mod-added skills get a report that omits those skills.
- **Companion variable convention.** Gating uses the standard local script
  variable `companion` (Tribunal/TR mercenaries and most follower mods use it).
  A follower mod using a different variable won't trigger the report; add its
  INFO condition in the ESP if needed.
- **Base stats only.** The comparison uses `.base`; temporary effects, poisons,
  or blessings are ignored by design.

## Roadmap

See [DESIGN.md](DESIGN.md) for the **Level Up** feature: a *fund training*
topic where the NPC names a price (10× average major/minor training cost,
reduced by mercantile), and on payment their level rises with auto-calc stats
plus preserved percentage differences. It reuses `autocalc.lua` directly.
