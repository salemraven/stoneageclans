# AI Clan Brain System

**Status:** Implemented. Defense, searcher, raid, **NPC-clan hunting** (Area of Hunt), and **production economy** (WorkRequests) active; strategic pressures drive quotas.  
**Last Updated:** 2026-06-13 (production economy + Living Hut home binding)  
**Hub:** `bible/hunting.md` · **Canon:** `bible.md` §XVI, §XV-A · **Production:** `bible/production_economy.md` · **Dormancy:** `bible/dormancy.md` · **Older off-screen note:** `bible/settlement_sim.md` · **Off-screen balance & modifiers:** `bible/future implementations/off_screen_clan_balance.md`

## Overview

AI controller for NPC clans. It:

- Sets **defender** and **searcher** quotas on the **territory** (land claim or campfire; NPCs self-assign via pull-based model)
- Requires **minimum land claim stock** (10 stone, 10 wood, 10 food) before allowing defenders, unless under alert
- Runs full assignment logic only when clan has **2+ cavemen/clansmen** (single caveman stays free to herd/gather)
- **Player clans:** Baseline **n/4**; **player_defend_ratio** 0 = auto (baseline + drag pool only); **>0** adds **ceil(n × ratio)** into the same **max(baseline, preference, pool)** clamp. Drag clansmen to the **map outside** the claim to grow the pool; drag **inside** to work and shrink it; no NPC raid evaluation on the player from this brain
- **NPC clans:** Can set **raid intent**; raiders discover intent and self-assign via RaidState
- **NPC clans:** Can raise **hunt intent** when **wild prey** (not herdables) is inside the land claim’s **Area of Hunt**; hunters self-assign via `hunt_state` (same pull pattern as raids)
- Tracks resources, threats, strategic state, and alert level

**Location:** `scripts/ai/clan_brain.gd` (RefCounted; no `_process`. Territory node calls `brain.update(delta)` each frame — `land_claim.gd` or `campfire.gd`.)

---

## Clan identity on the brain (planned — design lock)

The ClanBrain is not only quotas and raid math. It also **mirrors the fighting clan**:

| Layer | Rule |
|-------|------|
| **Stats** | Each **core attribute** on the brain = **average** of that core across **clansmen** (male roster). Recompute when membership changes. Do not average derived stats. Spec: [future implementations/character_attributes.md](future%20implementations/character_attributes.md). |
| **Traits** | **Clan traits** = perks from [traits.md](../traits.md) when **≥40%** of weighted clansmen share the id (threshold measured in play). Apply listed bonus **once**, cap **+25%**. Emergent labels (Bold, Timid) are UI-only from core averages, not perks. |
| **Skills** | The brain has its own **skill** list (clan-scale modifiers on defend/raid/hunt pressure and job bias). Skill roster TBD. |
| **Morale bar** | **Clan-level** mood on the brain (bold vs brittle). Drives strategic appetite and ties to future defection/morale systems. **Not** the per-fighter morale / flight bar — see [morale_bar_flight.md](future%20implementations/morale_bar_flight.md). |
| **Buffs / debuffs** | Relics, shrine, events, shame after losses, temporary rally, etc. Stack with averaged stats and quorum traits. |

**UI target:** One clan screen shows the heir, the high seats, the clan traits, morale, buffs and debuffs, and the feud list (one stamped rival), so the player reads the tribe as one character. The seats are a weight on that same average, not a second brain: [future implementations/clan_hierarchy.md](future%20implementations/clan_hierarchy.md). Feud lines live on this brain: [future implementations/clan_feud.md](future%20implementations/clan_feud.md).

**Wiki:** `wiki/terms/clan-brain.md`, `wiki/terms/morale-bar-clan.md`.

**Not implemented** in `clan_brain.gd` yet — today the brain uses pressures, strategic state, and quotas only.

---

**Combat allies:** Friendly-fire rules (same clan, herder/party, shared defend/search claim, player-owned claim ties, `get_my_land_claim()` match) live in **`CombatAllyCheck.is_ally(a, b)`** (`scripts/systems/combat_ally_check.gd`). Perception, hostile index, agro, combat state, hit validation, and retaliation all call it—do not duplicate inline `clan_a == clan_b` checks elsewhere. Call sites use `const CombatAllyCheck = preload("res://scripts/systems/combat_ally_check.gd")` so autoloads/CLI parse before the global class cache is built.

---

## Main loop

- **Territory** calls `clan_brain.update(delta)` every frame.
- Each frame: **alert decay**; for NPC clans (not player-owned, not survival mode): **`_update_raid()`** and **`_update_hunt()`**.
- **Survival mode:** fighters (cavemen + clansmen) **&lt; `SURVIVAL_MODE_THRESHOLD` (2)** → cancel hunt/raid; gather/herd focus only.
- Every **EVALUATION_INTERVAL** (5s):
  1. `_evaluate_clan_state()` — refresh clan members, resources; **evaluate metrics**; update economic weights; update threat and pressures; update defender and searcher assignments
  2. For NPC clans only: `_make_strategic_decisions()` — update strategic state (PEACEFUL/DEFENSIVE/AGGRESSIVE/RAIDING/RECOVERING) and optionally evaluate raid
  3. `_update_land_claim_ratios()` — write `defend_ratio` (defender_quota / fighters) and `search_ratio` to land claim
- **Threat cache** (enemy threat scores) is refreshed every **THREAT_CACHE_INTERVAL** (30s), NPC clans only.

---

## When the brain runs (assignment logic)

- **2+ cavemen/clansmen:** Full evaluation: threat, pressures, defender quota, searcher quota. Single-caveman exception: if not in emergency (player emergency defend or RAID alert), defender quota is 0 and all defenders are evicted so the single caveman can leave to gather/herd.
- **&lt; 2 cavemen:** Defender quota forced to 0, all defenders evicted. When **no breeding females**, searcher_quota = 1 (lone caveman looks for woman); otherwise searcher_quota = 0.

---

## Defense system

### Gates (in order)

1. **Clansmen count:** If `cavemen.size() < 2` and not in emergency, defender_quota = 0 and all defenders evicted.
2. **Minimum stock:** If land claim has &lt; 10 stone, &lt; 10 wood, or &lt; 10 total food (berries + grain + bread), and **alert_level &lt; INTRUDER**, defender_quota = 0 and all defenders evicted. (When alert ≥ INTRUDER, the min-stock gate is skipped so threatened clans can defend even when poor.)
3. **Player emergency defend:** If the player clicked DEFEND on the claim, quota = all fighters until **PLAYER_EMERGENCY_DEFEND_COOLDOWN** (30s) has passed since last intrusion.
4. **RAID alert:** Quota = all fighters.
5. **Otherwise:** **Baseline** `target_defenders = cavemen.size() / 4` (3 workers : 1 defender per block of four). **AI only:** if **INTRUDER ≤ alert &lt; RAID**, `target_defenders = max(baseline, ceil(cavemen.size() * defend_pressure))`. **Player:** after pruning the defender pool, `target_defenders = max(baseline, assigned_defenders.size())` so drag-out extras keep a slot. Clamped to [0, cavemen.size()].

### Assignment

Pull-based. NPCs in **defend_state** `can_enter()` read `land_claim.get_meta("defender_quota")` and `land_claim.assigned_defenders.size()`; if under quota they call `land_claim.add_defender(npc)` and set `defend_target`. Land claim stores `assigned_defenders` and prunes invalid refs.

### Threat and pressure

- **Threat level** (0.0–1.0): From cached enemy threat scores (distance, enemy strength, defender count, alert). Alert adds: INTRUDER +0.1, SKIRMISH +0.3, RAID +0.5.
- **defend_pressure** (AI) starts at BASE_DEFENSE_RATIO (0.2), increased by threat and resource urgency, clamped to MIN_DEFENSE_RATIO (0.1) – MAX_DEFENSE_RATIO (0.6). It scales **extra** defender slots above the **n/4** baseline when alert is INTRUDER or SKIRMISH (not RAID; RAID uses full quota earlier).
- **search_pressure** and **gather_pressure** are set in `_update_pressures()` (metric-driven: +0.3 search when no breeding females; +0.2 gather when food_days_buffer &lt; 2; small clans get higher search pressure).

---

## Alert system

- **AlertLevel:** NONE, INTRUDER, SKIRMISH, RAID.
- **Land claim** calls `clan_brain.on_alert(level)` when intrusion/combat/raid is detected (e.g. `trigger_alert(1)` for INTRUDER, 2 for SKIRMISH, 3 for RAID).
- **on_alert(level):** Updates `last_intrusion_time`; if new level &gt; current, sets `alert_level` and calls `_recalculate_quotas_immediately(level)` (adjust defend_pressure, update defender/searcher assignments, and on RAID: cancel raids, force_defend_all).
- **Decay:** Every **ALERT_DECAY_TIME** (10s), alert steps down: RAID → SKIRMISH → INTRUDER → NONE. On decay, pressures and quotas are recalculated.

---

## Raiding system (NPC clans only)

Pull-based: ClanBrain sets **raid_intent** on the land claim; NPCs in **raid_state** read it and self-organize.

### Raid party (NPC-led formations)

When **`_start_raid`** succeeds, **`_form_raid_party`** picks the first available non-defender fighter as **leader** and assigns up to **`raider_quota − 1`** followers with **`follow_is_ordered`**, **`herder` = leader**, **`PartyCommandUtils`** command context (default FOLLOW), **`HerdManager.register_follower`**, and FSM **`party`**. Followers use the same **`FormationUtils`** slot geometry as player-led squads. **`_complete_raid`** / **`_cancel_raid`** call **`_disband_raid_party`** to clear follow bindings and metas. Instrumentation: **`party_formed`**, **`party_disbanded`**, **`party_formation_tick`** (JSONL when capture is on).

### Raid intent (stored on ClanBrain and duplicated to land_claim meta)

- **state:** RaidState enum: NONE, RECRUITING, ACTIVE, RETREATING
- **target:** Enemy land claim node
- **target_position,** **rally_point:** Vector2
- **raider_quota:** Number of raiders wanted
- **start_time:** For timeouts

### When raids are considered

**Built:** [raid.md](raid.md) is the current raid design: motives `blood`, `theft`, `food`, `thin`, `restless`, one goal each, neighbor list, and a building must fall before a sheltered woman or penned animal can be taken (`raid_motive_picker.gd`). **The score-based list under "Score-based raid evaluation" below is the old system. It no longer decides when a raid starts (`raid_aggression`, `raid_population_pressure` and `raid_opportunity_weight` are leftover variables in `clan_brain.gd`).** It is kept only as history. The blunt "not larger" skip is dropped — a march starts only when the odds gate (opportunity, distance, winnability) says yes. A rival can tip a close call and cannot force a suicide march. Clan aggression comes from fighters' **Bravery** (leader tilt); bold march and timid stay home ([director_locks_2026_10.md](director_locks_2026_10.md) §3, §4, §11).

- Raid evaluation runs for NPC clans that are not in survival mode, including while **DEFENSIVE**. A known neighbor is not the same as being under attack. **alert_level ≥ SKIRMISH** still refuses.
- **RAID_COOLDOWN** (60s) must have passed since last raid start.
- Need at least **MIN_RAID_PARTY_SIZE + 1** cavemen (so at least one can stay to defend).
- **available_for_raid** = cavemen.size() - defender_quota must be ≥ MIN_RAID_PARTY_SIZE (2).

### Score-based raid evaluation

A single **score** is computed from several signals (threshold to start raid = **1.0**):

1. **Food pressure:** If food_ratio &lt; raid_hunger_threshold (0.3), add up to 0.4 from (1 - food_ratio).
2. **Population pressure:** clan_members.size()/10 × raid_population_pressure × 0.3.
3. **Aggression:** raid_aggression × 0.3 (per-clan tunable, 0–1).
4. **Weak enemy:** If `_find_weak_enemy()` returns a claim (enemy within RAID_DISTANCE_MAX, not too strong vs our available raiders), add raid_opportunity_weight (0.4).
5. **Strategic state:** AGGRESSIVE +0.2, DEFENSIVE -0.3.

If **score ≥ 1.0** and there is a valid target (weak enemy or best raid target), **raid starts**: raid_intent set to RECRUITING, rally/target/raider_quota filled, intent copied to land_claim meta. Otherwise no raid (e.g. “no_weak_enemy” if score high but no target).

### Raid state machine (_update_raid)

- **RECRUITING:** When `_count_active_raiders()` (NPCs with meta "raid_joined") ≥ MIN_RAID_PARTY_SIZE, switch to ACTIVE. If 30s pass without enough raiders, cancel raid (recruitment_timeout).
- **ACTIVE:** If enemy fighters at target = 0, switch to RETREATING. If raider count &lt; MIN_RAID_PARTY_SIZE, cancel (raiders_lost).
- **RETREATING:** After 60s total raid time, complete raid (timeout). Intent cleared, strategic_state = RECOVERING.
- **Target invalid:** Complete raid (target_destroyed).

### NPC raid API (NPCs call these)

- `should_npc_raid(npc)` — true if raid state ≠ NONE, npc valid, not in assigned_defenders, and raider count &lt; raider_quota.
- `npc_join_raid(npc)` / `npc_leave_raid(npc)` — set/remove meta "raid_joined".
- `get_raid_intent()`, `get_raid_target_position()`, `get_raid_rally_point()` — for RaidState movement/engagement.

### Raid constants

- MIN_RAID_PARTY_SIZE = 2, MAX_RAID_PARTY_SIZE = 8, MIN_DEFENDERS_DURING_RAID = 0.3, RAID_COOLDOWN = 60s, RAID_DISTANCE_MAX = 1500.

---

## Hunting system (NPC clans only)

How the party hunts, aims, thrusts, and butchers is **`bible/hunting.md`**. This section is only when a clan is allowed to start.

Player-led warbands already use RTS **Peace / Agro / Hunt** stances separately (see **`bible/Phase4/raiding_hunting.md`**). This section is **AI clans**:

- **What gets hunted:** Only wild NPC types classified as **`WildRole.PREY`** in **`NPCConfig.wild_npc_profiles`** — currently **`deer`** and **`mammoth`**. **`NPCConfig.is_ai_hunt_prey_type(npc_type)`** is the gate (single source of truth).
- **What does *not* get hunted by ClanBrain parties:** **`sheep`**, **`goat`**, and **`woman`** use **`WildRole.NONE`** plus **`herdable: true`**. Cavemen recruit them via **`herd_wildnpc`** (`searcher_quota`), **not** via `hunt_intent`.
- **Area of Hunt (AOH):** Each **Land Claim** owns a circular **`AreaOfHunt`** (wider than the claim footprint). Wild bodies that pass **`LandClaim._is_huntable_wild_in_aoh()`** append to **`get_huntables_in_aoh()`**. That helper requires PREY-type + excludes same-clan stamped wildlife.
- **Opportunity evaluation:** ClanBrain **`_evaluate_hunt_opportunity()`** (NPC clans, not mid-raid/skirmish, meat/hide pressure, cooldown, enough free fighters) reads **`territory.get_huntables_in_aoh()`**, picks nearest valid prey, and calls **`_start_hunt()`** → **`hunt_intent`** mirrored on **`land_claim` meta** for **`hunt_state`**.
- **Player clan:** ClanBrain skips hunt/raid party logic when **`player_owned`** (RTS player drives hunting).

Pull-based recap: ClanBrain stores **intent + quotas** on the territory; **never** micromanages which exact NPC hunts — **`hunt_state.can_enter()`** checks **`should_npc_hunt(npc)`**, quota, defenders, ordered-follow, etc.

---

## Strategic state (NPC clans)

- **StrategicState:** PEACEFUL, DEFENSIVE, AGGRESSIVE, RAIDING, RECOVERING.
- **Transitions** (in `_make_strategic_decisions`): Driven by alert_level and threat_level. Don’t leave RAIDING unless under SKIRMISH+; don’t leave RECOVERING for 30s after raid. Otherwise: alert ≥ RAID → DEFENSIVE; threat &gt; 0.6 → DEFENSIVE; threat &gt; 0.3 and cavemen &gt; 3 → AGGRESSIVE, else DEFENSIVE; else PEACEFUL.
- **Raid evaluation** runs only when state is PEACEFUL or AGGRESSIVE.

---

## Resource status

- **resource_status** dict: keys "wood", "stone", "fiber", "berries". Each value: `{ "current", "target", "critical" }` (e.g. wood: 50 target, 10 critical).
- Filled from **land claim inventory** in `_refresh_resource_status()` (each evaluation).
- **Food for defend gate** uses land claim inventory: berries + grain + bread total ≥ MIN_FOOD_FOR_DEFEND (10).
- Helpers: `get_gathering_priorities()`, `get_most_needed_resource()`, `_calculate_food_ratio()`, `_calculate_resource_urgency()`.

---

## Clan metrics (metric-driven quota updates)

ClanBrain populates **clan_metrics** each evaluation cycle; these drive quota and weight updates.

| Metric | Description |
|--------|-------------|
| population | Total clan members (cavemen + clansmen + women + animals) |
| breeding_females | Women in clan |
| food_total | All edible food items in land claim inventory (`ResourceData.EDIBLE_FOOD_TYPES`) |
| food_days_buffer | **Land claim inventory days** (do not say pantry): `ClanFoodBuffer` — kcal in claim ÷ daily kcal need; meta matches `calories_days_buffer` |
| calories_in_storage | Total kcal in land claim food inventory |
| calories_daily_need | Sum of daily kcal need for roster / live members |
| calories_days_buffer | **Same as `food_days_buffer`** (alias on claim meta + JSONL) |
| herd_value | Women + sheep + goats in clan |
| building_count | Buildings (non-claim) with same clan_name |
| recent_losses | From land_claim meta "recent_herd_losses" (future: increment on herd steal) |

**economic_priority_weights** (0.0–1.0) are stored on land claim for FSM/job selection: food_weight, resource_weight, build_weight, herd_weight. ClanBrain sets them from metrics (e.g. food_weight = 1.2 when food_days_buffer &lt; 2; herd_weight = 1.0 when no breeding females and population ≥ 1).

---

## Searcher assignments

- **searcher_quota** and **defenders_can_search** are set on the land claim.
- While **RAIDING** or **alert ≥ SKIRMISH**, searcher_quota = 0, defenders_can_search = false.
- Otherwise: target_searchers from `ceil(cavemen.size() * search_pressure)`, at least 1 (and at least 2 when cavemen ≥ 2), clamped to cavemen.size(). **defenders_can_search** = true when cavemen.size() ≤ 3.
- NPCs in **herd_wildnpc** (and related logic) read searcher_quota and defenders_can_search to self-assign.

---

## Enemy / threat evaluation

- **nearby_enemy_claims:** Land claims with different clan_name within **THREAT_DISTANCE_MAX** (2000). Refreshed each evaluation.
- **cached_threats:** Per enemy claim, threat score and last_updated. Refreshed every THREAT_CACHE_INTERVAL (30s) via `_refresh_threat_cache()`.
- **Threat score** (_evaluate_enemy_threat): Distance factor (0.4), enemy strength ratio (0.3), enemy defender ratio (0.2), plus 0.1 if alert ≥ SKIRMISH. Sum clamped 0–1.
- **threat_level:** Sum of cached threat scores, plus alert bonus, clamped 0–1.

---

## Land claim role

The **land claim** is the interface between ClanBrain and NPCs. It stores quotas and pools, reports alerts, and generates jobs.

### Ownership and update

- **Owns ClanBrain** — Initialized in `_initialize_clan_brain()`; land claim holds `clan_brain` (RefCounted).
- **Calls** `clan_brain.update(delta)` every frame in `_process()` (skipped when decaying).

### Alert reporting (land claim → ClanBrain)

NPCs detect intruders/combat locally; land claim escalates to ClanBrain:

| Method | Level | When called |
|--------|-------|-------------|
| `report_intruder()` | INTRUDER (1) | Enemy (caveman/clansman from other clan or player) enters claim; 1 intruder |
| `report_skirmish()` | SKIRMISH (2) | Combat started in claim area |
| `report_raid()` | RAID (3) | 2+ intruders, or building attacked |

Each calls `trigger_alert(level)` (throttled 0.5s per level) → `clan_brain.on_alert(level)`.

**Source:** `npc_base._check_land_claim_intrusion()` — when intruders in claim: `report_raid()` if 2+, else `report_intruder()`.

### Quotas and pools (ClanBrain → land claim meta)

| Meta / property | Set by | Read by |
|-----------------|--------|---------|
| `defender_quota` | ClanBrain `_update_defender_assignments()` | defend_state `can_enter()` |
| `searcher_quota` | ClanBrain `_update_searcher_assignments()` or single-caveman branch | herd_wildnpc_state `can_enter()` |
| `defenders_can_search` | ClanBrain | herd_wildnpc_state (defenders can search when quota full if true) |
| `raid_intent` | ClanBrain `_start_raid()` | raid_state (via clan_brain.get_raid_intent) |
| `hunt_intent` | ClanBrain `_start_hunt()` | hunt_state (`get_hunt_intent()`, rally, prey reference) |
| `economic_priority_weights` | ClanBrain `_update_economic_weights()` | Future FSM/job selection |

### Defender/searcher pools (land claim)

- **assigned_defenders** — Array of NPCs currently defending. NPCs call `add_defender(npc)` / `remove_defender(npc)`.
- **assigned_searchers** — Array of NPCs currently searching. NPCs call `add_searcher(npc)`.
- **should_i_defend(npc)** — Returns false if over quota; NPCs self-evict. Lazy eviction.
- **should_i_search(npc)** — Same for searchers.

### Job generation (land claim → NPCs)

| Method | Job type | Pulled by |
|--------|----------|-----------|
| `generate_gather_job(worker)` | Gather (PickUp from resource, Deposit to claim) | gather_state |
| `generate_craft_job(worker)` | Craft (PickUp stone, KnapTask, Deposit blade) | craft_state |

Land claim also has `reserve_items(worker, items)`, `release_items(worker)` for production jobs (prevents PickUp race).

### Other land claim APIs

- `get_clan_brain()`, `get_threat_level()`, `get_strategic_state()`, `is_raiding()`, `get_clan_strength()`, `get_clan_brain_debug()` — delegate to ClanBrain.
- `start_player_emergency_defend()` — Player clicked DEFEND; calls `clan_brain.start_player_emergency_defend()`.

### Campfire (same brain, nomadic mode)

**Campfire** is in group `land_claims` and runs the **same** `ClanBrain` script as the flag. `initialize()` detects `Campfire` and sets `brain_mode = "nomadic"`. **Single writer** for `defender_quota` meta: only ClanBrain (or `_update_player_defender_quota` refresh after UI/drag). **Player preference:** `player_defend_ratio` on the territory — **0** = auto (baseline **n/4** slots + drag pool); **>0** = `ceil(n * ratio)` combined with baseline and pool via `max(...)`. **Alerts:** `trigger_alert` / `report_intruder` / `report_skirmish` / `report_raid` mirror the flag so intrusions notify `clan_brain.on_alert`. Enemy **campfires** are included in `_refresh_nearby_enemies` (duck-typed territory nodes in `land_claims`).

**Nomadic tuning** (when `brain_mode == "nomadic"`):

| Area | Effect |
|------|--------|
| Economic weights | ↑ herd (+35%), ↑ resource gather (+15%), ↓ build (−55%) |
| Role pressures | ↓ defend (−45%), ↑ search (+20%), ↑ gather (+10%) |

**Nomad Mode relocation** (moving the physical campfire) is **not** a ClanBrain eval — it is implemented on **`campfire.gd`**: wood/food burn timer, AI low-resource timer, player **ABANDON CAMP**, panic → march → new fire. See **`bible/camp_relocation.md`**. Wood burn pauses while `nomad_state != NONE`.

**Headless tests:** `bash tools/run_nomad_mode_test.sh` (bundled in `run_ultimate_npc_clanbrain_test.sh` and `run_earlygame_verify.sh`).

---

## NPC tasks and decisions

NPCs do **not** receive direct orders. They read quotas and intent from the land claim (and ClanBrain) and self-assign via FSM `can_enter()`.

### FSM state flow (pull-based)

1. FSM evaluates states by **priority** (highest valid `can_enter()` wins).
2. States read **land claim meta** (defender_quota, searcher_quota, raid_intent, hunt_intent) or **ClanBrain** (should_npc_raid, should_npc_hunt, get_raid_intent, get_hunt_intent).
3. If under quota, NPC calls `add_defender(npc)` / `add_searcher(npc)` and enters state.
4. On exit, NPC calls `remove_defender(npc)` / `remove_searcher(npc)` (except when transitioning to combat).

### Defend state (priority **3.0** default; **11.0** if trait `protective` or `guardian`)

Default matches cavemen: gather (~4–6), search (5.5), work (7–10), and herd_wildnpc (11.5) all **beat** defend so the clan works first; quota still fills when those states cannot `can_enter`.

| Check | Action |
|-------|--------|
| caveman or clansman | Required |
| `defender_quota` | Read from `claim.get_meta("defender_quota", 0)` |
| `current_count < quota` | Self-assign via `claim.add_defender(npc)`, set `defend_target` |
| In state: `should_i_defend(npc)` | Self-evict if over quota |

**File:** `scripts/npc/states/defend_state.gd`

### Herd (search) state (herd_wildnpc, priority 11.5–12.0)

| Check | Action |
|-------|--------|
| caveman or clansman | Required |
| Same-clan land claim | Required |
| `searcher_quota` | Read from `claim.get_meta("searcher_quota", 1)` |
| `current_count < quota` or (defenders_can_search and is_defender) | Self-assign via `claim.add_searcher(npc)` |
| Inventory not full | Block if &gt;65% full (configurable) |
| Distance from claim | Block if &gt;90% of herd_max_distance |

**File:** `scripts/npc/states/herd_wildnpc_state.gd`

### Raid state (priority 8.5)

| Check | Action |
|-------|--------|
| caveman or clansman | Required |
| Not follow_is_ordered | Required |
| Not defending (defend_target) | Block |
| `clan_brain.is_raiding()` | Required |
| `clan_brain.should_npc_raid(npc)` | True = under raider_quota, not defender |

**File:** `scripts/npc/states/raid_state.gd` — reads raid_intent, rally_point, target_position from clan_brain.

### Hunt state (priority ~`priority_hunt` from `NPCConfig`; between raid and combat)

| Check | Action |
|-------|--------|
| caveman or clansman | Required |
| Not `follow_is_ordered` (unless hunt butcher meta — see codebase) | See `hunt_state.gd` |
| Not defending | Block when `defend_target` set |
| `clan_brain.is_hunting()` | Required |
| `clan_brain.should_npc_hunt(npc)` | True when under hunter quota |

**Targets:** Hunt intent **`target`** is always **PREY-role** wildlife (deer/mammoth today). Sheep/goats are **never** valid AoH hunt targets for ClanBrain. One party, one animal, and the rest of the fight: **`bible/hunting.md`**.

**File:** `scripts/npc/states/hunt_state.gd`.

### Economic jobs (TaskRunner, not FSM state selection)

| State | Job source | Pull |
|-------|------------|------|
| gather_state | `land_claim.generate_gather_job(npc)` | `_try_pull_gather_job()` |
| craft_state | `land_claim.generate_craft_job(npc)` | `_try_pull_craft_job()` |
| work_at_building_state | `building.generate_job(npc)` | `_try_pull_job()` from same-clan buildings |

Jobs are **pulled** by NPCs when entering state; no ClanBrain or land claim pushes jobs.

### NPC → land claim (alert reporting)

- **npc_base** `_check_land_claim_intrusion()` — When enemies (other-clan cavemen/clansmen or player) in claim: calls `my_claim.report_intruder()` (1 intruder) or `my_claim.report_raid()` (2+ intruders).

### Priority order (FSM, approximate)

Combat (12.0) &gt; Herd/search (11.5–12.0) &gt; Defend if protective/guardian (11.0) &gt; Raid (8.5) &gt; Hunt (~9.x, `NPCConfig.priority_hunt`) &gt; Reproduction (8.0) &gt; Work at building (7–10) &gt; Search (5.5) &gt; Gather (4–6) &gt; **Defend default (3.0)** &gt; Craft (2–12) &gt; Wander (0.01–12). Following (herd with herder) overrides raid; combat has highest priority.

---

## Integration summary

- **Land claim** owns ClanBrain, stores quotas and pools, reports alerts, generates gather/craft jobs.
- **ClanBrain** sets quotas, raid_intent, **hunt_intent** (when prey in AoH), economic_priority_weights; never assigns specific NPCs.
- **NPCs** read quotas and intent, self-assign to defend/search/raid; pull jobs from land claim and buildings.

---

## Key constants (in script)

| Constant | Value | Purpose |
|----------|--------|--------|
| MIN_CLANSMEN_FOR_BRAIN | 2 | Full defender/searcher logic only when 2+ cavemen |
| MIN_STONE_FOR_DEFEND | 10 | Min stone in claim to allow defenders (unless alert) |
| MIN_WOOD_FOR_DEFEND | 10 | Min wood in claim to allow defenders (unless alert) |
| MIN_FOOD_FOR_DEFEND | 10 | Min total food (berries+grain+bread) in claim |
| EVALUATION_INTERVAL | 5.0 | Seconds between full state evaluations |
| THREAT_CACHE_INTERVAL | 30.0 | Seconds between threat cache refresh |
| THREAT_DISTANCE_MAX | 2000.0 | Max distance to consider enemy claims |
| BASE_DEFENSE_RATIO / MIN / MAX | 0.2 / 0.1 / 0.6 | defend_pressure bounds |
| ALERT_DECAY_TIME | 10.0 | Seconds before alert level decays one step |
| PLAYER_EMERGENCY_DEFEND_COOLDOWN | 30.0 | Seconds with no intrusion before releasing player-forced defend |
| MIN_RAID_PARTY_SIZE | 2 | Minimum raiders to start/continue raid |
| MAX_RAID_PARTY_SIZE | 8 | Max raiders in party |
| RAID_COOLDOWN | 60.0 | Seconds between raid starts |
| RAID_DISTANCE_MAX | 1500.0 | Max distance to consider raid targets |
| FOOD_PER_DAY_PROXY | 2.0 | Fallback when `calories_daily_need` is 0 (legacy item-count proxy) |

---

## Public / debug API (summary)

- **State:** `get_clan_members()`, `get_fighters()`, `get_threat_level()`, `get_strategic_state()`, `get_defend_ratio()`, `get_search_ratio()`, `get_gather_ratio()`, `get_resource_status()`, `get_debug_info()`.
- **Defense:** `get_defender_quota()`, `get_current_defender_count()`, `needs_more_defenders()`, `is_defender_slot_available()`, `force_defend_all()`, `start_player_emergency_defend()`.
- **Raids:** `is_raiding()`, `get_raid_state()`, `get_raid_intent()`, `should_npc_raid(npc)`, `npc_join_raid(npc)`, `npc_leave_raid(npc)`, `get_raid_target_position()`, `get_raid_rally_point()`.
- **Hunts:** `is_hunting()`, `get_hunt_intent()`, `should_npc_hunt(npc)`, `npc_join_hunt(npc)`, `npc_leave_hunt(npc)` (mirror raid pull pattern).
- **Searchers:** `get_searcher_quota()`, `get_current_searcher_count()`, `needs_more_searchers()`, `is_searcher_slot_available()`.
- **Resources:** `is_resource_critical(name)`, `needs_resources()`, `get_gathering_priorities()`, `get_most_needed_resource()`.
- **Production:** `has_pending_work_request()`, `claim_work_request(npc)`, `complete_work_request(id)`, `release_work_request(id, reason)`.

---

## Production economy (Tier 1 + Tier 2)

**Full spec:** [production_economy.md](production_economy.md)

On **established campfires** (not marching) and **settled land claims**, every **`allocation_eval_interval`** eval cycles (~15s default):

1. **`_evaluate_resource_allocation()`** — cleanup expired WorkRequests, issue pickup requests for ready passive output, refresh abundance ratios, select chains, issue delivery requests.
2. Women in **`production_work`** FSM state claim PENDING requests and run TaskRunner jobs from the target building.
3. After work, **`OccupationSystem.restore_home_living_hut()`** returns the woman to her assigned Living Hut.

**Tier 1 campfire:** Oven + Drying Rack allowed; bread/leather WorkRequests run when camp is idle. Meat still passively cooks on the fire.

**Milestones on campfire:** 10 stone → Oven; 3 hide → Drying Rack (AI). Farm/Dairy/Living Hut milestones remain land-claim only.

**JSONL:** `production_allocation_eval`, `work_request_*`, `production_output`, `campfire_passive_cooked` (see production_economy.md).

---

## References

- **ClanBrain:** `scripts/ai/clan_brain.gd`
- **Land claim (ownership, update, alerts):** `scripts/land_claim.gd`
- **Defend state (pull-based):** `scripts/npc/states/defend_state.gd`
- **Raid state (pull-based):** `scripts/npc/states/raid_state.gd`
- **Hunt state / AoH prey filter:** `scripts/npc/states/hunt_state.gd`, **`NPCConfig.is_ai_hunt_prey_type()`**, `scripts/land_claim.gd`
- **Player hunt HUD & deer behavior:** `bible/Phase4/raiding_hunting.md`
- **Combat / agro:** `bible/AgroGuide.md`, `scripts/npc/states/combat_state.gd`
