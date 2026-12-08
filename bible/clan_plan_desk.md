# Clan plan desk (land claim)

**Status:** Design lock — **not built** (December 2026).  
**Owns:** strategic hunts and raids, clan specialization tracks, and “council at the flag” fantasy.  
**Does not own:** horn rally, formations, or inventory — see [party_ui.md](party_ui.md) and [UI.md](UI.md).

**Index:** full menu list → [menu_map.md](menu_map.md).

---

## One sentence

**The horn gathers and shapes the party; the flag chooses what the party is for.**

---

## Two layers of command

| Layer | Where | Player fantasy | Controls |
|-------|--------|----------------|----------|
| **Horn** | On the **leader**, in the field | “Come to me. Form up. Move like this.” | Rally (**H**), first circle (**Follow** / **Raid** / **Hunt**), second circle (stances + **Break**). [party_ui.md](party_ui.md). |
| **Plan desk** | At **your Tier 2 flag** only | Leader walks to the **center of the settlement** and plans with the clan | **Target** (prey species, neighbor claim), **goal** (raid verb), **confirm expedition**; view **clan hunt/raid experience** |

Nomads do **not** get the plan desk. See **Unlock** below.

---

## Unlock rules

| Territory | Plan desk |
|-----------|-----------|
| **Tier 1 campfire** (nomad) | **No.** Use horn + right-click + personal leadership only. |
| **Tier 2 flag** (settled `LandClaim`) | **Yes**, after the player places their first flag for that clan. |
| **After ABANDON CAMP** (back to campfire-only) | **Off again** until a **new flag** is placed. |

**Unlock moment:** Same beat as “settle down” in [earlygame_vision.md](earlygame_vision.md) — placing the **flag** is the tutorial hook; opening the desk is the reward.

**Campfire UX:** No **PLAN** entry on the nomad context menu, or a **grey** hint: *“Raise a flag to plan hunts and raids with the clan.”*

**Distance:** Desk only while leader is **in range of their own flag** (tune in `BalanceConfig`; start ~claim radius or a dedicated “desk” ring).

---

## What nomads still have (no desk)

- **H** — rally and (when built) party circles / stances.
- **Right-click** — Follow, Defend, Search, Work, Info; **ABANDON CAMP** on own campfire.
- **I** — stash + basic build on the fire.
- **Walk-and-lead** — hostile weapon + horn to raid; hunt stances in the field without a formal expedition.

That is **band on the trail**, not **council at the town hall**.

---

## What the desk is (and is not)

**Is:**

- A **separate** panel or flow from the **stockpile** (**I** must stay “economy + build icons”, not war room clutter).
- The player-facing editor for the same intents AI uses: **`hunt_intent`**, **`raid_intent`** (goal + target) on territory / ClanBrain — [ai_clan_brain.md](ai_clan_brain.md).
- Home for **clan specialization** XP (see below).

**Is not:**

- A replacement for **H** (you still blow the horn to pull bodies and pick stances).
- The old all-in-one [Clan_Menu.md](future%20implementations/Clan_Menu.md) (members + buildings + icons in one screen). Those features may **merge into later desk tabs**, not day one.

**Suggested open path (design):**

- Right-click **your flag** → **PLAN** (or dedicated key only when in range — document in [UI.md](UI.md) when bound).
- Optional: small **flag button** on stockpile header **only on Tier 2** → opens desk, closes stockpile or docks beside it.

---

## Desk layout (v1 — keep it simple)

Two top-level tabs only for the first ship. No member spreadsheet on v1.

```
┌─ Clan plan — [CLAN] ──────────────────────────────── × ┐
│  [ Hunt ]  [ Raid ]     Active: (none)  [ Break ]*     │
├────────────────────────────────────────────────────────┤
│  (tab content)                                         │
└────────────────────────────────────────────────────────┘
  * Break only when an expedition is active (same as party Break)
```

### Hunt tab

**Data source:** prey inside **Area of Hunt** ([hunting.md](hunting.md)); types gated by `NPCConfig.is_ai_hunt_prey_type` (e.g. deer, mammoth). **Not** sheep/goat/woman — those stay **search / herd**, not AoH hunt rows (show grey “searchers” note if needed).

| Row | Shows | Action |
|-----|--------|--------|
| Prey icon + name | Count **known** in AoH (if 0, row disabled) | Select |
| Clan track | One **progress bar** + level or tier label for this prey type | Read-only |
| Perk line | One line: “Next: …” (e.g. steadier stalk) | Read-only |

**Primary button:** **Send hunt** — writes `hunt_intent` (prey type / nearest valid prey ref). Does **not** skip horn: either auto-rally eligible hunters or prompt *“Blow the horn to gather the party.”*

**Quotas:** Show warning if sending would drop defenders below brain minimum (mirror defender/searcher quotas).

### Raid tab

**Data source:** neighbor claims (`get_neighbor_claims()` parity with AI). Player must not pick targets outside that list without scout/intel later.

| Step | UI |
|------|-----|
| 1 | Pick **neighbor** (clan name + threat hint icon) |
| 2 | Pick **goal** — player labels from [herdable_raiding.md](future%20implementations/herdable_raiding.md) / [earlygame_vision.md](earlygame_vision.md): **TAKE HERD** (STEAL), **TAKE GOODS** (LOOT), **ATTACK MEN** (KILL), **BURN FLAG** (WIPE) |
| 3 | Clan **raid goal** XP bar for that goal |
| 4 | **Send raid** — writes `raid_intent { target, goal }` |

**Rules (must match raid design):**

- **STEAL** — path to herdables, **no flag damage** ([herdable_raiding.md](future%20implementations/herdable_raiding.md)).
- **Captives / people** — follow [the_land.md](the_land.md); do not label STEAL as “raid for women” if mechanics differ.

Enemy claim **right-click** may still offer quick verbs for experts; desk is the **home** plan.

---

## Clan specialization (experience)

**Status:** Planned with desk v1 or v2 — not in code.

**Storage (MP-safe):** On **ClanBrain / territory** — e.g. `clan_track_xp: Dictionary` keyed by `hunt_deer`, `hunt_mammoth`, `raid_steal`, `raid_loot`, `raid_kill`, `raid_wipe`. Server authoritative.

**Earn:** On **completed** expedition win condition (hunt loot phase done; raid goal satisfied). Partial XP on abort is optional; default **none**.

**When XP starts:** Recommend **when desk unlocks** (first flag), so nomad kills do not front-load mastery.

**Buffs (small, capped, logged):**

| Track | Examples |
|-------|-----------|
| Hunt per prey | Better stalk margin, volley timing, prey **pressure** only **during your active hunt** (not permanent world debuff on all deer) |
| Raid per goal | STEAL: bind reliability; LOOT: extract speed when shipped; KILL: combat inside enemy claim; WIPE: rare — keep bonuses modest |

Align roster wording with **ClanBrain skills** in [ai_clan_brain.md](ai_clan_brain.md) § Clan identity. Per-person **Learned** tab can mirror contribution later ([character_attributes.md](future%20implementations/character_attributes.md)).

**AI clans:** Same XP tables update off-screen so “mammoth clans” feel different ([dormancy.md](dormancy.md)).

---

## Play flow (happy path)

1. Leader at **flag** → open **plan desk** → **Raid** → neighbor + **TAKE GOODS** → **Send raid**.
2. Leader blows **H** → **Raid** circle → **Attack** (or stance per [party_ui.md](party_ui.md)).
3. Party marches; intent already set on claim.
4. **Break** or return home → intent cleared / completed; XP awarded on success.

Hunt path is the same with **Hunt** tab → deer/mammoth → **Send hunt** → **H** → **Hunt** → **Stalk**.

---

## Later desk tabs (not v1)

From legacy [Clan_Menu.md](future%20implementations/Clan_Menu.md) — add only when each stays readable:

| Tab | Feature |
|-----|---------|
| **Clan** | Roster, current task, rival stamp ([story_data.md](story_data.md)) |
| **Buildings** | Toggle production on/off |
| **Defend** | Emergency horn → all defenders to flag |

**Genetics summary on flag** — sons, women, common traits ([earlygame_vision.md](earlygame_vision.md) §8) may live here or on stockpile header, not on every character sheet.

---

## Implementation hooks (when coding)

| Piece | Likely owner |
|-------|----------------|
| Desk UI scene/script | New `scripts/ui/clan_plan_desk_ui.gd` |
| Open/close, tier gate | `main.gd` + `LandClaim` vs `CampfireScript` |
| Intent write | ClanBrain `_start_hunt` / `_start_raid` or player command API (server) |
| Horn | Unchanged rally; reads existing expedition if any |
| Tests | Headless: nomad cannot open; flag can; intent shape matches AI |

---

## Related docs

- [menu_map.md](menu_map.md) — all screens map  
- [party_ui.md](party_ui.md) — horn circles  
- [nomad.md](nomad.md) — Tier 1 restrictions  
- [UI.md](UI.md) — look, keys, z-order  