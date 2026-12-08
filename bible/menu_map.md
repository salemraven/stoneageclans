# Menu map — all player-facing UI

**Status:** Living canon (December 2026).  
**Purpose:** One place to see **every screen**, how you open it, and what tier of the game it belongs to. Use this when designing layouts so nothing fights anything else.

**Look and drag rules:** [UI.md](UI.md). **Plan desk detail:** [clan_plan_desk.md](clan_plan_desk.md). **Horn detail:** [party_ui.md](party_ui.md).

---

## Design rules (keep UI easy)

1. **One job per surface** — stockpile = items + build; desk = expeditions; horn = rally + stances; character sheet = one person.
2. **Two command speeds** — field (**H**) vs home at the **flag** (plan desk). Nomads only get the fast layer.
3. **Open / close consistent** — panels: **title bar** drag, **×** or **ESC** close. Circles: release slice or **ESC**. Context menu: click outside or **ESC**.
4. **Don’t stack three full panels** on 1280×720 by default — desk can replace stockpile or sit to the right with a gap ([UI.md](UI.md) §5).
5. **Grey + one line** beats hiding locked features — nomads see *why* plan is locked.

---

## At a glance

```mermaid
flowchart TB
  subgraph always [Always on]
    HUD[Vitals + hotbar]
    CombatHUD[Combat HUD interim]
  end
  subgraph field [Field - anywhere]
    Horn[H horn circles]
    Ctx[Right-click context menu]
    Char[Character menu on NPC]
    Drag[Drag orders + items]
  end
  subgraph home [Home - Tier 2 flag only]
    Desk[Clan plan desk]
  end
  subgraph economy [Economy panels]
    Bag[I player bag]
    Stock[I stockpile claim building corpse]
  end
  subgraph modal [Modals]
    ClanName[Name your clan]
    Confirm[Confirmations ABANDON etc]
  end
  Desk -->|sets intent| Horn
  Horn -->|rally| field
```

---

## Status legend

| Tag | Meaning |
|-----|---------|
| **Shipped** | In game today (may need polish) |
| **Partial** | Exists but not full spec |
| **Planned** | Locked design, not built |
| **Stub** | Scene or label only |
| **Scrap** | Do not build |

---

## 1. Always-on HUD

| Screen | Open | Close | Tier | Status | Notes |
|--------|------|-------|------|--------|--------|
| **Vitals + hotbar** | Always | — | All | **Shipped** | `player_inventory_ui.gd`; eat **9** / **0** |
| **Combat HUD** | Followers / modes | — | All | **Shipped** interim | PEACE/AGRO/HUNT + stances; replaced by [party_ui.md](party_ui.md) circles |
| **Craft / action pie** | While action runs | Auto | All | **Shipped** | On player / world |
| **Building health bar** | Damaged building in view | — | All | **Shipped** | World-space |
| **Floating words / moodles** | Barks | Fade | All | **Planned** | [UI.md](UI.md) §6b |

---

## 2. Economy panels (inventory)

| Screen | Open | Close | Tier | Status | Notes |
|--------|------|-------|------|--------|--------|
| **Player bag** | **I** (with nearby building) | **ESC**, **×** | All | **Shipped** | Draggable; remembered position |
| **Stockpile** | **I** near claim / building / fire / travois | **ESC**, **×** | All | **Shipped** | One row per type; deposit bar; **build icons on claim** |
| **Corpse loot** | **I** in range | Same as stockpile | All | **Shipped** | Title: “Corpse of [name]” |
| **NPC carry list** | Character menu / legacy panel | **×** | All | **Partial** | Read-only; merged into character menu |

**Not primary:** `BuildMenuUI` (**B** + separate build cards) — **not wired** in `main.gd`; build from claim stockpile icons.

---

## 3. Person info

| Screen | Open | Close | Tier | Status | Notes |
|--------|------|-------|------|--------|--------|
| **Character menu** | Right-click → **INFO** | **×** | All | **Shipped** | Follows NPC; tabs **Info \| Body \| Line \| Story** |
| **Info tab** | — | — | All | **Partial** | Born/Now/traits; Learned/moodles/pressure planned |
| **Body tab** | — | — | All | **Shipped** | Wounds + scars |
| **Line tab** | — | — | All | **Shipped** | Layout C; click kin |
| **Story tab** | — | — | All | **Stub** | Chronicle placeholder |
| **Player stats (Tab)** | **Tab** | **ESC** | All | **Planned** | Not bound today |

---

## 4. World context menu

| Screen | Open | Close | Tier | Status | Notes |
|--------|------|-------|------|--------|--------|
| **Dropdown menu** | **Right-click** NPC / building / claim / fire | **ESC**, outside click | All | **Shipped** | `dropdown_menu_ui.gd` |

**Options today (summary):**

| Target | Common options |
|--------|----------------|
| Enemy NPC | INFO, ATTACK (if armed + prey) |
| Clan clansman | FOLLOW, DEFEND, SEARCH, WORK, INFO |
| Clan woman | INFO |
| Herdable | HUNT (sheep/goat), INFO |
| Your claim / building | INFO, DEFEND |
| Enemy claim | INFO, ATTACK |
| Your campfire | INFO, DEFEND, **ABANDON CAMP** |

**Planned:** enemy claim **raid verbs**; your flag **PLAN** → desk ([clan_plan_desk.md](clan_plan_desk.md)).

---

## 5. Field command (horn & party)

| Screen | Open | Close | Tier | Status | Notes |
|--------|------|-------|------|--------|--------|
| **Horn rally** | **H** | — | All | **Shipped** | ~1500 px; animation + sound |
| **Party circle 1** | After **H** | Pick slice / **ESC** | All | **Planned** | Follow \| Raid \| Hunt |
| **Party circle 2** | After circle 1 | Stance / **Break** / **ESC** | All | **Planned** | Stances per party type |
| **Break** | Circle or **B** | — | All | **Partial** | End party; send home |

**Does not set raid target or prey species** — that is **plan desk** (flag) or ad-hoc player action.

---

## 6. Settlement command (plan desk)

| Screen | Open | Close | Tier | Status | Notes |
|--------|------|-------|------|--------|--------|
| **Clan plan desk** | At **own flag** (context **PLAN** or TBD key) | **×**, **ESC** | **Tier 2 only** | **Planned** | [clan_plan_desk.md](clan_plan_desk.md) |
| **Hunt tab** | Inside desk | — | Flag | **Planned** | AoH prey + send hunt + XP bar |
| **Raid tab** | Inside desk | — | Flag | **Planned** | Neighbor + goal + send raid + XP bar |

**Nomad (campfire):** no desk — horn + context + walk-and-lead only.

---

## 7. Modals and dialogs

| Screen | Open | Close | Tier | Status | Notes |
|--------|------|-------|------|--------|--------|
| **Name your clan** | Place land claim or campfire from bag | Confirm / cancel | All | **Shipped** | 4 letters + dye; `ClanNameDialog.tscn` |
| **ABANDON CAMP confirm** | Context → ABANDON | Yes / no | Nomad | **Shipped** | `ConfirmationDialog` |
| **Succession choice** | Player death | Pick heir | All | **Planned** | [Clan_Menu.md](future%20implementations/Clan_Menu.md) idea |

---

## 8. Shell (outside match)

| Screen | Open | Close | Tier | Status | Notes |
|--------|------|-------|------|--------|--------|
| **Title screen** | Manual scene | NEW GAME | Meta | **Stub** | Main scene still `Main.tscn` |
| **Load / settings** | Title labels | — | Meta | **Planned** | Grey on title |
| **MP lobby** | Menu | — | Meta | **Planned** | [multiplayer.md](multiplayer.md) |
| **Tutorial overlays** | Lessons | Dismiss | All | **Planned** | [tutorial.md](future%20implementations/tutorial.md) |
| **Extinction / recap** | Lineage end | — | All | **Planned** | [story_data.md](story_data.md) |

---

## 9. Social & wheels (planned)

| Screen | Open | Close | Tier | Status | Notes |
|--------|------|-------|------|--------|--------|
| **Hold-G social wheel** | Hold **G** on NPC / fire | Release / **ESC** | All | **Planned** | [UI.md](UI.md) §6b |
| **Hold-H horn wheel** | — | — | — | **Scrap** | Use **H** circles instead |

---

## 10. Debug only

| Screen | Open | Close | Tier | Status | Notes |
|--------|------|-------|------|--------|--------|
| **Godmode clan jumper** | Godmode | — | Dev | **Shipped** | |
| **ClanBrain tuning** | **F10** | **F10** | Dev | **Shipped** | `dev_balance_menu.gd` |

---

## Z-order (draw priority)

Top → bottom: **modals** (name clan, confirm) → **desk / circles** → **inventory + character** → **context menu overlay** → **HUD** → **debug**.

---

## Suggested default layout (1280×720)

| Zone | Content |
|------|---------|
| Bottom center | Hotbar + vitals |
| Bottom left | Combat HUD → future minimal party hint |
| Left | Stockpile (when **I**) |
| Center-right | Player bag |
| Near NPC | Character menu (not saved position) |
| Center screen | Plan desk OR modal (flag only) |
| Cursor | Context menu / horn circles |

Opening **desk** should not require closing the world; prefer **desk OR stockpile** as primary left panel, not both full width.

---

## Implementation priority (UI roadmap)

| Phase | Deliver |
|-------|---------|
| **A** | Ship party circles; retire wide Combat HUD |
| **B** | Plan desk shell + tier gate (flag yes, campfire no) |
| **C** | Hunt tab → `hunt_intent` |
| **D** | Raid tab → `raid_intent` + four goals |
| **E** | Clan track XP + one perk per track |
| **F** | Desk tabs: roster, emergency defend, building toggles |
| **G** | Shell: title, load, MP lobby, Tab player stats |

---

## Old doc map

| Old | New home |
|-----|----------|
| [Clan_Menu.md](future%20implementations/Clan_Menu.md) (everything at once) | Split: **desk** (expeditions) + later tabs |
| [UI_IMPLEMENTATION_STATUS.md](UI_IMPLEMENTATION_STATUS.md) | **Stale** — use [UI.md](UI.md) + this file |
| Enemy raid on right-click only | Desk + optional quick verbs on enemy flag |