# Raid Mechanic — Stone Age Clans

**Status:** NPC raids use motive + goal evaluation (`raid_motive_picker.gd`, `clan_brain.gd`). Score-based start is **removed.**  
**Last Updated:** 2026-11-04  
**Locked (2026-10-13, refined 2026-11-04); odds gate built:** there is no blunt “more men than us, never raid” rule. A bigger camp can be hit when the odds look good. A march still starts only when the brain thinks it can win (opportunity, distance, winnability) via `RaidMotivePicker.evaluate_odds_gate`. How often a clan raids comes from its fighters' **Bravery** (mean core, leader tilt → aggression / `raid_temper`). Bold men march; timid stay home. Raiders break off when the party's nerve breaks. Details: [director_locks_2026_10.md](director_locks_2026_10.md) §3, §4, and §11.  
**Grudge expiry (2026-10-31, code shipped):** blood and theft no longer expire on a timer. They stay open until answered (`ClanFeud` lines on ClanBrain). The names that outlive the pressure live in [story_data.md](story_data.md) §8. The 60-second gap between raids is unchanged.  
**Feud target (2026-11-04, code shipped):** if several bloods are open, march on the worst kill score among neighbors they can beat. One death still answers the oldest blood. Stamped rival = worst open score. [director_locks_2026_10.md](director_locks_2026_10.md) §11.  
**Odds gate (2026-11-04, code shipped):** the brain starts a raid or a blood feud only when it thinks it can win. Opportunity, distance, and winnability weigh more than the feud. A rival can tip a close call. A rival cannot force a suicide march. Blunt `outnumbered` skip is retired (`bad_odds` when nobody passes). The old score table stays retired. Cutoff knobs live in `DEFAULT_TUNE` / ClanBrainTuningConfig — measure in play.  
**Related:** `bible/hunting.md`, `bible/trade.md` (neighbor list is the road; trade is not built), [story_data.md](story_data.md)

---

## Overview

Raiding is an **offensive clan action**: fighters leave their territory, march to an enemy claim, work a **goal**, and return home. It uses a **pull-based** model: the ClanBrain sets **raid intent** (motive + goal); NPCs discover it and self-assign via RaidState. No score bar — the first matching **motive** in a fixed list wins.

**Who raids:**
- **NPC clans:** Full raid logic (evaluate → recruit → march → engage → retreat).
- **Player clans:** No automatic raids. Player can lead a hostile party (weapon equipped + Follow/Guard) to raid manually.

---

## Architecture

```
ClanBrain (WHEN to raid)          RaidState (HOW to raid)
        │                                    │
        ├─ _evaluate_raid_opportunity()       ├─ ASSEMBLING → rally point
        ├─ _start_raid(target)               ├─ MOVING → target claim
        ├─ raid_intent (state, target,       ├─ ENGAGING → combat
        │   rally_point, raider_quota)       └─ RETREATING → home
        └─ _update_raid() (state machine)
```

- **ClanBrain** decides *when* to raid (`RaidMotivePicker.pick` after hard stops), forms the party, and maintains raid intent.
- **RaidState** walks the leader. Each tick it reads the brain. It does not keep a second march.
- A man is on the raid only if the brain picked him. `should_npc_raid` is not a second door.

---

## Motives and goals (current)

One raid has one motive and one goal. The first motive that is fully true wins. The others do not add points, and they do not cancel it. A neighbor merely existing is not a reason to march.

The target comes from `get_neighbor_claims()` (the same list as defense and, later, trade). Equal size may be attacked. The blunt “never larger” skip is retired. A bigger camp can be hit when the odds look good (weak, shamed, or short of defenders). A smaller camp is left alone when the march is long or the fight looks like a loss. See the odds gate below.

### Hard stops

If any of these is true, no motive is considered. Each prints one `RAID_SKIP` and stays quiet until that fact changes.

| Skip | Rule |
|------|------|
| `too_few` | Fewer than 6 living fighters. Corpses are not a warband. That clan hunts. |
| `bad_odds` | No listed neighbor passes the odds gate (winnability / distance / opportunity). Replaces retired blunt `outnumbered`. |
| `alert` | Someone is already fighting us. |
| `hunting` | A hunt is still out. |
| `cooldown` | Less than 60 seconds since the **last raid ended** (not since it started). |
| `no_prize` | Motive needs food, a matching theft prize, or a thin goal the target can supply — and no listed neighbor has it. |
| `trade` | The only camp we could hit is one a trade group is already walking to. Reserved. Trade is not built. |

A clan with one or two fighters never reaches this. Survival mode keeps them on the hunt.

Clan morale under 30 still calls off a raid that has already started.

### Motives, in order

| Order | Why | When it is true | Who they hit |
|-------|-----|-----------------|--------------|
| 1 | `blood` | A named neighbor killed our people, and that neighbor passes the odds gate. The grudge stays open until answered (below) even when the gate says no. It does not expire on a timer. Morale is at least 30. The 60-second cooldown still blocks a new raid from starting. | If several bloods pass the gate, the neighbor with the **worst open score**. If the worst rival fails the gate, skip them. Do not suicide. |
| 2 | `theft` | A named neighbor took a woman or an animal (`stole` wrong recorded **when the prize is taken**, not when she crosses the claim edge). Stays open until answered, even if the odds gate says no today. Morale is at least 30. | That neighbor, if they pass the odds gate and still hold the matching prize (`has_woman` / `has_animal`). Else `no_prize`. |
| 3 | `food` | The pantry is under the hunger line and the warband is intact. The 3-day comfort bar does not apply. Morale is at least 30. | Closest listed neighbor who passes the odds gate **and** `has_food`. Else `no_prize`. |
| 4 | `thin` | We are not hungry. Morale is at least 50. A listed neighbor has half our living fighters or fewer. | That thin camp (must also pass the odds gate), for **our** sharpest need (women short of Living Hut slots, else animals short of Animal pen slots, else food) if they can supply it. Else `no_prize`. |
| 5 | `restless` | Pantry has at least 3 days. Morale is at least 70. A long quiet stretch with no fight and no march. | Closest listed neighbor who passes the odds gate. |

Blood and theft live on per-neighbor **feud lines** (`scripts/ai/clan_feud.gd`): open flags, kill counts both ways, last **3** death pairs. They do not expire on a timer. The player-facing names of the deed-doers, kept after this pressure clears, are a rival mark in [story_data.md](story_data.md) §8. Restless reads the last time we fought or marched. The **score** is their kills of us minus our kills of them; the worst open score is the stamped rival.

**Answered (2026-10-31).** Several deeds can be open. Names remain after the pressure clears.

- **Blood** clears when your clan kills one of their fighters, or the named killer is already dead. One returned death answers the oldest open blood. Marching uses the worst score, so the clan they march on and the blood a death answers can be two different neighbors.
- Answering a blood shames the loser and emboldens the winner on the clan screen. How big and how long is not chosen. The cooldown below still applies. [future implementations/clan_feud.md](future%20implementations/clan_feud.md).
- **Theft** clears when they no longer hold that woman or animal, or you take a matching prize back.
- The cooldown row above still waits 60 seconds after a raid **ends** before another can start. An open grudge is not a raid every minute.

### Goals

The motive picks the goal. The party does not switch goals at the camp. If the goal is impossible, they go home.

| Motive | Goal | Done when |
|--------|------|-----------|
| `food` | Take food | After the leader has entered the target claim once: store empty, or every living raider **in range** has no room left in his inventory (not one man, not before arrival). The gather deposit line does not stop him. |
| `theft` of a woman | Take women | Snapshot **one woman** from the chosen Living Hut (or one loose woman if no hut). Herd only listed prizes via `try_begin_raid_capture` (HerdManager cap, `_start_herd`, `follow_is_ordered`). Done when every listed prize is `joined` or `lost` and at least one `joined`. |
| `theft` of an animal | Take animals | Snapshot **all** sheep/goats in the chosen Animal pen. Same capture/join rules as women. Code today still uses Farm or Dairy until the pen exists. |
| `blood` | Weaken | Two of their fighters are dead, then leave on purpose. No loot. |
| `thin` | The sharpest need | Short of women, else short of animals, else food. Same done rules. |
| `restless` | Weaken | Two fighter kills, then leave. |

Taking women and animals uses the herd walk. Taking food is carry it home and deposit it. Weakening does not stay to finish the camp.

Morale under 30 still ends the raid if the goal is unfinished. They do not pick a new goal because the first one failed.

### Sheltered women and penned animals

A woman in a building is not raidable. Sheep and goats in an Animal pen are not raidable. The raiders destroy that building. When it falls, the occupants are put on the land claim. Only then can they be herded. Code today still shelters them in a Farm or a Dairy.

One hit is not enough. A damaged building still holds them. They destroy only the building that holds the prize they came for. An empty hut or empty pen is not a target. People and animals already loose on the claim need no building. If the building never falls, they do not pick another building. If the raid breaks before the building falls, the prize stays inside and the goal fails.

A man with `raid_joined` does not enter the herding state, even when he already has someone in hand. Leaving that state does not drop a taken prize. If she was taken and she is no longer following, she is lost and the raid goes home. Once every prize still pending is already following, the walk home starts. The hut stays the job while one of them is still inside it. The raid does not end on the leader stepping inside alone while she is still following. It ends when she has joined, or the follow breaks, or the stall. He does not go looking for the next man. A man in a party does not pick up a wild woman, sheep, or goat on the road. The woman from the land claim is still taken. The march has three beats. Outside the land claim they stop at spear range, throw, step halfway to the edge, throw again, then cross. Inside, they answer a man who is attacking them, and when nobody is attacking they take the goal. The walk home is looser, and slower only when they are carrying someone or the food they came for. A spear that lands names the thrower, on the road and on the walk home, unless he is already on a living man. Who turns is named once, when the spear lands. The leader is not in a formation slot. The men who turn with him are the center of the arc behind him, not the ends. A follower's answer is the slots on either side of his, and it does not stop the leader. The rest keep Follow. They throw from the march if the thrower is inside spear range. They do not leave that state to close, and they do not run back to the land claim. A spear that is already outside spear range when it lands does not start a chase. An aim that has started is not cleared on the first frame past spear range. A road answer does not spend the one interrupt at the doorway. If the hut was the target, it comes back when the answer ends. When he runs, dies, or the aim is over and he is outside spear range, they keep the march or the walk. Her old clan name comes off when she is taken, before anything can read it back, and that clan dying does not take the follow off her. A man on the raid does not leave it to bring a wild woman back, and he does not start a building. A man on the defending land claim drops a fighter who has left that circle and goes back to the edge. A man leading someone home does the same. The fighter is remembered while someone is in hand, because that count is already zero on the step she joins. He drops that man when he is outside the land claim, including after she has joined, and he keeps her. A different man inside the circle can still be fought. He does not pick a new man outside the circle. The camp alert does not step down while an enemy fighter's spear can still reach the land claim.

### Log contract (playtest + console)

One line per fact (mirrored on `PlaytestInstrumentor` where noted): `RAID_SKIP`, `RAID_WRONG` (`stole` written on the **victim** brain at capture), `RAID_CAPTURE` / `RAID_CAPTURE_FAIL`, `RAID_PRIZE`, `RAID_GOAL_FAIL`, `RAID_FOOD`, `RAID_LEADER_GUARD`, plus existing `RAID_START`, `RAID_GOAL`, `RAID_BUILDING_DOWN`, `RAID_GOAL_DONE`.

### Proof gates

- `tools/raid_motive_verify.gd` → `RAID_MOTIVE_OK` (start rules, prize states, food goal, no direct herd in loose capture path).
- `tools/test_raid_party.gd` → the march, the form walk, a full inventory, and the walk home. No world.
- `tools/test_raid_nerve.gd` → `RAID_NERVE_OK` (`raid_joined` fear nudges, Attack/Guard courage, `RAID_BREAK`).
- `tools/test_raid_bravery.gd` → `RAID_BRAVERY_OK` (aggression from Bravery, peaceful skip thin/restless, volunteer filter).
- Headless `--raid-decision-proof` with `--ai-combat-observe` → `RAID_DECISION_PROOF_OK` with `RAID_START why=food` or a real `RAID_SKIP` (not `hungry` / score / `eager_raid`; `no_prize` allowed).
- Headless `--raid-capture-proof` with `--ai-combat-observe` → forced theft `take_women`; must log in order: `RAID_START why=theft goal=take_women`, `RAID_GOAL` (Living Hut), `RAID_BUILDING_DOWN`, `RAID_CAPTURE`, `RAID_WRONG kind=stole`, the captured prize `joined clan` of the raider `(entered herder's land claim)`, `RAID_PRIZE state=joined`, `RAID_GOAL_DONE`, then `RAID_CAPTURE_PROOF_OK`. A different herd joining the defender does not count. Raid leader must not sit in `herd_wildnpc` during the march.

### Temper / Bravery appetite (locks §4)

**Built:** `raid_temper` is derived each evaluate from fighter **Bravery** cores (0–1), tilted by the leader (`aggression_from_braveries` → -1…+1). Log: `RAID_BRAVERY clan=… aggression=… bold=… timid=… volunteers=…`. Bold men (`>= raid_bravery_bold_min`) prefer the march; timid (`<= raid_bravery_timid_max`) stay home. Food, blood, and theft ignore aggression. Peaceful appetite does not open `too_few`, `bad_odds`, `alert`, `hunting`, or `cooldown`.

| Aggression | Optional marches |
|--------|------------------|
| Peaceful (≤ -0.5) | No `restless`. No `thin`. |
| Plain | All five motives as written. |
| Warlike (≥ 0.5) | `restless` after a shorter quiet, and at morale 50 instead of 70. `thin` still means a neighbor who is actually smaller. |

---

## Engine gates (before a motive can fire)

These run in `_evaluate_raid_opportunity()` **before** `RaidMotivePicker.pick`. Failures log `RAID_SKIP` (see **Hard stops** and recruitment skips above).

| Check | Requirement |
|------|-------------|
| Not already raiding | `raid_intent.state == NONE` |
| Not hunting | No active hunt intent |
| Not under attack | `alert_level < SKIRMISH` |
| Cooldown | ≥ 60s since **last raid ended** (`_last_raid_time` set in `_complete_raid` and `_start_raid`) |
| Living fighters | ≥ `RAID_POPULATION_THRESHOLD` (6); else `too_few` |
| Party size | Enough free fighters after `defender_quota` for `MIN_RAID_PARTY_SIZE` |
| Motive | `pick()` returns `ok` with target, `why`, and `goal`; else skip (`no_motive`, `no_prize`, `no_target`, …) |

Target choice is **neighbor list + motive rules + the odds gate**. There is no restored point-score table and no new hard distance cap. Distance is one of the heavy weights inside the gate.

### Odds gate (2026-11-04)

This runs before a motive can start a march, including an unseen raid. The player ordering his own men does not use this gate.

The brain asks three questions, in this order of weight:

1. **Can we win?** Men we can send, after the home guard stays, against the men we expect to meet. A camp with more men can still lose this check if it is shamed, low on morale, or its fighters are already away. A camp with fewer men can still fail it if the trip strips our own defense.
2. **How far?** A longer march is a worse bet. Men are away. The other clan has time. Far alone can make the odds bad.
3. **Is there an opportunity?** A real prize, a weak camp, a shamed camp, defenders already gone. Opportunity makes a winnable fight more attractive. It does not create a fight the first question said no to.

A feud adds weight on that neighbor and can tip a close call. If the first question is no, the feud does not override it. The grudge stays open. They sit, or they hit a different neighbor who does pass the gate.

Cutoffs ship as tunable constants (`raid_odds_*` in `raid_motive_picker.gd` / ClanBrainTuningConfig). Measure them in play. Do not bring back the old weighted raid-score table.

### Removed (do not reintroduce without a design pass)

- **Score-based** raid start (weighted food/population/aggression/weak-enemy table, threshold 1.0).
- **`RAID_MIN_FOOD_DAYS_FOR_RAID`** 3-day hard stop — hunger uses the `food` motive and `raid_hunger_days` tuning instead.
- **`RAID_DISTANCE_MAX`** as the primary target filter — motives use `get_neighbor_claims()` only.

Old design notes: `bible/future implementations/clanbrain_raid_scoring.md`.

---

## Raid intent (ClanBrain → NPCs)

Stored on ClanBrain and duplicated to `land_claim.set_meta("raid_intent")`:

| Field | Description |
|------|-------------|
| `state` | `NONE`, `RECRUITING`, `ACTIVE`, `RETREATING` |
| `why` / `goal` | Motive id and goal id from the picker (e.g. `theft` + `take_women`) |
| `target` | Enemy land claim |
| `target_position` / `rally_point` | March and form-up |
| `raider_quota` | Party size cap |
| `building_target` | Living Hut or Animal pen for capture goals (code today: Farm / Dairy); cleared after `RAID_BUILDING_DOWN` |
| `raid_prizes` | Snapshotted prizes with `pending` / `joined` / `lost` |
| `food_arrived` | Food goal: leader entered target claim at least once |
| `building_down_logged` | One `RAID_BUILDING_DOWN` per chosen building |

---

## Raid state machine (ClanBrain._update_raid)

| State | Advance | Cancel / fail |
|-------|---------|----------------|
| **RECRUITING** | Party leaves claim (`raid_form_left`) → **ACTIVE** | Form-up timeout / no leader → cancel |
| **ACTIVE** | Goal complete, goal failed, or every pending prize is already following → **RETREATING** (`goal_done`, `goal_failed`, `prize_in_hand`, morale call-off) | Too few raiders → cancel; invalid target → complete |
| **RETREATING** | She has joined, or the follow broke, and the leader is inside his land claim → `_complete_raid`. Standing inside the circle at the start of the walk does not end it. If he never arrives, `raid_home_stall_sec` (120) ends it. Follow stays until then. | — |

While **ACTIVE**, capture goals tick building choice, `RAID_BUILDING_DOWN`, `try_begin_raid_capture`, prize states, and food loot. Retreat does **not** mean “camp wiped”; it means the goal finished or failed.

---

## NPC raid phases (RaidState)

| Phase | Behavior |
|-------|----------|
| **ASSEMBLING** | The brain is still recruiting. If the leader is outside his land claim he walks to it. He holds still only once he is inside. A man who cannot get closer for 18 seconds is dropped. |
| **MOVING** | The brain is active and the leader is outside the enemy claim. He walks there. Followers switch to Attack at that same radius. |
| **ENGAGING** | Defenders in interrupt radius → fight. For `take_women` / `take_animals`, attack `building_target` when set. Food raiders loot store in range. |
| **RETREATING** | Home; exit raid FSM inside own claim. |

**Priority:** Combat overrides raid. Player **ordered follow** pulls fighters out of raid FSM; raid **captures** use `follow_is_ordered` on the **prize**, not the leader (`RAID_LEADER_GUARD` keeps the leader out of `herd_wildnpc`).

---

## Who Can Raid

| Check | Result |
|------|--------|
| caveman or clansman | Required |
| Not `follow_is_ordered` | Block (following takes priority) |
| Not defending | Block (defenders stay home). The men left off the party walk the edge of their own land claim until the raid ends. A guard shift does not send them off. One step off the edge does not drop the post. They fight only an enemy fighter who steps into that land claim, then they go back to the edge. A man outside it does not stay as a target, and a posted man does not start a building. |
| `clan_brain.is_raiding()` | Required |
| `clan_brain.should_npc_raid(npc)` | He is the leader or a follower the brain already picked. A man who was not picked does not join. |

---

## Raid Constants

| Constant | Value | Purpose |
|----------|-------|---------|
| MIN_RAID_PARTY_SIZE | 2 | Min raiders to start/continue |
| MAX_RAID_PARTY_SIZE | 8 | Max raiders in party |
| MIN_DEFENDERS_DURING_RAID | 0.3 | Keep 30% defending (informational) |
| RAID_COOLDOWN | 60.0 | Seconds after **raid ends** before a new march |
| Form drop | 18s | A man who cannot get closer to the land claim is dropped |
| `raid_home_stall_sec` | 120 | Retreat ends at the land claim, or at this stall if the leader never arrives |

Motive thresholds (hunger days, restless quiet, weaken kill count, etc.) live in **`raid_motive_picker.gd`** (`DEFAULT_TUNE`) and `ClanBrain._raid_tune()`.

---

## Per-clan fields (legacy / future)

| Variable | Notes |
|---------|--------|
| `raid_aggression` | Still on ClanBrain; **not** used for motive pick (was score-era). |
| `raid_risk_tolerance` | Reserved; retreat is goal + morale (under 30), not casualty quota. |
| `raid_hunger_threshold`, `raid_population_pressure`, `raid_opportunity_weight` | **Unused** for start; do not document as live raid drivers. |

---

## Alert Interaction

- **Raid evaluation blocked** when `alert_level >= SKIRMISH` (we're under attack).
- **Raid cancelled** when alert escalates (e.g. RAID → force_defend_all).
- **Strategic state:** RAIDING → RECOVERING after raid completes. Don't leave RECOVERING for 30s.

---

## Player Raiding

Player clans do **not** use ClanBrain raid evaluation. Player raiding is manual:

1. Equip weapon (axe, pick, club) → followers become hostile.
2. Set Follow or Guard mode.
3. Move toward enemy claim.
4. Intrusion triggers; defenders respond; combat.

See `rtsguide.md` §6 Hostile Mode (Raid).

---

## NPC Raid API (for RaidState / other systems)

| Method | Returns | Description |
|--------|---------|-------------|
| `is_raiding()` | bool | Raid in progress |
| `get_raid_state()` | int | NONE/RECRUITING/ACTIVE/RETREATING |
| `get_raid_intent()` | Dictionary | Full intent |
| `get_raid_target_position()` | Vector2 | Target claim center |
| `get_raid_rally_point()` | Vector2 | Rally point |
| `should_npc_raid(npc)` | bool | NPC eligible to join |
| `npc_join_raid(npc)` | — | Set meta "raid_joined" |
| `npc_leave_raid(npc)` | — | Remove meta |

---

## Future / expansion

Still open:

- **Player-initiated raid:** Context menu "RAID" on an enemy claim for the player clan.
- **Casualty retreat beyond morale:** `raid_risk_tolerance` is unused. Call-off under clan morale 30 is the rule.

---

## References

- **Motive + goals:** `scripts/ai/raid_motive_picker.gd`
- **ClanBrain:** `scripts/ai/clan_brain.gd`
- **RaidState:** `scripts/npc/states/raid_state.gd`
- **Verify (no world):** `tools/raid_motive_verify.gd`
- **AI Clan Brain guide:** `bible/ai_clan_brain.md`
- **RTS / Hostile mode:** `bible/rtsguide.md`
- **Combat / Agro:** `bible/AgroGuide.md`
