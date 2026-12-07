# Fight or flight

**Status:** Player model **re-locked 2026-12-07** (Round 8). Replaces the 2026-11-04 **two-bar** player description (fight on `agro_meter` max + flight on separate morale line). **Attributes:** [future implementations/character_attributes.md](future%20implementations/character_attributes.md) § Bravery. **Code today:** still split (`agro_meter` + `morale_bar.gd`) — merge toward one bipolar meter when attributes ship.

---

## Player model: one meter, two ends

| End | Player feel | World signal |
|-----|-------------|--------------|
| **Fight** (full) | Committed attack | Red **`!!!`**, engage / press |
| **Flight** (empty) | Break and run | Yellow **`!!`**, flee / rout |

- One **fight/flight meter** (0–100). **Empty → flight.** **Full → fight / agro.**
- **Bravery** (core #8) and **health**, perks, and orders change how **fast** the meter **fills toward fight** or **drains toward flight** — not instant flips from one punch alone over a lifetime.
- **Under pressure** on the character sheet shows this meter (and tuning text), not the eight cores.

**Not the same meter:** long-term **camp happiness / contentment** (defection, famine desertion) — see [director_locks_2026_10.md](director_locks_2026_10.md) §14 (open). Combat meter is **in the moment**; happiness is **days at camp**.

Do not use **anger** as a player word. RTS HUD **Agro mode** stays the stance name for closing on contact ([rts.md](rts.md)) — not the same as **Fight** at max on the meter.

---

## Technical **agro** (code migration)

Keep these names in code until the bipolar meter is unified:

| Term | Role today | Target |
|------|------------|--------|
| **`agro_meter`** | 0–100 fill toward fight | Becomes or maps to **high end** of fight/flight meter |
| **`morale_bar.gd`** | Separate flight threshold | **Fold in** — low end = flight (empty) |
| **`agro_state`** | FSM defend / herd recover | Unchanged |
| **AOA** | Hostiles pump fight side | Unchanged |
| **RTS Agro mode** | Peace / Agro / Hunt HUD | Unchanged technical name |

Formation break ([`party_state.gd`](../scripts/npc/states/party_state.gd)): ordered slots while meter stays below stance caps; at **full fight** side, shape breaks toward leader until combat FSM runs.

---

## Bravery vs the meter

```
Bravery core (slow, life-long) + health + perks + orders
        ↓
Fight/flight meter (fast, this fight)
        ├─ full + attacking → Fight + !!!
        └─ empty → Flight + !!
```

- **Clan aggression** for raids = average **Bravery core** of fighters (leader tilt), not the combat meter.
- Attack/Guard orders push the meter toward fight; they do not **lock** men at full — timid men can still drain to flight (`!!`).

---

## Code pointers

| File | Role |
|------|------|
| `scripts/systems/combat_tick.gd` | Meter tick, thresholds |
| `scripts/combat/morale_bar.gd` | Flight side (merge target) |
| `scripts/combat/fight_flight.gd` | FoF nudges |
| `scripts/npc/npc_base.gd` | Meter + `!!!` / `!!` |
| `scripts/npc/states/combat_state.gd` | Attack while fighting |
| `scripts/npc/states/party_state.gd` | Formation vs meter cap |