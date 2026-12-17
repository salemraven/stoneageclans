# Game dictionary

**Last updated:** December 2026

Canonical vocabulary for **Stone Age Clans**. Use these definitions in UI, design docs, and **new** code comments. When old code uses a different name, add a short note or refactor toward these terms.

**`bible.md`** is the wide lore + implementation index. Where terminology tables disagree, **this dictionary wins** for canon.

---

## People & NPCs

| Term | Definition |
|------|------------|
| **Caveman** | Any **male** NPC in the game. All males are cavemen. In **settled** play, cavemen belong to a clan with a land claim. A **wild caveman** has no claim (exiled/defected) — see [clan_founding_and_exile.md](clan_founding_and_exile.md) (**planned**). |
| **Clansman** / **clansmen** | A caveman who **belongs to your (or a) clan**. Same male units; “clansman” stresses **clan membership** and duties (work, defend, follow, raid). **Women and herd animals are not clansmen**, even when they are part of the clan. **Idle is disabled** for `clansman` and `caveman`: they do not enter that state, and a baby who grew up inside it leaves on the next decision. |
| **Woman** | Female NPC type. Not a clansman; not a wild NPC in the same category as herdables or predators. Can be **part of the clan** if claimed / assigned. |
| **Worker** | A clansman who is **not** currently acting as a **defender** (gathering, building, crafting, following orders, etc.). |
| **Defender** | A clansman assigned to **defend the territory** — standing guard at the **land claim border** (or campfire edge), not the generic “anyone in combat.” |
| **Searcher** | A clansman the **ClanBrain** assigns to **search the wilderness** for herdables (pairs with **searcher quota**; FSM **`herd_wildnpc`** search / lead behaviors). |
| **Baby** | Child NPC before promotion; grows in the mother’s **Living Hut** context, then timer promotes to **clansman** (male). Not a clansman until promoted. |
| **Bloodline** | Player’s lineage run: one founder species at start, **hybridization** each generation. **Permadeath** on wipe — no soft continue of the same bloodline unless design adds it. |
| **Fork clan** | A **new clan** started by a **surviving clansman** after his old claim was destroyed (or after exile), when the world has an open **clan slot**. He keeps age/traits; genetics **branch** from the parent clan. Same pipeline as **founder** exile — “fork” stresses **split bloodlines** on the map. [clan_founding_and_exile.md](clan_founding_and_exile.md) · [director_locks_2026_10.md](director_locks_2026_10.md) §13 (**planned**). |
| **Contentment** | Per-clansman **camp happiness** (not the combat fight/flight meter). Very low → rising **desertion** chance → wild caveman → optional **fork clan**. [director_locks_2026_10.md](director_locks_2026_10.md) §14 (**planned**). |

*Legacy docs sometimes call AI male leaders “wild cavemen” when seeding new clans. **Canon (Aug 2026):** settled males have a clan; **wild caveman** = male without a claim after exile/defection — [clan_founding_and_exile.md](clan_founding_and_exile.md).*

---

## Wild vs clan

| Term | Definition |
|------|------------|
| **Wild** | **Without a clan** — no clan owns or claims that NPC. |
| **Wild caveman** | Male with **no land claim** — exiled after flag destroy, defector, or founder-in-waiting. **Planned** — [clan_founding_and_exile.md](clan_founding_and_exile.md). Not the same as herdable `become_wild()`. |
| **Wild NPC** | An NPC that is **wild**. Includes **herdables** (e.g. goats, sheep) and **enemies** (e.g. wolves). **Enemy NPCs cannot be herded.** |
| **Wilderness** | **Land that is not claimed** — no land claim (flag) covers it. |
| **Part of the clan** | Women and herd NPCs **can** be part of the clan when **claimed** by that clan. They are **not** clansmen, but they **are** clan members for ownership / UI / systems. |
| **Claimed** (herd NPC) | A herdable (or similar) tied to a clan. Opposite of **wild**. |

**Raid / clan destroyed:** When a clan’s **land claim (flag)** is destroyed, **territory** is gone (inventories, buildings). **Herdables** (women, sheep, goats) **return to wild** via `become_wild()`. **Babies** despawn with the claim (today). **Male fighters** may become **wild cavemen** (exile → founder or die/despawn) — **planned**, [clan_founding_and_exile.md](clan_founding_and_exile.md). **Not implemented yet** — today males keep a dead `clan_name` with no claim.

---

## Follow vs herd

| Term | Definition |
|------|------------|
| **Follow** | Order/movement for **clansmen** (ordered follow, party formations, player-led squads). In RTS UI this is a **stance** (`command_context.mode`), not the FSM state name `party`. |
| **Herd** | Escort / influence for **herdables** (women, sheep, goats, etc.) — **not** clansman party follow. Uses **HerdInfluenceArea**, tethered follow, steal rules. **Enemy wild NPCs are not herdable.** Once a herdable is **claimed** by a clan, it is still **herded** with the same mechanics when moving; “herd” is the verb/system for those NPC types, not for cavemen. |
| **Party** | **Clansmen** under **ordered follow** with stances **Follow / Guard / Attack**, or a hunt, or a raid — shared formations (`FormationUtils`, `formation_slots` on player or NPC leader). A man in a party does not pick up a wild woman, sheep, or goat. The raid prize is still taken. Matches FSM state **`party`**. |
| **Ordered follow** | Clansmen (or player-led selection) locked into party command: `follow_is_ordered` + **`command_context`** (`mode`, commander, agro/chase tuning). **Unbreakable** by normal herd steal on wild herdables; cleared by **Break** or leash. |
| **command_context** | Dictionary on ordered clansmen: `mode` (FOLLOW / GUARD / ATTACK), tuning, `commander_id`, `issued_at_time`. Player path: `main.gd`; NPC leader path: **`PartyCommandUtils`**. |
| **formation_slots** | Leader **meta** (player or male NPC): slot positions / steer targets for each follower. Player: `main._update_formation_slots`; NPC leader: **`FormationUtils.publish_slots_for_npc_leader`**. |
| **follow_is_ordered** | True while clansmen are in ordered party follow (player drag, menu, **War Horn** rally, or **ClanBrain** raid party). Blocks cross-clan **herd steal** on wild herdables. |
| **Break** | **B**, and a choice on every party submenu: dismiss ordered follow; walk **home**; end the call. Splitting a party pile first is scrap. [party_ui.md](party_ui.md). |
| **War Horn** | **H**: rally. **Today** ~1500 px; Hunt **H** = abort. **Planned:** the same call, with a horn animation and a sound around the leader, then a circle for Follow, Raid, or Hunt. [party_ui.md](party_ui.md). |
| **Party UI** | Not built. **H** calls the clansmen in and opens **Follow / Raid / Hunt**. A second menu picks that party’s modes and always includes **Break**. The dock and the pile are scrap. [party_ui.md](party_ui.md). |
| **Stance** | **Follow**, **Guard**, **Attack**, plus the hunt shapes. Sets walk speed and the shape. The meter decides the charge and the run. **Guard** while moving = ring around leader; **not** the same as static **defend** on the claim border. [rts.md](rts.md) §4.3. |
| **RTS_CONFIG** | `scripts/config/rts_formation_config.gd` — rally radius, horn cooldown, leash, catch-up multiplier, snapshot interval, stance numbers. |

### Herding targets (types)

| Term | Definition |
|------|------------|
| **Herdable** | NPC type that can be **herded**: animals (sheep, goat, …) and **women**. Has **HerdInfluenceArea**. Distinct from **predators** / hostile wildlife, which are **not** herdable. |
| **Herder** | Who leads herdables: **player** or a **clansman** (male). Herdables attach by influence + contest rules; **cavemen don’t “own”** herdables in code — the animal/woman side authorizes attach. |

---

## Territory & structures

| Term | Definition |
|------|------------|
| **Land claim** | The **territory**: the **land inside** the claim **circle / radius** (plus the claim object as anchor). |
| **Campfire** | A **small, movable** clan base — a **mobile land claim** (same role as a claim, smaller radius, nomadic). |
| **Flag** | The **permanent** land claim — settled clan territory (the main **LandClaim**-style base). Destroying an **enemy** flag wipes **territory** (inventories, buildings). **Herdables** scatter wild. **Wild cavemen** (planned): [clan_founding_and_exile.md](clan_founding_and_exile.md). |
| **Village** | **Land claim at scale**: large radius, many huts/buildings; **ClanBrain** drives **supply/demand** and (planned) richer task assignment. Campfire supports up to **3 Living Huts** then you need a **flag** claim. |
| **Nomadic base** | Synonym context for **campfire** — smaller radius, fewer slots; **ClanBrain** runs in **nomadic** mode (same script as the flag, lighter defense weights). |

---

## Resources & map objects

| Term | Definition |
|------|------------|
| **Resource node** | A **world resource** on the map that **depletes** and **replenishes** over time (berries, stone outcrop, tree, etc.). *Note: not the same word as Godot’s `Node` class — in code this is often a scene/script type like `GatherableResource`.* |
| **Gatherable** | Something the player or NPCs **gather** from the map (yield / pickup), as opposed to abstract inventory-only items. |
| **Wild wheat** | Wheat plants that (per design) grow **only outside** any land-claim radius — pushes expansion / nomad phases. |
| **Relic** | Rare **finite** world item (not infinitely respawning like trees/berries). Placed in **Shrine** for **clan-wide buffs**; may gate flag upgrades. |
| **Infinite respawn** | Normal map resources (trees, stone nodes, berries, animals, etc.) **respawn forever**; only **relics** break that rule. |

---

## Perception & fight or flight

Canon glossary: [fight_or_flight.md](fight_or_flight.md).

| Term | Definition |
|------|------------|
| **Fight or flight** | One meter, `agro_meter`. Full is the charge. Empty, and a living foe is the target, is the run. No foe, empty is calm. The middle stays on the order. Bravery changes how fast it fills or drains. [fight_or_flight.md](fight_or_flight.md). |
| **Fight** | Player word: meter **full** and attacking, **red `!!!`**. |
| **Flight** | Player word: meter **empty**, **yellow `!!`**, flee / break. |
| **AOP** | **Area of Perception** — how far an NPC **senses** others (design); implemented by **`PerceptionArea`**. |
| **AOA** | **Area of Agro** — inner zone inside AOP; hostiles here pump **`agro_meter`**. |
| **PerceptionArea** | **Area2D** on NPC implementing AOP: tracks bodies, feeds AOA, combat targeting, herd detection, proximity events. |
| **agro_meter** | The one fight-or-flight meter, 0–100. 0 is calm, or a run when a foe is the target. 100 is the charge. The middle stays on the order. Not the player word **Fight**, and not the RTS HUD mode **Agro**. |
| **agro_state** | FSM for defend / herd recover — technical name, not player **Fight**. |
| **Herd steal** | Pulling another clan’s **herdable** via herding contest. **Same-clan** herders can’t steal from each other; **cross-clan** allowed. Blocked while target’s herder has **`follow_is_ordered`**. |
| **EnemiesInClaim** | Land-claim **Area2D** that detects intruders for **defender** logic (event-driven border threat). |

---

## Combat & raid

| Term | Definition |
|------|------------|
| **Combat** | Auto-combat loop: **CombatComponent** windup → hit frame → recovery; **attack arc** / cone checks; **stagger** interrupts windup; death → **corpse** (loot). |
| **Corpse** | Dead body with **lootable** inventory (leather, gear, etc.). |
| **Leader succession** | When a leader dies, design uses **oldest clansman** (or similar rule) for AI continuity. |
| **Raid** | Offensive clan action: fighters march to a **neighbor** claim, complete one **goal**, retreat. **NPC:** ClanBrain sets **`raid_intent`** (motive + goal, not a score bar); NPCs pull **Raid** FSM. **Player:** no auto-raid; horn + ordered followers or planned claim verbs (STEAL/LOOT/KILL/WIPE). See `bible/raid.md`. |
| **Predator** | Hostile **wild NPC** (wolf, mammoth, …) — **not** herdable; hunts / fights. *(Many species planned / partial in code.)* |
| **Thrown stone** | Ranged rock: land at cursor (player) or target torso (NPC), **snap** if a valid enemy is within ~32 px of the cursor, then damage if the land point is within **`throw_land_hit_radius_px`** of that **hit point** (torso, not feet). Allies and corpses are skipped. Hit chance stays **100%** until a Range skill exists (`throw_use_skill_hit_chance`). Numbers live on **BalanceConfig**. **Spear throw poses** (locked 2026-09-24 from the tuner): ranged idle is display (16, -182.67) at 37°. Windup is display (-16.5, -142.67) at 47°. **Stone ranged** (2026-09-24T23:42:45): idle display (-38.67, -156), windup display (-82, -111.33). **Stone melee** (2026-09-24T23:50:14): idle display (86, -44), windup display (-12, -170). **Stone hit** (2026-09-25T00:37:42): display (54.67, -12.67). The swing goes windup, then hit, then back to idle. A throw goes ranged idle, then windup, then the item leaves the hand and flies. Poses use the tuner body scale (0.27234), not the in-game body scale. All stones are size 4.5 and not turned. A spear in hand does not block the throw. The NPC keeps the spear equipped. `combat_state._try_ranged_throw` throws when all three are true: at least one stone in inventory or hotbar, clan `ranged_ratio` above about 1% (default 0.5, so on), and the target is farther than melee reach. Inside melee reach they stab with the equipped spear instead. The ratio is a switch for the whole clan, not “half the fighters throw.” |

---

## ClanBrain, jobs & economy loop

| Term | Definition |
|------|------------|
| **ClanBrain** | **RefCounted** AI strategy object owned by a **territory** node (**LandClaim** flag or **Campfire**). Sets **defender quota**, **searcher quota**, **raid_intent** and **hunt_intent** (NPC clans; see **Area of Hunt**), strategic mood, economic weights. NPCs **pull** quotas and self-assign states. Player clans get neighbor/threat parity; NPC raids still skip the player unless design adds them. **Planned:** clan **skills**, **traits**, and **stats** derived from **clansmen** (averaged stats; traits when enough clansmen share one), a clan **morale bar**, and **buffs/debuffs** on the brain — see `ai_clan_brain.md` § Clan identity. |
| **ClanBrain stats** | *Planned.* Numeric attributes on the brain = **average** of each stat across clansmen in the clan. |
| **ClanBrain traits** | Quorum **perks** on the brain; spec [traits.md](traits.md) § Clan traits. |
| **ClanBrain skills** | *Planned.* Clan-scale skills that modify defend/raid/hunt and job bias (roster TBD). |
| **Morale bar (ClanBrain)** | *Planned.* Clan-level mood on the brain (bold vs brittle). **Not** the per-fighter morale / flight bar in `morale_bar_flight.md`. |
| **ClanBrain buff / debuff** | *Planned.* Temporary or lasting modifiers on the brain (relics, events, rally, shame) stacked with averaged stats and quorum traits. |
| **Area of Hunt (AoH)** | Zone on **land claim** wider than the claim footprint. Counts **`WildRole.PREY`** wildlife (**deer**, **mammoth** via **`NPCConfig.is_ai_hunt_prey_type`**) that ClanBrain uses for **`hunt_intent`**. **Herdables** (sheep, goat, woman) can be in the zone but are **not** AoH hunt targets — they route through **`herd_wildnpc`** / search. |
| **Hunt intent** | **NPC clans:** when prey is counted in the Area of Hunt and food allows, ClanBrain starts one hunting party on one animal. How they aim, who thrusts, going past the deer, a second deer, and a thrown spear are in [hunting.md](hunting.md). **Player clans:** the brain does not start that party. RTS **Hunt** still holds one prey until it dies, the mode ends, or it leaves the release radius. Leaving Hunt sends them to butcher before they follow. |
| **Defender quota** | How many clansmen **ClanBrain** wants on **defend** duty at the claim edge. |
| **Searcher quota** | How many clansmen should **search / herd wild** herdables (wilderness recruitment). |
| **Strategic state** | ClanBrain mood: **PEACEFUL**, **DEFENSIVE**, **AGGRESSIVE**, **RAIDING**, **RECOVERING** (gates budgets and intent). |
| **Supply / demand** | Design frame: brain tracks what the clan needs (food, wood, stone, builds) and assigns work — detailed in village / economy docs. |
| **Economic weights** | `food_weight`, `resource_weight`, `build_weight`, `herd_weight` (on claim meta) — bias which jobs NPCs pick. |
| **Gather job** | **Job** from land claim: **MoveTo** resource → **GatherTask** → **MoveTo** claim → **auto-deposit** near center. Throttled requests; **ResourceIndex** + **reserve/release** workers. |
| **Deposit threshold** | Inventory rule: ~**40%** full (min 3 slots) triggers “go deposit”; keep **one food** stack, send rest to claim. |
| **Occupation** | Building **slot** assignment (woman to **Living Hut**, animal to **Farm**, etc.): `request_slot` / **confirm_arrival** via **OccupationSystem**. |
| **Task** / **Job** | **Task** = one step (move, gather, drop); **Job** = ordered list of tasks run by **TaskRunner** (cancels on defend/combat/ordered follow). |

---

## Buildings (dictionary subset)

| Term | Definition |
|------|------------|
| **Living Hut** | Houses **one woman** + her children; **pregnancy** requires assignment here + woman inside claim radius. Drives population pacing. |
| **Supply Hut** | Extra shared **storage** slots. |
| **Shrine** | Holds **relics** → buffs whole clan. While the relic stays, the clan can feed **the Land** ([the_land.md](the_land.md)). Steal the relic and that attention ends. |
| **The Land** | *Planned.* The island's one spirit. Three faces: **the Wet** (flood and drought), **the Hot Sky** (heat and failed wild food), **the Cough** (sickness in crowded camps). Clans may name it. Spec: [the_land.md](the_land.md). |
| **Favor** | *Planned.* One clan's standing with the Land. Softens the next local hit by one step and enriches wild plants and animals in that clan's **climate zone**. Fades if they stop offering. |
| **Listening** | *Planned.* Island-wide pool fed by every offering. Slows the ice age and can delay its start by about a season. Has a ceiling. The ice age still comes. |
| **Climate zone** | *Planned.* One of nine whole bodies of land (glacier, four savannas, desert, jungle, swamp, coast). Shares one temperature and one rainfall. Borders move as a front, not as random patches. Map: [environment_goal.md](environment_goal.md) §3.7. |
| **Downed** | *Planned.* A club's first hit. The person has fallen and has no death shadow. A second hit kills. If nobody ropes them, they get up. [the_land.md](the_land.md) §9. |
| **Bound cordage** | *Planned.* A rope item that **is** an adult captive. Only hotbar 1 and hotbar 2, or a land-claim slot. Not the backpack. Loose cordage is still normal rope. |
| **Brown line** | *Planned.* Leash for a captive. White is herd. Red is party. |
| **Dairy Farm** | Production building; needs assigned woman; milk → cheese/butter (design). |
| **Oven** | **Wood + grain → bread** (timed craft). |

---

## Genetics & characters

| Term | Definition |
|------|------------|
| **Species** | One of five hominid lines (Sapiens, Neanderthal, Heidelbergensis, Denisovan, Floresiensis) — defines **trait pool** and flavor. |
| **Perk** | Named inherited bonus on a person (`traits[]`). Modifies a **core** or **derived** stat. Max **6**. Full list: [traits.md](traits.md). |
| **Clan trait** | Same perk id on the clan when **≥40%** weighted clansmen have it; bonus applied **once** (cap **+25%**). |
| **Trait** | Same as **perk** in new docs. Old text may say “trait” for species bonuses. |
| **Gene** | Optional **allele** layer (dominant/recessive) for a trait — finer reproduction model in design docs. |
| **Hybridization** | Child **species** from parents (e.g. 50/50 which parent’s species); **traits** can mix across species pools. |
| **Core attribute** | One of **eight** stored stats (Strength, Intelligence, Endurance, Agility, Perception, Social, Constitution, Bravery). Build spec: [future implementations/character_attributes.md](future%20implementations/character_attributes.md). |
| **Derived statistic** | Gameplay value computed from a core (and traits, gear, context). Not a separate core; usually not its own UI bar. |
| **Stats** | **Eight cores** at birth (average of parents ± mutation). Old nine-stat code is pre-spec. |
| **Appearance (2D)** | Look = **sprite sheets** / **DirectionalSpriteSheet** / **AssetRegistry** — **not** MakeHuman, morph genomes, or Mixamo. |

---

## FSM (names you’ll see in code)

High-level priority stack (not every state): **Agro** → **Combat** → **Herd wild NPC** (search/lead) → **Party** / **Herd** (tethered herdables) → **Defend** → **Raid** → **Reproduction** → **Work at building** → **Gather** → **Wander**. **`returning_from_break`** boosts wander priority so clansmen **walk home** after **Break**.

---

## Vision & player control

| Term | Definition |
|------|------------|
| **Sandbox / domination** | No mandatory win screen; goal is **generational dominance** with **brutal raiding** and permadeath tone. |
| **Primitive command model** | **Lore:** early humans don’t issue modern tactical vocabulary — only **gesture-level** orders: follow, guard ring, attack push, defend claim, **War Horn** rally, **Break**. **Code:** keep RTS **small** (`command_context`, `RTS_CONFIG`, one formation pass). |
| **Direct control** | Only the **player character** is fully direct-driven; **clansmen** are AI plus RTS orders / quotas. |

---

## Memory

Full rules: [story_data.md](story_data.md). Not built.

| Term | Definition |
|------|------------|
| **Memory system** | What the game remembers. Own clans get life stories, ties, moodles, and a dawn note. AI clans get no diary. A crossing stores a rival mark. The sim still decides the work. |
| **Tie** | One person in your clan leaning warm or sour toward another, plus the last act. At most four per person. Not blood (that is **Kin**). |
| **Showing** | A social act from the **hold-G** wheel, or the same act when clanspeople do it in the ring: praise, dominance, displeasure, joke, and later share, comfort, mourn, boast. It moves mood and a tie. It does not change a job. |
| **Call** | A short bark in the hearing ring (danger, found, come, no, hurt, baby, dead), or one carried fact that can be passed twice. A **horn call** (Come, At ease, Spook, Taunt) is remembered only when a life beat follows. |
| **Moodle** | A small feeling icon on the character Info tab, caused by a real event or an existing need. They stack, up to 12 shown. The **strongest** one may drive the pawn face (hero LOD) or an above-head icon (near LOD). A moodle never decides a job. |
| **Emoji face** | Shared procedural **eyes + mouth** on the head — stone-age body language every clan reads the same. **Idle** mouth from genetics; **emotion** mouths from the strongest moodle. Spec: [emotion.md](../emotion.md). Not built. |
| **Rival** | The neighbor clan with the worst open kill score against us. One stamp on the clan screen. Also called the nemesis. Not one man who remembers you. |
| **Feud** | One line on the clan brain per neighbor: kill counts both ways, the last three death pairs, and whether blood or theft is still open. AI clans keep this list only. Not a diary. |
| **Nemesis** | The stamped rival clan on the feud list. The clan-scale version of a personal enemy. No power ladder and no return from the dead. |

---

## Inventory & UI (brief)

| Term | Definition |
|------|------------|
| **Hotbar** | **1–8** equipment (hands, armor, backpack, …); **9–0** **consumables** (eat on key). |
| **Stockpile** | Claim / building / campfire list: **one row per type**, stacking, big count. Compact — empty slots hidden except one drop row. |
| **Drag-and-drop** | Pick up a **whole stack**. Stockpile **merges**. Player bag: only the **dropped-on slot** (wood/stone count 1; food up to 5). **Drop clansman on player** → ordered follow. Canon: [UI.md](UI.md). |
| **Window layout** | Drag a menu **title bar**; bag / stockpile / NPC inventory remember that screen spot. |

---

## Spatial & performance (code names)

| Term | Definition |
|------|------------|
| **ResourceIndex** | Grid (~200px cells) for **resource node** queries near a claim (`query_near`, register/unregister). |
| **HostileEntityIndex** | Fast lookup for hostile NPCs. |
| **ClaimBuildingIndex** | Maps **land claim** → buildings inside it. |
| **HerdInfluenceArea** | **Area2D** on each **herdable**; herder overlap builds influence until attach / contest resolves. |

---

## Implementation notes (code vs design)

Godot still uses two `npc_type` strings for males: **`"caveman"`** and **`"clansman"`**. **Both** count as **clansmen** in the design sense when they share the clan’s `clan_name`. Many systems do `npc_type == "caveman" or npc_type == "clansman"` for quotas, raids, and formations.

| Design term | Typical code today |
|-------------|-------------------|
| Full clan (everyone in clan) | `ClanBrain.clan_members` / `get_clan_members()` |
| Clansmen headcount (males in clan) | `ClanBrain.cavemen` (array name is legacy), `get_fighters()` — **rename toward `get_clansmen()`** when refactoring |
| Defender pool | `LandClaim.assigned_defenders`, `defend_target`, defend FSM |

---

## Changelog

- Replaced ad-hoc **warband** wording with **clansmen** / **caveman** per project canon.
- **Fighter** limited to **fighter activity** (combat posture), not roster counts.
- Pulled **bible.md** terminology (AOP/AOA, RTS, ClanBrain, jobs, genetics, buildings, FSM, relics, etc.) into sections above; **dictionary overrides** old bible lines that called cavemen “wild.”
- **2026-10-31:** Memory system, Tie, Showing, Call, Moodle, Rival. Spec: [story_data.md](story_data.md).
