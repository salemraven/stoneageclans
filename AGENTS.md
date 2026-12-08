# Stone Age Clans — one project

**One game · one repo · Godot lives in this folder**

Git remote: **`salemraven/stoneageclans`**. Godot root = folder with **`project.godot`**.

### Open every session

`File → Open Workspace from File…` → **`stoneageclans.code-workspace`** (this repo).

Agents → **Workspaces** → **Stone Age Clans** → **Pinned** (Dev, Bible, NPCs, GRILL, …).

Agents → **Projects** → **Stone Age Clans** (cloud coordinator for this repo — not “Game Systems Audit”).

If the sidebar looks wrong after a Cursor update: **Cmd+Q**, then:

`python3 tools/fix_cursor_stoneageclans_home.py`

---

## Sidebar hygiene

- Group by **Workspaces** (not “repository”).
- **Projects** = cloud coordinators (Game Systems Audit, etc.) — not your local Dev/Bible pins.
- Search Agents for old thread titles if needed.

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