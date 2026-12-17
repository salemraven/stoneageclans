# RTS — Player commands, formations, and playtest

**Stone Age Clans** — lightweight RTS layer on top of the sim: you **order clansmen**, set **stance**, **rally** with the horn, **defend** territory, and **break** so they go back to work.

**This file:** the RTS lock. The player leads with his body. The meter decides whether a man stays on that order. An AI raid has three beats on one march.  
**Next party UI (not shipped):** press **H**, the leader blows the horn, the clansmen are called in, and a circle asks **Follow**, **Raid**, or **Hunt**. A second menu then picks that party’s modes, and every second menu has **Break**. **[party_ui.md](party_ui.md)**. The dock, pile, short horn, and I/X sheet in that file are scrap. Do not build them. The in-game HUD stays until this menu exists.

**Wild herdables** use **`herd` state**, not party. Horn+herd ignore: [earlygame_vision.md](earlygame_vision.md) §5.

---

## Design intent — early Sapiens, simple orders, clean code

**Lore / UX:** Early *Homo sapiens* would **not** have had spoken language capable of **detailed tactical orders** or “army-scale” micromanagement. Leadership is modeled as **crude, bodily signals**: stay close (**follow**), watch my back (**guard**), push forward with me (**attack**), hold this place (**defend** claim), come when called (**horn**), **disperse** and get back to work (**break**). No flanking hotkeys, stances-within-stances, or chat-style command strings — that would break the fantasy.

**Engineering:** One shared **`command_context`**, **`formation_slots`** on the leader each frame (player via `main`; NPC leader via `FormationUtils`), tuning in **`RTS_CONFIG`**, speeds and leaving the shape in **`party_state.gd`** (fighters) and **`main`** ordering paths. New ideas should prefer **new tuning** or **one new verb** over splintering special cases across many files.

---

## 1. What the RTS layer does

| Capability | Notes |
|------------|--------|
| **Select** | Single click, **drag box** (rect on screen), or context target |
| **Order follow** | Context **Follow**, or **drag clansman onto player** |
| **Rally** | **H** (War Horn): clansmen in radius sprint to you; ordered follow + default stance refresh |
| **Stance** | **Follow** / **Guard** / **Attack** / hunt stances (via PEACE·AGRO·HUNT HUD row — see §11a) |
| **Break** | **Break** HUD button or **B**: clear ordered follow, reset agro path, send clansmen **back toward land claim** / work |
| **Defend** | Context / flow for **defend this land claim or campfire** (border formation) — separate from the moving formation stances |

**Out of scope (by design):** verbal-style micro (waypoints, formations-in-formation), control groups 1–9, minimap ping orders, complex army UI — not part of the primitive-command fantasy and intentionally not implemented.

---

## 2. Controls (reference)

| Input | Effect |
|--------|--------|
| **Right-click NPC** | Context menu: Follow, Defend, Search, Work, Info (options depend on target and clan resolution) |
| **Drag clansman → drop on player** | **Ordered follow** (same clan / valid target) |
| **Drag box** | Select multiple clansmen (requires resolvable **player clan** / territory) |
| **H** | **War Horn**: rally clansmen within **rally radius** (~1500 px). In **HUNT** mode, **aborts hunt** (Peace + Follow) instead of rallying. |
| **B** | **Break** ordered follow (same as Break button) |
| **Stance row** (HUD) | Three buttons depend on **PEACE / AGRO / HUNT** mode (see §11a) |
| **Break** (HUD) | Dismiss formation; `returning_from_break` meta + wander priority so they walk home |
| **F5** (debug) | Spawns RTS playtest pack: player claim + 5 same-clan clansmen (when running in editor / dev) |
| **Space** | **Gather** (resources / ground items) — not an RTS unit command |

---

## 3. Command context & followers

Each ordered clansman carries a **`command_context`** dictionary (on `NPCBase`), built in `main.gd`:

- **`commander_id`**: leader’s instance id (usually player)
- **`mode`**: `"FOLLOW"` \| `"GUARD"` \| `"ATTACK"` \| `"HIDE"` \| `"STALK"` \| `"ARC"` \| `"AMBUSH"`
- **`is_hostile`**: derived from player weapon / RTS rules
- **`issued_at_time`**: timestamp

**Follower list:** `main._follower_cache` — entity ids for **Break**, snapshots, and horn bookkeeping.

---

## 4. Formations (moving with the player)

**Single source of truth per frame:** `main._update_formation_slots()` writes **`formation_slots`** on the **player** (`meta`): per follower id → `slot_pos`, `steer_target`, `slot_index`, `count`, `facing`, `player_stopped`, `mode`.

**`herd_state.gd`** (ordered follow) reads that meta so all clansmen share the **same** geometry — no per-NPC full map scan for slot assignment.

### 4.1 Geometry by stance (intent)

| Stance | Formation | Notes |
|--------|-----------|--------|
| **FOLLOW** | Loose group **behind** leader | Rear arc (~120°) centered on “behind”; escort feel |
| **GUARD** | **Ring** around leader | Even spacing on a circle; medium aggression band |
| **ATTACK** | **Line in front** of leader | Horizontal line perpendicular to facing, ahead of player; offensive posture |

Ideal distances / lookahead are tuned in **`main._update_formation_slots()`** (not duplicated ad hoc in herd_state for slot placement).

### 4.2 Speed & cohesion

| Role | Rule |
|------|------|
| **Player `move_speed`** | **110** px/s baseline (aligned with clansman ~95 base + formation tuning) |
| **Player formation debuff** | **`formation_speed_mult`** meta: slowest stance among **active** ordered followers — **Follow 1.0×**, **Guard 0.75×**, **Attack** and **Arc 0.85×**, **Stalk 0.5×**. Hide and Ambush do not slow the leader. |
| **Clansman stance multiplier** | Same numbers, applied in `party_state.gd` while they hold a slot. **Arc walks at 0.85×**, the same as Attack. |
| **Catch-up** | If farther than **`slot_settled_dist`** (~35 px) from assigned slot, **2×** speed (`catchup_speed_mult`) even while leader moves — keeps the blob from lagging |

**Leash:** extreme **ordered leash** (~1200 px) can break follow; see `RTS_CONFIG` / herd_state.

### 4.3 When they leave the shape

The shape holds while the meter is in the middle. Full, and a living foe is the target, he charges and leaves the slot. Empty, and a living foe is the target, he runs. No foe, empty is calm. He does not run from camp because the meter is low. Do not use **anger** as a separate term. [fight_or_flight.md](fight_or_flight.md).

Follow, Guard, and Attack change the shape and the walk speed. Guard and Attack lean the meter toward a fight. They do not pin it there, and they do not set a number where the slot breaks. A timid man can still drain and run.

When one man fills and charges, that pushes the meters of the others already on that order. Only a man whose meter then fills goes with him. The rest hold or run.

### 4.4 Recommended flow — hunt, raid, and long movement

**Most efficient cross-country:** Keep the group in **Follow** while you move **long distances** over terrain (hunting approach, marching toward a raid target, exploration). **Follow** uses **full** player and clansman formation speed (**1.0×**); the party stays in a loose escort **behind** you.

**Switch to Attack only when closing:** **Attack** stance **slows** the **player** (**0.85×** `formation_speed_mult`) and clansmen (**0.85×** when moving in formation). It also places the line **ahead** of you — good for **engagement**, awkward for **marches**. Treat **Attack** as a **short-range** signal: flip to **Attack** when the **prey, enemy, or objective is near**, not for crossing the whole map.

**Guard** sits in the middle (**0.75×**) — use when you expect trouble along the route but still need to move faster than Attack; it is still slower than Follow for pure travel.

| Situation | Stance |
|-----------|--------|
| Long walk / ride to hunting ground or raid | **Follow** |
| Cautious approach, expect skirmishes | **Guard** (optional) |
| Close enough to fight or breach | **Attack** |

### 4.5 A raid march has three beats

One march. The meter is whether a man stays on it. The player's party follows him: if he walks into the land claim, they follow; if he stands outside, they hold with him. An AI raid does the three beats on its own.

- **Outside.** They walk until a defender is inside spear range. They stop, throw `raid_approach_throws` (2), step halfway to the edge, throw that many again, then cross. They keep the last spear. They do not run back to a man who is already out of range.
- **Inside.** A defender who is attacking a man on the party is the fight. A man who is only standing there is not. When nobody is attacking, the goal runs: the hut, the food, or the herd.
- **Home.** The same arc, stood further apart. Slower when someone they took is following, or the food goal is done. Normal speed when the goal was kills, or the raid failed and nobody is following.

The one bar is `agro_meter`. Empty with a foe, he runs. Full, he charges, and that pushes the others on the order. Only a bar that reaches full goes with him. The horn pulls a run or a charge only when the leader's bravery is at least `horn_rally_bravery`. Men in the middle still come. An AI party has no horn. When you are leading, your body is the order. Their meters can still charge or run while you stand there.

A spear that lands names the thrower once, unless he is already on a living man. A friend does not count. The leader has no slot. The center of the arc behind him turns with him, not the ends. A follower turns the slots beside his own index, and that does not include the leader. A spear that lands from outside spear range does not start a chase. An aim that has started is not dropped on the first frame past the range. The middle of the meter throws from the slot. Full is the charge. They do not walk up to a man who is only standing there.

Spear range is `ThrowHitResolver.SPEAR_RANGE_PX`. The slots are the `formation_slots` already on the leader. [raid.md](raid.md) has the same beats.

---

## 5. War Horn (H)

- **Cooldown:** ~1 s (`RTS_CONFIG.war_horn_cooldown`)
- **Radius:** ~1500 px (`rally_radius`)
- Rallied units get **ordered follow** and **command_context**; stance HUD can be used after rally
- Men already in the middle of the meter still come. A man who is running or charging is pulled only when the leader's bravery is at least `horn_rally_bravery`. Under that line, those men are left where they are.
- **Edge case (shipped):** If a clansman was **herding** wild NPCs, `_set_ordered_follow` **clears herd** so they can join formation — **breaks STEAL / cordage bond raids** if you Horn mid-herd

### Planned (earlygame_vision)

| Role | Horn behavior |
|------|----------------|
| **Worker / defender** (no active herd) | Rally → ordered follow |
| **Searcher** with **`herded_count > 0`** or cordage bond | **Ignore Horn** — keep leading herd |
| **Break (B)** | Drop herd; walk toward claim / resume search |

**Guard (HUD)** = party **stance**, not ClanBrain **defender quota** on the claim border.

---

## 6. Break

- Clears **follower cache** / ordered follow flags and related hostile timers where applicable
- **`invalidate_land_claim_cache()`** on each follower so **`get_my_land_claim()`** resolves fresh after follow ends
- Sets **`returning_from_break`** = `true` and **`returning_from_break_expire`** = now + **`RTS_CONFIG.break_return_max_sec`** (default 300 s); forces **wander** with **high priority** so **gather / herd** do not immediately steal the NPC
- **Caveman** and **clansman** followers: **wander** steers toward the clan **land claim** until within ~120 px, then clears metas. Legacy sessions used a single float deadline on `returning_from_break`; that still migrates in **`wander_state`**

---

## 7. Defend (static POI)

**Defend land claim / campfire** is a **different** flow from Follow/Guard/Attack: clansmen take **defend_state**, stand on **claim border** in a spread pattern. Use context menu / systems wired in `main.gd` + `defend_state.gd`. (Exact menu strings may say DEFEND.)

---

## 8. Gathering (player) — overlap with RTS

Not RTS, but often confused:

- **Space** gathers the **active** target among overlapping `Area2D` nodes (`active_collection_resource` on `main`)
- **Berry bushes** use tall sprites with **feet at node origin**; hitbox is **aligned to sprite** in `gatherable_resource.gd` (`_align_gather_hitbox_to_sprite`) so overlap matches the art
- Stale **active** pointer after ground-item pickup was fixed (clear on free + prune invalid in `_process`)

---

## 9. Playtest & telemetry

| Mechanism | Purpose |
|-----------|---------|
| **`--playtest-capture`** | Enables `PlaytestInstrumentor` JSONL session log |
| **`--playtest-log-dir <path>`** | Writes `playtest_session.jsonl` to a folder (good for CI / scripted runs) |
| **`--rts-playtest-spawn`** | CLI variant to spawn RTS test pack (see main / launch scripts) |
| **RTS snapshots** | `clansman_rts_snapshot`: follower mode, state, `dist_to_leader`, `angle_deg`, `rel_pos` (behind/ahead), etc. |
| **Gather diagnostics** | `gather_*` events: `gather_hitbox_ready`, `gather_space_pressed`, `gather_body_entered`, … |

**PowerShell:** see `Tests/run_playtest.ps1`, `Tests/run_and_monitor.ps1` for quoted paths and Godot discovery.

---

## 10. Key files

| File | Role |
|------|------|
| `scripts/main.gd` | Horn, BREAK, selection box, stance HUD, `_follower_cache`, `_update_formation_slots`, `_build_command_context`, `_emit_rts_snapshot`, gather active target |
| `scripts/config/rts_formation_config.gd` | **`RTS_CONFIG`** tuning dict |
| `scripts/npc/states/herd_state.gd` | Ordered follow movement, slot read from player meta, formation speed / catch-up |
| `scripts/npc/states/wander_state.gd` | `returning_from_break` priority + steer to claim |
| `scripts/npc/npc_base.gd` | `command_context`, FSM / component guards |
| `scripts/player.gd` | `move_speed`, `formation_velocity` meta, `formation_speed_mult` |
| `scripts/gatherable_resource.gd` | Hitbox alignment, gather instrumentation hooks |
| `scripts/logging/playtest_instrumentor.gd` | `gather_diagnostic`, RTS snapshot events |

---

## 11a. Peace / Agro / Hunt modes & hunting stances

The bottom RTS HUD has a **mode strip** (**PEACE**, **AGRO**, **HUNT**) plus **three stance buttons** whose labels depend on the mode:

| Mode | Stances |
|------|---------|
| **PEACE** | **FOLLOW**, **GUARD**, **HIDE** |
| **AGRO** | **ATTACK**, **GUARD**, **AMBUSH** |
| **HUNT** | **AMBUSH**, **STALK**, **ARC** |

- **HIDE / AMBUSH** use `hide_state.gd` (cover query + stationary hide). **AMBUSH** joins the fight when the leader is in combat and has a target. That can be before the swing starts. **HIDE** does not jump out.
- **STALK** uses a **wider rear arc**, half speed, and **quiet footsteps** (see `SoundDetection`).
- **ARC** uses a **curved ahead-of-leader** slot layout (see `FormationUtils.compute_formation_slots`) and walks at **0.85×**, the same as Attack.  
- **War Horn (H)** while in **HUNT** mode: **aborts the hunt** — switches to **PEACE**, forces **FOLLOW**, emits a **very loud sound** (spooks prey). Normal horn rally still applies in **PEACE** / **AGRO**.

---

## 11. Related docs

- **bible.md** — §XVIII (summary), §I primitive command, hunt/raid travel bullets
- **[party_ui.md](party_ui.md)** — **H** rally plus Follow / Raid / Hunt, then modes and **Break**. Dock / pile / short horn / I+X in that file are scrap.
- **`bible/rtsguide.md`** — Player-facing RTS guide (selection, drag, stances; links here for numbers)
- **bible/earlygame.md**, **bible/Phase4/config.md** — economy / tuning may mention move speeds
- **.cursor/plans/** — historical RTS cleanup plans (read-only reference)

---

*Last updated: September 2026 — pointer to party_ui.md; in-game HUD still Peace/Agro/Hunt until that ships.*
