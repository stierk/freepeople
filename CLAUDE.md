# CLAUDE.md

*Freisassen* — a self-organizing village economy simulation in **Godot 4.6** (Mobile renderer,
landscape; package `de.strierk.freisassen`). Autonomous inhabitants pick professions, build, run
production chains, trade on a decentralized market, eat, and can starve. Survive by keeping the
population above zero. Entry scene: `scenes/main/Main.tscn`.

> **This file is the always-in-context map** — Claude Code auto-loads it every session, so keep it
> short. It holds the architecture map, conventions, and the canonical **Story & Setting** (the
> fiction lives here). For deep mechanics & current state read
> [`docs/GAME_DESIGN.md`](docs/GAME_DESIGN.md) (not auto-loaded — open on demand); planned but
> not-yet-implemented changes live in [`docs/BACKLOG.md`](docs/BACKLOG.md). README covers the
> Android build.

## Story & Setting

Freisassen takes place in a low-fantasy medieval frontier settlement called **Commonhurst**. This
section is the canonical fiction — `story-keeper` judges every change against it; other docs and
agent prompts should point here rather than restate it.

**The player is the Crown.** Commonhurst's inhabitants are literally Freisassen — free tenants
bound to no lord: the Crown is constitutionally incapable of commanding any of them directly. This
isn't backstory (no
escape-from-tyranny narrative) — it's a structural rule that mirrors the simulation's actual
design: the player never hires, fires, relocates, or routes an individual. The Crown governs only
through uniform policy that applies to a good, a building type, or the settlement as a whole —
never to a named inhabitant.

**Litmus test:** a change is in-fiction if it's a rule applied uniformly (a new subsidy/tariff, a
price cap, a building permit, a zoning rule, ...). It's a violation if it targets one named
inhabitant specifically, no matter how it's implemented. Concrete hard-no's:
- Forcing a specific inhabitant's profession/job assignment directly.
- Forcibly relocating or demolishing an occupied hut.
- Directing a specific inhabitant's movement or actions (click-to-command).

**Tone: hopeful nation-building, under a deliberately narrow hand.** The Crown's reach is limited
by design — foresight, not micromanagement, is the player's real skill. A starvation death is
framed as a **systemic foresight failure** (policy arrived too late, or was misjudged), not random
bad luck or an individually "deserved" outcome — this keeps the Crown accountable and keeps the
tone from turning arbitrarily cruel.

**Design pillars.** The litmus test above says what is forbidden; these say what the game *is*.
`story-keeper` scores every plan and diff against each one (pass / strain / fail) and records
rulings in [`docs/DECISIONS.md`](docs/DECISIONS.md). Tone and wording for in-game text →
[`docs/VOICE.md`](docs/VOICE.md).

1. **Foresight over micromanagement.** Does it reward acting *early* on a read of the system, rather
   than reacting to a single inhabitant or a single tick? Early policy must measurably beat late
   policy (`tools/foresight.ps1` guards this).
2. **The Crown pulls levers, never people.** Is every new power a uniform rule on a good, a building
   type or the settlement? (The litmus test, restated positively.)
3. **Emergence over scripting.** Does behaviour arise from Freisassen responding to prices, scarcity
   and policy — rather than from a scripted event, quest or hard-coded outcome?
4. **Failure is systemic.** When it goes wrong, can the player trace it to a policy or a missed
   signal? No random-disaster deaths, no cruelty for its own sake.
5. **Legible economy.** Can the player observe cause and effect (prices, flows, stock) well enough
   to learn? A mechanic that can't be read is a coin flip, not foresight.
6. **Narrow hand, hopeful tone.** Does it keep the Crown's reach small and the mood
   nation-building rather than grim or power-fantasy?

**Glossary** (canonical terms — use consistently in docs, agent prompts and in-game text; `tools/lint_vocab.py` flags drift):

| Term | Refers to |
|---|---|
| **the Crown** | The player. |
| **Crown treasury** | `GlobalInventory.gold` — the shared gold pool. |
| **Freisassen** | The inhabitants (`InhabitantData`) — autonomous by constitutional design, not by circumstance. Singular: **Freisasse**. |
| **Subsidy / Tariff** | `PolicyData.subsidy[good]` — a positive per-unit top-up (subsidy) or negative deduction (tariff) on a good, paid to/from the Crown treasury. Global, applies to every exchange. |
| **Basic income** | `PolicyData.basic_income` — a flat daily Crown payment to every Freisasse (settlement's safety net against a death spiral); a negative value instead levies a flat daily head tax on every Freisasse into the Crown treasury, uniform and not scaled to individual income. |
| **Local tax** | `TradeData.daily_tax` — a flat daily head tax, but only ever read from the **Treasury** (`BuildingManager.get_daily_tax`); the field also exists on Storage Yard/Granary but isn't read there, so it has no effect. Mechanically identical to a negative Basic income (same per-inhabitant, capped-by-own-gold deduction into the Crown treasury) — the difference is reach, not shape: this lever needs a player-built Treasury, negative Basic income doesn't. Still legitimate: uniform per building/settlement, not targeted at an individual. |
| **Commonhurst** | The settlement itself. No further lore (region, calendar, neighbors) is established — keep it that way unless a specific feature needs it. |

## Architecture (autoloads, in `scripts/autoload/`, registered in `project.godot [autoload]`)

| Autoload | Responsibility |
|---|---|
| `WorldGrid` | 64×64 tile map, terrain, roads + emergent desire paths, A* pathing, crops, resource regen |
| `GameState` | Inhabitant roster, population count, spawning, `game_over` signal |
| `SimulationManager` | Master tick loop + inhabitant FSM; time/speed, hunger, farming, gathering — the big one |
| `BuildingManager` | Building instances, profession↔building mapping, trade-building set, maintenance |
| `EconomyManager` | Rolling production/consumption flow tracker; delegates profession choice to a swappable `ProfessionStrategy` (M35) |
| `MarketManager` | Decentralized exchanges (+ `scripts/data/market_exchange.gd`), matching, pricing — M36 (⚠ unverified) replaced consignment with a double-auction order book |
| `SaveLoadManager` | Serialize/restore world, buildings, inhabitants, market, gold |
| `RunRecorder` | Per-run KPI CSV + events JSONL under `user://runs` |
| `GlobalInventory` | Aggregate community stock + UI change notifications |
| `TurboRunner` | Dev-only headless fast-forward test harness (`--turbo=<days>`); inert in normal play |

Data model (`scripts/data/`): `goods.gd` (`GoodType`: WOOD, PLANKS, STONE, FOOD, GRAIN, FLOUR),
`building_def.gd` (`BuildingType`) with `.tres` in `resources/data/building_defs/`,
`inhabitant_data.gd` (profession, state machine, inventory cap 10 + food reserve 2, gold, hunger;
M37: `home_building_id` is the *workplace*, `house_id` the House they sleep in + `pantry_food`),
`tile_data.gd` (terrain/path/crop enums). UI in `scenes/ui/`, agent visuals in `scenes/agents/`.

**Profession strategies (`scripts/economy/`, M35):** profession choice is the most decisive mechanic
in the sim, so it sits behind `ProfessionStrategy` and can be swapped with `--turbo-strategy=<name>`
(default `urgency` = `strategy_urgency.gd`, the M34 algorithm). Benchmark candidates against a fixed
seed set with `tools/bench.ps1`; results accumulate in `user://runs/bench.csv`. `profession_scores`
(pull) and `is_good_scarce` (hold) read one signal and **must stay in the same strategy** — splitting
them reintroduces the pull/hold disagreement M34 fixed. Details →
**[`docs/GAME_DESIGN.md` §9](docs/GAME_DESIGN.md#9-persistence--telemetry)**.

**Order book (`scripts/data/market_order.gd`, `scripts/economy/reservation_pricing.gd`, M36 —
accepted; it is the baseline, not under review).** Villagers post
resting SELL/BUY orders priced from `MarketHistory.recent_deal_price` (a *market* anchor — pricing
off an inhabitant's own last sale compounds into a runaway, see the milestone log). `_match` is a
**priority ladder, not price priority**: two villagers trade first even when the Crown is cheaper,
and only then does the Crown act as buyer/seller of last resort — otherwise its starting stock
makes it the counterparty to literally everything. Judge changes on **population and deaths**, with
`p2p_share` read alongside, never alone: it looks fine in a settlement too small to trade. Details →
**[`docs/GAME_DESIGN.md` §11, M36](docs/GAME_DESIGN.md)**.

**Evolutionary traits (M28):** every inhabitant spawns with six random `[0,1]` traits, each with
exactly one benefit and one drawback — Speed (+move speed / +food need), Strength (+carry capacity
/ -move speed), Frugality (-food need / -gather yield), Diligence (+work speed / +hunger-on-miss),
Resilience (+starvation tolerance / -work speed), Greed (+sell margin / +food-purchase premium,
reuses the existing `margin` field). Fields/formulas in `inhabitant_data.gd`; full table and
future-reproduction notes → **[`docs/GAME_DESIGN.md` §12](docs/GAME_DESIGN.md#12-evolutionary-traits-m28)**.

## Issue → PR pipeline

`/ship-issue <n>` (`.claude/skills/ship-issue/`) plans an issue against the pillars (`story-keeper`,
plan mode → `VERDICT`), implements on an `issue-<n>-*` branch, then runs `tools/check.py`:
`smoke` (fresh run + old-save load, script errors), `gate` (3 seeds × 100 days vs
`tools/gate_baseline.json`, population + deaths), `foresight` (early beats late — pillar 1);
`tools/lint_vocab.py` guards the glossary. It opens a PR and never merges. Rulings accumulate in
`docs/DECISIONS.md`. Issues use `.github/ISSUE_TEMPLATE/feature.yml` (names the Crown lever).

## Conventions

- **GDScript**, typed variables. Inline comments and in-game display strings are both **English**
  (comments were translated from German in M30 — see the milestone log).
- **Save compatibility:** enums (`GoodType`, `BuildingType`, `State`, `CropStage`, …) are serialized as
  ints. **Only append** new enum values — never reorder or insert (see the note in `goods.gd`).
- Features are tagged with milestone markers `Mxx` (M7–M35) in comments; grep them to trace when/why
  a system was added. A milestone log is in `docs/GAME_DESIGN.md`.
- Tuning constants live at the top of their manager (`SimulationManager` holds most balance values:
  `DAY_LENGTH_SECONDS`, crop timers, hunger/starvation, market margins, repair, throttles).
  **Exception (M35):** a profession strategy's constants live in the strategy class, not in
  `EconomyManager` — they *are* the algorithm, and leaving them behind would make a second strategy
  silently inherit the first one's tuning.
- **`class_name` needs a project scan.** `.godot/` is gitignored, so after adding a script with a new
  `class_name` a headless run fails with "Could not find type X" until
  `godot --headless --path <project> --import` has been run once.
