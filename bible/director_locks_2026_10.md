# Director locks — October 2026 interview

**Status:** Design locks agreed with the director on **2026-10-13**, plus **The Land** on **2026-10-18** (§10), plus the **memory system** on **2026-10-31** (§5), plus **clan feuds** on **2026-11-04** (§11), plus **eight core attributes**, **perks**, and **fight or flight** vocabulary on **2026-11-04** (§4, §12, [fight_or_flight.md](fight_or_flight.md)), plus **grill Round 7–13** on **2026-12-07 / 2026-12-08** (§13–§19). This is design, not code. Each row says what the code does today.
**Wins over:** `bible.md`, `raid.md`, `ai_clan_brain.md`, `economy_catalog.md`, `production_tiers.md`, `clan_founding_and_exile.md`, and `leader_hut.md` wherever they disagree with this file. Those docs now point here.
**Does not override:** `systems/*_canon.md` locks that this file does not mention.
**Story record details:** [story_data.md](story_data.md).

**Code column:** `built` = in the game today. `pending` = locked, not coded. `partial` = some of it exists.

---

## 1. People, age and heirs

| Lock | Code |
|------|------|
| **Lifespan ≈ 3 hours of play** for one full life (age 13 to about 101, scaled to fit). That is about 2 minutes of play per year. | pending. The age display today runs 1 year = 2 seconds, so ages must be re-tuned. |
| **Heir:** the oldest living **son** by default. If there is no son, the oldest clansman. The Leader's Hut can switch the law later (sons first or seniority). **On player death (not flag wipe):** control passes **immediately** to the heir — same bloodline (Round 12, 2026-12-08). | partial. `player_succession.gd` picks the oldest clansman or caveman only. |
| **Clan size:** about 30–60 people at peak. Every person is an individual with a life record. | pending |
| **Daughters:** women are born as women, and a daughter grows into a clanswoman ([female_baby.md](future%20implementations/female_baby.md)). | pending |

## 2. Huts, daughters and the claim

| Lock | Code |
|------|------|
| **Claim tier is the only gate for hut tier.** Staffing and food decide what actually runs. An empty woman slot drops the operating tier. | pending |
| **Hut women:** T1, T2 and T3 mean 1, 2 and 3 women, each with her own pregnancy timer. | partial |
| **Baby room: +5 per woman in the hut.** A T3 hut holds +15. This replaces "+5 once per hut footprint". | pending (+5 cap exists in code but is off) |
| **Quality:** output quality comes only from input quality. Building tier sets women, recipes and capacity, not quality. | pending |
| **Claim Tier 3** is a primitive upgrade of the flag (totem circle or great fire ring) and needs a relic. Tower, Keep and Castle are retired. | pending |
| **One building per spot.** The player places buildings freely. | partial |
| **A grown daughter gets a hut.** The clan builds a plain Living Hut from the **claim stockpile**. If it can't pay, she **waits in her family's hut** (no pregnancy of her own yet) and the player sees a small nudge. | pending |
| **Auto-specialize:** the new hut is specialized to the industry with the **biggest surplus** in the stockpile, but only if the stockpile can pay for it. | pending |
| **Applies to every clan, the player's too.** The player can **convert any hut to another industry**. This is the same specialization swap we already locked: tier and materials stay, and the craft in progress is cancelled. | pending |
| **AI clan layouts:** each AI clan gets a **layout style** (tight cluster, ring, line along the water, sprawl) from `world_seed + its location`. Spacing rules keep huts from blocking paths. Every player sees the same village, and each clan still looks different. | pending |
| **Medic:** bandages, salves and wound care for the field. Poultices move from the Shaman to the Medic. **Shaman:** potions, body paints and relic rites. | pending |

Already locked before this interview: one building per plot, no batch system, no tool-repair recipe, specialization swap keeps tier and materials, items carry quality and durability (durability not spent yet), buildings are repairable, knapping hut, hafting hut, tar from campfire resin, bows as a T3 weapon (hafter candidate, not locked), resin from trees, and residents pull inputs from the claim.

## 3. Conflict, raids and fear

| Lock | Code |
|------|------|
| **No blunt size skip.** A camp is not safe just because it has more men, and it is not a target just because it has fewer. **Refined 2026-11-04:** the brain marches only when the odds look good. Opportunity, distance, and whether they can win weigh more than a feud. A rival can tip a close call. A rival cannot send them on a suicide march. See §11. | **built** (`RaidMotivePicker.evaluate_odds_gate`; skip `bad_odds`). Cutoffs are playtest knobs. |
| **How often a clan raids depends on its aggression.** Some clans never raid. See §4. **Who can raid whom:** player → AI, player → player, AI → player, AI → AI; **never raid yourself**. Player orders own raids (Party UI); ClanBrain does **not** auto-raid for the player clan. AI brains march outward. §17. | **built** (Bravery → `raid_temper` aggression; bold march / timid home; `RAID_BRAVERY`) |
| **No protection for new camps.** A fresh camp can be raided. | built (nothing prevents it) |
| **Flag wiped, player survives:** you keep playing as a **solo restart** (no clansmen on your roster). Former fighters use the **exile → fork-clan** pipeline (§13): slot check on the map, survival rolls; **at most one fork clan per wipe event** if a slot is open. They are no longer yours. | pending |
| **First contact:** a **standoff ladder** on first sighting. Freeze, arm up, then back off, hold or charge, decided by bravery, traits and how the player has behaved. It is skipped when there is a grudge, and then it is a straight fight. It works the same for AI and human clans. **Player UX:** standoff choices appear **after H** and a party is forming — auto-resolve until then (Round 10b). | pending |
| **Famine ladder** (five visible steps, each with a warning): no pregnancies, then babies weaken, then everyone is slower and fights worse, then men desert as wild exiles who can found clans later, then deaths (babies first, breeders last). **Babies** need mother/hut + pantry — feeding ties into this ladder, not timer alone (Round 12). | pending |
| **Mammoth:** dangerous big prey that fights back and never hunts people. High reward. Taming is deferred. | partial |
| **Orders vs fear:** an Attack or Guard order gives a courage bonus. It does not remove fear. The weakest can still break and run, shown with the yellow `!!`. | **built** (`morale_bar` nudge applies to `raid_joined`; Attack/Guard courage; `RAID_BREAK` on flight). |

## 4. Character attributes and fight nerve

Full build spec: [future implementations/character_attributes.md](future%20implementations/character_attributes.md). **Eight cores**, four derived stats each. **Not fully coded** — `stats.gd` still uses the old nine-stat shape.

Code still has split **`agro_meter`** + **`morale_bar`** — design target is **one bipolar fight/flight meter** (Round 8, 2026-12-07). See [fight_or_flight.md](fight_or_flight.md).

- **Eight cores** at birth (0–100 design scale): Strength, Intelligence, Endurance, Agility, Perception, Social, Constitution, **Bravery**. Parent average ± mutation. **Carry capacity** is derived from Strength, not a core. **Pain tolerance** is derived from Constitution, not a core.
- **Bravery (core #8)** is disposition over a life. Derived: aggression threshold, patience, fear resistance, stress tolerance. Kills raise the core slowly; scars, lost kin, and a sticking **times picked on** tally lower it. One shove does not.
- **Fight/flight meter (player):** one bar, **fight at full**, **flight at empty**. Health, Bravery, perks, and orders change **fill and drain speed** in combat. Full + attacking → red **`!!!`**; empty → yellow **`!!`** flee. **`agro_meter`**, AOA, **`agro_state`**, and RTS **Agro mode** stay as **technical** names until code merges ([fight_or_flight.md](fight_or_flight.md)).
- **Bravery** is **not** the combat meter — it tunes how the meter behaves over a life and who volunteers for raids.
- **Raids are joined by the bold.** Timid men stay home as defenders, hunters or builders.
- **Clan aggression** is the average **Bravery core** of fighters, tilted by the leader. It replaces `raid_temper`.
- Raiders break off when the party nerve breaks (§3, orders vs fear).

Still open: exact derived formulas (measure in play); whether fight state is saved ([story_data.md](story_data.md) §13).

## 5. Stories and saved data

Full spec: [story_data.md](story_data.md). The **2026-10-31** bullets replace the older "any AI person who crossed you gets a full timeline" rule.

- A person keeps traits, skills, genes, buffs and debuffs, lineage, scars, and tallies of kills made defending, kills made on raids, and animals killed on hunts. All of it shows in the character info.
- **Tallies, genes, lineage and scars are kept for everyone** the sim tracks. That is not a diary.
- **Dated timelines, ties, moodles, and dawn lines** are kept for the player's clan and for each human friend's clan on the host. Each of those clans remembers its own people.
- **AI clans get no story.** A crossing stores a rival mark: the clan, and the names of the people who killed or stole. Those names stay after death. Details: [story_data.md](story_data.md) §8.
- **Blood and theft stay open until answered.** One returned death answers the oldest blood. Getting the prize back, or them no longer holding it, answers that theft. The 60-second gap between raids stays. Names remain after the pressure clears. Owner of the pressure rule: [raid.md](raid.md).
- Ancestors in an own clan are kept forever.

## 6. Order of work and multiplayer

| Lock | Code |
|------|------|
| **Order:** story data and lineage records, then the **multiplayer foundation**, then daughters, wounds/medic and the tool chain. | n/a |
| **Multiplayer shape: host-a-world.** One player hosts. A few friends join, each running **their own clan with their own flag** on a shared island with AI clans. | stubs only |
| **Host quits (v1):** session **ends for everyone**. No migrate-host in v1. **No save files in v1 MP** — when the session ends, the world is gone for everyone (Round 10b, 2026-12-07). Host-only snapshot retired for v1. | pending |
| **Human player cap (v1):** **no hard cap** — sim cost grows until the host kicks someone or performance hurts (Round 8, 2026-12-07). | pending |
| **First MP map:** **authored island only** — do not ship first multiplayer foundation on the current procedural chunk map; wait for island Phase 5 ([island_map.md](island_map.md), [environment_goal.md](environment_goal.md)). | pending |
| **Phase promoted now:** story-data logging. Everything else on the roadmap keeps its place. | n/a |
| **Day and night, and exhaustion:** **deferred** until **island map + MP foundation** are stable — not tied to daughters v1 (Round 13, 2026-12-08). | n/a |

This changes [roadmap_2026.md](roadmap_2026.md). Multiplayer was phase 6 and now comes right after story data. See §9.

## 7. Packages still deferred

Predators, trade trips, research, graves and age quality tiers, proto farming, clan menu and tutorial. They stay as ideas in §XXII. **Prisoners** are no longer a blank: the capture rules are locked in [the_land.md](the_land.md) §9 and are still not built.

## 8. Open items

1. **Derived stat formulas.** Eight cores are locked; coefficients for each derived stat are measured in play, not guessed. Fight state vs nerve bar wiring: [character_attributes.md](future%20implementations/character_attributes.md).
2. **Tool chain.** Integrating slowly in code; recipes and durability spend not design-blocked this round (Round 7 defer, 2026-12-07).
3. **Multiplayer details.** ~~Host quit, player cap, first map, v1 saves~~ → locked §6 (no save files v1).
4. **Population-day gates.** Retired as **hard gates**; values reused as **ClanBrain soft staffing hints** only — §14.
5. **Rival visual.** ~~TBD~~ → all rival-clan fighters show icon (Round 12). Art pass still open.
6. **Party UI hub** → locked §15. **The Land + AI ceremonies** → locked §16 (ship with island map).

## 15. Party UI hub (2026-12-07, Round 10)

Full spec: [party_ui.md](party_ui.md). Not built.

| Lock | Code |
|------|------|
| **Party UI** is the **single player home** for war-band choices: horn → party type (**Follow / Raid / Hunt**), **formations and stances**, **raid goals** (four verbs), **first-contact standoff** actions when leading fighters, and **Break**. | pending |
| Raid verbs and standoff are **not** primary right-click claim menus — claim menu stays stash/build/info. | pending |
| **Standoff before a party:** **automatic** until the player blows **H** and starts a party — then Party UI standoff choices apply (Round 10b). | pending |

## 16. The Land — player words + AI ceremonies (Round 10b–11, 2026-12-08)

Full spec: [the_land.md](the_land.md) · §10 summary rows unchanged. **Ship when the authored island map + climate zones ship** — not on today’s procedural map.

| Lock | Code |
|------|------|
| **Keep the system:** shamans run **ceremonies** at the shrine — spend real camp goods (grain, meat, feasts, etc.) so **weather and map events hurt less** and **wild food in your region bounces back sooner**. Ice age / big fronts still advance; ceremonies buy time and soften hits. | pending |
| **Design terms (docs/code):** **Favor** = your clan’s bargain with the Land (your zone). **Listening** = whole-island “has anyone been praying?” — stacks from **all** clans’ ceremonies and **reduces severity** island-wide within a ceiling. Player UI may use plainer words later; ids can stay Favor/Listening. | pending |
| **AI clans:** **Yes** — in **dormant** sim, AI camps with a **Shrine + staffed shaman** on the camp record run the **same abstract ceremonies** as off-screen raids ([dormancy.md](dormancy.md)). Player and AI both feed **Listening**; per-clan **Favor** stays hidden from other players. | pending |
| **Until island map:** no climate/Favor/Listening in code — painted biomes only ([the_land.md](the_land.md) header). | built (climate off) |

## 17. Raid permissions (2026-12-08, Round 12)

| Attacker | Target | Allowed |
|----------|--------|---------|
| Player clan (player orders) | AI clan | Yes |
| Player clan | Other human clan | Yes (MP) |
| AI clan | Player clan | Yes |
| AI clan | AI clan | Yes |
| Any clan | **Same** clan | **No** |

Player camp: **ClanBrain does not** pick raid targets for you — you raid via **Party UI** ([party_ui.md](party_ui.md)). AI camps use **raid_intent** + odds gate when unseen ([dormancy.md](dormancy.md)). [earlygame_vision.md](earlygame_vision.md) nomad note: Tier 1 campfire does not run full AI-style offensive economy for the **player** until settled flag — AI neighbors can still raid the player.

## 18. Dormancy arrival (2026-12-08, Round 12)

When the player walks into an AI camp, people are **already mid-chore** from the dormant **record** — not a totem pop-in wave. Aligns [dormancy.md](dormancy.md) goal paragraph. Staggered wake remains a **perf** fallback only if playtests require it.

## 19. Build order & presentation (2026-12-08, Round 13)

| Lock | Code |
|------|------|
| **No living son at player death:** play passes to **oldest clansman** immediately (same as heir table §1). | pending |
| **Cordage STEAL** (TAKE HERD raid goal): ships **with Party UI + four raid verbs**, not before ([party_ui.md](party_ui.md), [earlygame_vision.md](earlygame_vision.md) §4). | pending |
| **WIPE / flag destroy:** attacker must **loot/extract** first — unstolen goods in claim/buildings are **deleted** when the flag falls ([earlygame_vision.md](earlygame_vision.md) §4). | pending |
| **Rival / feud names in world:** fighters you have **story reason** to know (feud list, raid beats, stamped rival) show an **overhead name tag** in addition to clan screen — not a full AI diary (Round 13). Extends [story_data.md](story_data.md) §8 rival marks. | pending |

## 9. Known risks

- **No new-camp protection** plus multiplayer: a friend can hit a 2-person campfire in the first few minutes. **No host grace toggle in v1** — playtest raw (Round 10b).
- **Multiplayer before wounds, daughters and tools:** the network layer must carry story records and hut conversion, so those systems should be built server-first.
- **Odds gate, not a size shield:** a big camp is left alone when attacking it looks like a loss. A big camp that is weak, shamed, or empty of defenders can still be hit. Watch whether raids feel fair.
- **Age re-tune:** changing the speed of ageing touches pregnancy, growth and the age display. Measure every one of them first.

## 10. The Land (2026-10-18)

Full spec: [the_land.md](the_land.md). Zone map: [environment_goal.md](environment_goal.md) §3.7. Not built. Climate stays off until the map can name a zone per cell.

| Lock | Code |
|------|------|
| One spirit, **the Land**, with three faces: the Wet, the Hot Sky, the Cough. Clan names for it are flavor. | pending |
| **Favor** is per clan and biases that clan's **climate zone** (wild crops, animals, one-step softer local hit, slower front if the zone is on one). **Listening** is the island pool. It slows the ice everywhere and can slip an ice age by about a season. It has a ceiling. The ice age still comes. | pending |
| Every offering leaves a tithe in Listening. A hold-the-winter rite puts most of the offering there. | pending |
| Offerings: grain or plants, meat or a trophy, a life or a huge feast. Payback is the next replenish in that zone, not items in the stash, and not permanent new nodes. | pending |
| Spends: soften one step, aim an event at a river or rival (they get an omen), or easier babies with a harder next severity. | pending |
| Nine climate zones move as **fronts**, not random patches. Shader dirt-and-grass noise is not a biome. Forest clumps stay a painted overlay on north savanna. | pending |
| Crowded zones roll worse catastrophes. The famine ladder is still the starvation path. A hard NPC ceiling is only a safety rail, written in the chronicle if it ever fires. | pending |
| Server rolls from world seed, day, zone, Listening, Favor, and how crowded the zone is. | pending |
| **Club** downs on the first hit (no death shadow). A second hit from any weapon kills. A downed person gets back up if they are not roped. | pending |
| **Bound cordage** is the captive. Hotbar 1 and 2 only, max two, never the backpack. Loose cordage stays a normal stack. Adults only. | pending |
| At the claim, captive rope sits in the claim inventory and draws a **brown** line (white = herd, red = party). They eat, and they are not a member. | pending |
| The **shrine** has one sacrifice slot besides relic slots. One body, one rite: climate stability or a war buff, not both. | pending |

## 11. Clan feuds (2026-11-04)

The rival is a clan. This is the nemesis idea without a man who levels up or returns from the dead. Full note: [future implementations/clan_feud.md](future%20implementations/clan_feud.md). **Feud lines / stamped rival / until-answered grudges: built** (`clan_feud.gd`, ClanBrain). Clan-screen UI and rival icon art still pending.

- Each clan brain stores one feud line per neighbor: kill counts both ways, the last **3** death pairs, and whether blood or theft is still open. Older pairs drop. Counts stay. This is the rival mark. It is not an AI diary.
- The worst open score is the one **stamped rival** on the clan screen. Score means their kills of us minus our kills of them.
- Several open bloods: among neighbors they **can beat**, they march on the worst score. If the stamped rival fails the odds gate, the grudge stays and they do not march on that rival. One returned death still **answers** the oldest blood. [raid.md](raid.md) owns the pressure rule.
- **Odds gate (2026-11-04).** A raid or a blood feud starts only when the brain thinks it can win. The heavy weights are opportunity (a real prize, a weak or shamed camp, defenders already gone), distance (a long march is a worse bet), and winnability (men they can send against the men they expect to meet). A rival adds weight and can tip a close call. It cannot force a bad fight. The player can still order a hopeless attack. The line for “good odds” is measured in play, not guessed. The old score table stays retired.
- An unseen blood raid removes **two named fighters** from the defender’s roster, once. Those two are a seeded roll among fighters only. An unseen food raid still only moves food, once. [dormancy.md](dormancy.md).
- When a blood is answered, the loser shows shame and the winner shows emboldened, on the clan screen. Shame may push clan morale under 30, which already stops a raid. The size of that drop is not chosen. The 60-second gap stays.
- A kill does not change high seats. The killer keeps one fact: the rival clan, and the victim’s name. A newer rival kill replaces it. Player-clan killers also get that fact as a life beat.
- The player clan stores the same lines and does not raid by itself.
- **Rival look in the world:** **small icon on every fighter** from the **stamped rival** clan while they are relevant (hostile / in range). Clan screen stays canonical for the stamp (Round 12).

## 12. Perks and clan traits (2026-11-04)

Full tables: [traits.md](traits.md). Build with [future implementations/character_attributes.md](future%20implementations/character_attributes.md).

- **15 species perks** + **12 general v1 perks** + **11 general later** perks. Each row names which **core** or **derived** stat it modifies.
- At most **6** perks per person. **Clan trait** when **≥40%** weighted clansmen share a perk (threshold measured in play). Clan applies that bonus **once**, cap **+25%**.
- **Clan cores** = average of clansmen **eight cores** (seats weighted). **Not** a second list of raid personality floats when perks ship.
- Emergent labels (Bold, Timid, …) are UI-only from averages, not perks.

## 13. Fork clan & flag wipe survivors (2026-12-07, Round 7)

Full pipeline: [clan_founding_and_exile.md](clan_founding_and_exile.md). Term: [game_dictionary.md](game_dictionary.md) **Fork clan**.

| Lock | Code |
|------|------|
| **Fork clan** = a **clansman from an established clan** who survives exile and **founds a new clan** on the map. New clan name, new **genetics line** (branched from parent clan when genetics ships). Same sim idea as founder exile, but the word stresses **branch bloodlines**, not only seeded world spawns. | pending |
| On **any** flag destroy (AI or **player**), living male fighters enter **exile** (not herdable `become_wild()`). **Clan slot check:** count active clans on the map vs budget; if **no slot**, survivors die/despawn per age-weighted rolls — no new fork. | pending |
| If a **slot is open:** **at most one fork clan per extinction event** (same as one founder per wipe in founding doc). Other survivors roll die/despawn. Winning survivor promotes to leader of the new claim. | pending |
| **Player** after own flag falls: still **solo** (empty roster). Forked clans are **independent AI clans** on the shared map — not rejoining the player without a future diplomacy/herd rule. | pending |
| **Fork genetics:** the **surviving clansman keeps his person genetics** (age, traits, future genes). The new clan is a **branch** — store **parent clan** id/name for story/UI only; no fresh random species roll (Round 8, 2026-12-07). | pending |

## 14. Camp contentment & AI staffing hints (2026-12-07, Round 8–9)

| Lock | Code |
|------|------|
| **Combat fight/flight meter** (§4) is **not** happiness — only fights and standoffs in the moment. | partial |
| **Per-clansman contentment** (player word: happiness): sim tick over time from hunger, losses, shame, wins, comfort at camp, etc. **Very low** = rising chance to **desert** → **wild caveman** → same exile/fork pipeline if clan slots allow ([clan_founding_and_exile.md](clan_founding_and_exile.md) §3.3). Stacks with **famine ladder** forced desertion; does not replace it. **UI:** bar or mood on **character sheet** + warning when desertion risk is high (Round 10b). | pending |
| **Clan morale** on ClanBrain (shame/emboldened, raids) can nudge many men’s contentment at once; keep **personal** rolls for who actually leaves. | pending |
| **Staffing:** retired **population / food-day gates** do **not** block buildings (claim tier only). **ClanBrain** may still read those old numbers as **soft weights** for gather vs defend vs search mix — never a hard gate (Round 9). | pending |

## 20. Island ground — first walk (2026-12-13, map grill round 1)

| Lock | Code |
|------|------|
| **First walk is the ground only.** Biomes must read as one seamless island. Trees and food come the day after that ground looks right. | pending |
| **Edges are ragged**, not hard squares. Dirt speckles inside one biome are still not a new biome. **Look is animated, not photoreal.** The grass-to-snow strip was a test, not the shipping style. | pending |
| **Glacier has no special pass.** It is hard to live on because there is almost no food and it is very cold. Those conditions are the blocker. You can walk it if you can survive. | pending |
| **Spawns are on the coast.** Clans move inland on their own for space and resources. | pending |
| **Any empty savanna beach** can be a start. Not one beach, and not four fixed beaches only. | pending |
| **You can cross the glacier** if you carry food and accept the cold. | pending |
| **Coast first, then the land claim.** Player and AI both spawn on the coast, walk to a spot they prefer, and place the land claim there. Extra NPC spawns that fill the world may appear on **any land**, never the ocean. | pending |
| **Floors before sprites.** No grasses, trees, bushes, or resources until the floors look good. **Art:** one land floor at a time; the next starts only after you approve the last. **Code:** plain colors may stand in for floors that do not have art yet. | pending |
| **The island is generated, not hand-drawn.** The code also generates biome change. The grass and dirt pictures in the strip were tests only. Shipping floors and sprites get new art. | pending |
| **Shore** is sand next to water. **No photoreal fade.** Small waves come later. Ocean stays unwalkable. | pending |
| **Rivers wait** was the old order. **Season proof includes water size:** winter shrinks a river toward a stream; summer lets it grow a bit. Nobody crosses them until that looks right. Rafts and downstream trade stay later. | pending |
| **First island is similar to the one we already have, not a pixel copy.** Build the efficient, solid version. Other islands are not promised. | pending |
| **Short-term goal:** watch the whole island go **summer → winter → summer** on **solid colors**. Winter: cold biomes spread, waterways shrink. Summer: warmer biomes spread, waterways grow a little. **Coast barely changes** (tropics). Storms and other special weather are much later. | pending |
| **Look:** simple colors, ragged borders, animated not photoreal. **No textures** until this season change looks right. Savanna is the first texture after that. | pending |
| **The test is the running climate,** not buttons. You have to be able to see the year happen. | pending |
