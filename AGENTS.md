# Stone Age Clans — daily workflow

**One game · one folder · open `stoneageclans.code-workspace`**

## Open this every session

`File → Open Workspace from File…` → **`stoneageclans.code-workspace`** (repo root).

Agents home → **Workspaces → stoneageclans** → **Open in IDE** works too.

Do **not** use the old `soc planning` + clans multi-root (`backups/cursor_archived/`). Ignore unrelated **Projects** in the Agents sidebar unless you started one on purpose.

Old chats (bible / npc / dev): **Search** in Agents or **history** in IDE — they were not renamed to Workspaces.

## Default: local Cursor IDE (not Cloud)

Develop on **your machine** with **Cursor desktop** and **Godot**. Use Chat/Composer in that IDE window for coding and playtests.

**Do not** use Cloud Agents or the browser Agents UI for routine Godot work unless you **explicitly** want a cloud run.

## Design canon

- **Locks:** `bible/director_locks_2026_10.md` §1–§19 on **`main`**
- **Hunt:** `bible/hunting.md`
- **Player war band (planned):** `bible/party_ui.md` + locks §15, §17, §19
- **AI raids:** `bible/raid.md` + locks §3, §4, §11

`Code: pending` = agreed in bible, not necessarily in Godot yet.

## Godot

- Root = folder with **`project.godot`**
- **Mac:** `/Applications/Godot.app` or `GODOT` on PATH
- **Windows:** `tools/godot/godot.cmd`
- Agents run headless playtests when possible — see `.cursor/rules/godot-agent-godot-control.mdc`

## Git

`git pull origin main` before starting. Feature branches `cursor/<name>-c09a` for cloud handoffs. Commit bible + code together when one logical change.

## Cloud / grill only when intentional

- **Grill-me:** `.cursor/skills/grill-me-director/SKILL.md` (local preferred)
- Cloud OK for long doc passes or CI you started on purpose — **not** default for hunt/raid/Party UI implementation

## Windows PC

Clone/pull this repo, open the same **`stoneageclans.code-workspace`**, local Godot + Cursor IDE.