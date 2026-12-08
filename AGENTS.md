# Stone Age Clans — one project

**One game · one repo · one Cursor workspace · display name: Stone Age Clans**

Everything for this game lives in **this folder** (`project.godot` here). Git remote: **`salemraven/stoneageclans`**. No second multi-root, no duplicate “soc planning” workspace.

---

## Open every session (pick one)

1. **IDE (best):** `File → Open Workspace from File…` → **`stoneageclans.code-workspace`**
2. **Agents sidebar:** **Workspaces** → **Stone Age Clans** (or `stoneageclans.code-workspace`) → **Open in IDE**

New work = **new chat** in that same window. You do **not** need “New workspace” for bible vs hunt vs npc topics.

### If the sidebar looks duplicated

- Group by **Workspaces** (not “repository”).
- Right‑click the header → **Edit workspace** → name **`Stone Age Clans`** → Save.
- Ignore or remove stray **Projects** you did not start on purpose (cloud/long‑running; not daily Godot).

Old threads are still under this workspace — use **Search** in Agents.

**Do not** open `backups/cursor_archived/soc-planning-stoneageclans-workspace.code-workspace`.

---

## Daily work

- **Cursor desktop + Godot** on your machine. Chat/Composer in the IDE.
- **Cloud Agents** only when you explicitly want a remote run — not the default.

---

## Design canon (on `main`)

| Topic | Where |
|--------|--------|
| Locks §1–§19 | `bible/director_locks_2026_10.md` |
| Hunt | `bible/hunting.md` |
| Player war band (planned) | `bible/party_ui.md` + locks §15, §17, §19 |
| AI raids | `bible/raid.md` + locks §3, §4, §11 |

`Code: pending` in the locks = agreed in bible, not necessarily in Godot yet.

---

## Godot

- **Mac:** `/Applications/Godot.app` or `GODOT` on PATH  
- **Windows:** `tools/godot/godot.cmd`  
- Agents run headless checks when they change shared systems — see `.cursor/rules/godot-agent-godot-control.mdc`

---

## Git

```bash
git pull origin main
```

Commit bible + code together when they are one logical change. Cloud handoffs: branch `cursor/<short-name>-2735`.

---

## Grill / Windows PC

- **Grill-me:** `.cursor/skills/grill-me-director/SKILL.md`
- **Windows:** clone/pull this repo, open the same **`stoneageclans.code-workspace`**, local Godot + Cursor.