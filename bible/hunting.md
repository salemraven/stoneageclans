# Hunting

**Last updated:** November 2026

This is the current hunting party. Older hunt notes point here. They are not a second design.

Sheep, goats, and women are not hunted. They are herded. A campfire has no Area of Hunt. The ring is on the flag, wider than the claim. Prey inside the claim disk are not on the list. The list is deer and mammoth.

A player clan does not start this party. The player still has Peace, Agro, and Hunt on the bar. That path is at the bottom. The circle for Follow, Raid, and Hunt is not built.

---

## One party, one animal

The brain starts a hunt when meat is low (`hunt_meat_threshold`, 2), the Area of Hunt has prey, and there are enough fighters. Fewer than 2 fighters is survival mode: no hunt. Party size is at least 2 and at most 8, about 55% of the fighters.

One hunting party. One animal. They do not split, they do not clear a herd, and they do not pick a closer deer every second. A wounded deer they already chose is the one they follow.

The party gathers, chases, kills, butchers, and goes home. Brain marks: `NONE`, `RECRUITING`, `ACTIVE`, `LOOTING`, `RETREATING`. The men: `FORMING`, `CHASING`, `KILLING`, `LOOTING`, `RETURNING`.

Going home early also happens when the camp is attacked, a raid starts, or the clan drops into survival mode.

---

## How they approach

Two choices. The code marks are in parentheses so the logs match. The choice is made once, on `hunt_intent`.

**Hunt the deer the normal way** (`stalk`). This is the usual hunt, including when several deer are standing together. A mammoth is always this. Only the leader is in the hunt state. Until the throw opens, the brain walks every other man to a point one step behind the leader, a little to the side so they do not stand on each other. It writes that point every tick. On a stalk the leader stands while each man puts what he is carrying into the land claim's building inventory. His spear and his stones stay in his inventory. That wait ends when that inventory is empty, or at `hunt_party_dump_sec` (20). A man still far does not hold him past that. Then the leader stands until the others are on their spots, or until `hunt_party_form_sec` (8). A man still far does not hold him past that either. A man in Flight does not count. A wounded deer and a mammoth do not wait. Being in the party is not proof he is walking there. They are not put on the player's Follow formation, and they are not put in the player's STALK stance. Player Follow, Guard, and a raid do not get this point.

They walk at a normal pace. A man crouches only when he himself is within `hunt_stalk_sight_px` (800). That is still farther than a deer sees (about 250) and outside the spear throw. A man still outside stays upright and walks. The crouch is `hunt_stalk_speed_mult` (0.55) of his walk, and his steps go quiet. It is the same moving crouch the player uses. They do not fade, and they are not hidden in the grass. They stop at the spear line. They do not walk through it and back up. They stand when the throw opens. They are not sent past the deer. Nobody throws while the leader is still waiting for the party. A man walking to his spot does not start the throw by crossing the spear band. Once the party is ready, nobody throws until a man who can throw is inside spear range. A party that formed closer than the spear line throws from there. They do not step back out. The others have `hunt_volley_wait_sec` (1) to arrive. Then they aim, with the short stagger they already have. A step past spear range (`hunt_aim_slack_px`, 48) does not wipe an aim that has already started. He steps back in and throws. He does not throw from outside spear range. A man who is still far does not hold them. He throws when he arrives, if the deer is still in range. If the deer bolts, or it is hit, the crouch ends and the party takes the faster charge (about 1.85 times the walk). That is faster than the walk. It is not a promise they outrun a fresh deer. A man under his bravery line runs only as far as the spear line, then holds and throws. These speeds are stand-ins until the endurance meter in [skills.md](skills.md). A mammoth does not use this quiet stretch. An already-wounded deer does not either. The party walks up, and if the animal runs they take the charge. A mammoth does not tire.

A man who is herding when the hunt is called leaves that job. The sheep, goat, or woman stays where she is and goes back to camp life. He cannot be pulled back into herding until the hunt is over.

If the chase leaves the camp, the ground under the deer, the party, the body, and a man walking to that body stays loaded. They are not put to sleep, and the clan brain stays live, so the women at the flag keep working. When the hunt ends, those far chunks unload after the grace that is already there. Two clans hunting at once each keep their own ground.

**A deer that is already wounded** (`run`). If the deer they chose is already wounded, they follow that deer even when other deer are standing with it. They do not slow into the quiet stretch.

A far deer is not a separate approach. Distance does not put the party in a ring.

---

## Spears

Spear range is 640. Every clansman spear throw aims, including a hunting party, a raid, and the player's Hunt. A stone does not aim. The aim starts once when the shot is held. It does not restart every frame. If the target leaves the band (inside the outer 15% of spear range), the aim drops. The pose stays up. The wait is `spear_aim_sec` (0.75) plus a slice of `spear_aim_stagger_sec` (0.4) from the man's id, so they do not loose together.

Throw while he has more than one spear. Then stones. The last spear stays in his hand. A weapon that can be thrown and thrust keeps that last one. A heavy spear that cannot be thrown, and a javelin that cannot be thrust, are not items yet. `can_throw` and `can_thrust` are the place those will land.

A thrown spear makes a sound at the man and at the aim point (`sound_spear_throw_volume`, 120). A deer hears a sound when volume / distance is over `deer_sound_threshold` (0.5), which is only about 240 pixels from the man. The aim point is what reaches a deer at spear range. A stone does not use this sound.

When the spear lands, the hit counts first. Then `spear_break_chance` (0.35) is read. If it breaks, nothing is left. If it holds, it is a spear on the ground, not a stuck picture. A second spear is not thrown away because another spear landed next to it. Stones still skip a spawn when one of the same kind is within 28 pixels.

A clansman or caveman takes a ground spear when he walks onto it (`spear_pickup_radius_px`, 36). He does not leave the animal to fetch one. He does not take one while he is in the fight. On the way to butcher, he picks up the ones he passes. It goes into the pack first, then the hand, the same piles a throw spends. If both are full, it stays on the ground. The player's gather press can still take one. That is not the Hunt menu.

---

## Who walks in

Bravery is the one-time roll already on the clansman, from 0 to 1. It is not the skill list. A missing roll uses 0.5.

Every man at or above the line thrusts with the last spear. There is no cap of one. Under the line, he holds at the spear band and throws. He does not walk in.

| Prey | Line |
|------|------|
| Deer | `deer_thrust_bravery` 0.25 |
| A person, including a raid | `raid_thrust_bravery` 0.50 |
| Mammoth | `mammoth_thrust_bravery` 0.70 |

The player is not gated by the roll. He still needs a weapon that can thrust.

On a hunt, one man at the line is enough to keep it going. It will usually be more than one. If the men who would walk in die, and the rest will not thrust, and nothing is left to throw, the animal gets away. That is the same for a deer and a mammoth. It is not instant. It is `hunt_contact_timeout_sec` (120) of being unable to hurt it. A raid is not called off because one man hangs back.

Flight is the morale bar, not bravery and not the agro meter. He runs when the bar is under his flight line. The line starts at 50 and moves with bravery: `50 - (bravery - 0.5) * 30`, clamped from 15 to 85. A braver man must fall further before he runs. The bravest still runs if the bar goes far enough. Flight is not pulled back into the thrust. Follow behind the leader does not pull a man off the animal while he is willing to thrust. After the run, Follow may walk him back. That is not a forced thrust.

If the leader dies before the attack has opened, the closest living man takes the party and they keep chasing. They do not gather at the flag again. One man is enough. If that new leader dies before the attack, another is chosen. Once someone has opened the attack, the party is not reformed. The morale drop from a leader's death stays. The bar is not refilled. This is not the raid's leader handoff.

---

## After the first deer

When the deer dies, they look once for another living deer already inside spear range. They throw what they are allowed to throw. They do not throw the last spear at it, and they do not follow it out of spear range. If it dies, they butcher both. If it gets away, they butcher the one that is down. A third deer is ignored.

The hunting party all cut the body once the animal is dead. A man who was gathering something else drops it and comes to the body. They keep cutting until it is gone. They do not leave at the usual deposit line. A man whose inventory has no room puts it in the land claim's building inventory and comes back. Flight from that animal ends when it is dead. A defend, or a fight with a living person, still comes first. Men who held back may cut too. The first carcass is opened, then the extra one if it also died. The site opens even when the yield number is still empty. If nobody cuts for `hunt_loot_stall_sec` (45), the hunt ends and the body stays a gather job. Going home after a retreat uses `hunt_retreat_complete_sec` (35). Both are read at the check.

A hit deer loses stamina on the run. At `hunt_deer_tire_stamina` (20, out of 100) he stays on `deer_winded_speed_mult` until the chase ends. He does not pant for 3 seconds and then sprint. That 3-second pant is only for a deer that was not hit, after `deer_flee_duration_sec` (10). Hunters do not tire. A mammoth does not tire.

---

## Clocks

Read at the check. They are balance numbers.

| Clock | Default | When |
|-------|---------|------|
| `hunt_active_timeout_sec` | 120 | Before the first hit. After a hit it does not fire. |
| `hunt_recruit_timeout_sec` | 30 | While they are still gathering, including the men at the flag. |
| `hunt_contact_timeout_sec` | 120 | After a hit, only while they cannot hurt it. That includes standing in the spear band with nothing left to throw and nobody willing to thrust. Resets when a man is in spear range with a legal throw, or in melee and willing to thrust. Not used on a raid. Before a hit, the active clock is the end. They do not go home on the same tick. |

A clean miss: a spear was thrown, it has landed, they never hit, and the animal leaves spear range. They go home. A spear still in the air is not a miss yet. Walking in from the flag is not a clean miss. If the deer bolts before anyone throws, that is the charge, not a miss.

---

## The deer

Deer only. A mammoth does not use this flee.

He does not run straight away from the middle of the party. About every `deer_flee_heading_sec` (0.35) he picks an open heading away from the people who count. The party does not send men past him. If two headings are close, he keeps going away from the group instead of a sharp side turn. Between picks he holds the heading, including a deer that is already tired. If the only scare is a sound and nobody is close, he keeps the way he is already running. If he is boxed in (`deer_cower`), he is not steered off that stop.

The fright meter can still force the flee. Starting the flee makes a panic sound. The panic-spread radius and delay in config are not read. There is no pause before he bolts, and no extra delay before the next deer bolts.

---

## The player's Hunt

Unchanged by the party work. Spears still aim, and the thrust check is the same one, because it is the same fight. His Hunt does not pick the three approaches, does not send men past the deer, does not keep a hit deer slow, and does not use the hunt clocks.

While Hunt is on, an ordered clansman holds the nearest deer or mammoth within about 520 pixels of himself or the player. He stays on it until it dies, Hunt ends, or it is past about 750. A kill is queued. Leaving Hunt, including with H, cancels the chase and spooks. If a queued body still has yield, they butcher before they follow again. They stop waiting if the body cannot be reached for about 20 seconds. The planned circle (Follow, Raid, Hunt, Break) is not this. See [party_ui.md](party_ui.md).

---

## Checks

`tools/test_hunt_styles.gd` is the headless check for aim, the last spear, the three approaches, the clocks, the heading, and the break roll.

`bash tools/launch_hunt_watch.sh` with `stalk`, `drive`, `run`, or `mammoth` is the watch. `drive` still places three deer. They are hunted the normal way. They are not sent past the deer. Headless uses `--hunt-watch` and `--session-quit-after` in seconds. Do not use `--quit-after`. That number is frames, not seconds.

The hunt log (`HUNT_DATA`) stays on until this system is called finished.

Loot handoff, with no world: `tools/hunt_loot_verify.gd`. A man already butchering is not pulled back into the hunt. `HUNT_LOOT_REJOIN` means that gate failed.

---

## Files

| File | Role |
|------|------|
| `scripts/ai/clan_brain.gd` | Starts the party, the approach, the clocks, a dead leader |
| `scripts/ai/hunt_style.gd` | The approach pick and the end checks |
| `scripts/combat/weapon_use.gd` | Aim, last spear, thrust line |
| `scripts/npc/states/hunt_state.gd` | Gather, chase, kill, butcher, home |
| `scripts/npc/states/combat_state.gd` | Aim, hold the band, thrust |
| `scripts/npc/states/flee_prey_state.gd` | The deer's heading |
| `scripts/npc/components/perception_area.gd` | Who the deer counts |
| `scripts/systems/sound_detection.gd` | Spear sound |
| `scripts/combat/thrown_projectile.gd` | Break or ground spear, walk-over pickup |
| `scripts/config/npc_config.gd` | The balance numbers |

---

## Not this document

- [party_ui.md](party_ui.md) — the player's circle. Not built.
- [Phase4/raiding_hunting.md](Phase4/raiding_hunting.md) — the player's bar, stances, and horn. Deer flee there is a pointer back here.
- [Phase4/Raiding_hunting_phase2.md](Phase4/Raiding_hunting_phase2.md) — old backlog. Shipped rows are marked. Do not rebuild them.
- [ai_clan_brain.md](ai_clan_brain.md) — when a clan is allowed to start a hunt. Not how the party fights.
- `docs/hunting_system_edge_cases.md` — old notes. Do not implement from it.
