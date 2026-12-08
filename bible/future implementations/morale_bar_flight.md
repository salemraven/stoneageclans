# Morale bar and flight threshold (near future)

**Status:** **Core is built** (`scripts/combat/morale_bar.gd`, used for flight in fights; bravery shifts the flight line). The player-facing UI bar is **not** built. Replaces the split between `fight_flight` score-at-zero and the climbing `rout_meter`.

**Superseded for player model (2026-12-07):** Director chose **one bipolar fight/flight meter** (full = fight, empty = flight). This file describes the **built** `morale_bar.gd` flight side until code merges. Glossary: [fight_or_flight.md](../fight_or_flight.md). **Bravery** tunes fill/drain; clan raid appetite averages **Bravery core**. **`raid_joined` fear immunity removed** — raiders take combat fear nudges; Attack/Guard still add courage; break logs `RAID_BREAK`.

**Clan vs fighter:** This doc is **per clansman** in combat. The **ClanBrain** has a separate **clan morale bar** (strategy, defection, raid appetite) — `ai_clan_brain.md` § Clan identity · `wiki/terms/morale-bar-clan.md`.

## One bar

- Morale runs **0–100**. **50** is steady middle. Below 50 is low morale; above 50 is high morale.
- **Flight** is crossing below a personal **flight line** on that bar (default **50**). Skills and traits move that line up or down.
- Fold **rout_meter** contagion and ally-death pressure into **drops on this bar**. No separate rout threshold.
- Yellow **`!!`** marks flight (today’s rout flash). Terminology in new docs: **flight**, not rout/flee.

## Leader death

- Big temporary drop on the bar for every living man of that clan (offense and defense). Whether that triggers flight depends on traits.

## Not in scope until this ships

- UI bar for player. Perks/skills that move the flight line (hook only).
