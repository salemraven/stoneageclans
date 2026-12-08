<<<<<<< HEAD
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

`git pull origin main` before starting. Commit bible + code together when one logical change.

## Cloud / grill only when intentional

- **Grill-me:** `.cursor/skills/grill-me-director/SKILL.md` (local preferred)
- Cloud OK for long doc passes or CI you started on purpose — **not** default for hunt/raid/Party UI implementation

## Windows PC

Clone/pull this repo, open the same **`stoneageclans.code-workspace`**, local Godot + Cursor IDE.
=======
# Stone Age Clans — agent & owner workflow

## Default: local Cursor (not Cloud)

**Owner develops on their own machine** — **macOS** with **Cursor desktop** and **Godot** installed locally. Open this repo as a normal folder:

`File → Open Folder → StoneAgeClans`

Use **Chat / Composer in that window** for day-to-day coding, playtests, and design questions.

**Do not** steer the owner toward Cloud Agents, browser Agents UI, or remote VMs for routine Godot work unless they **explicitly** ask for a cloud/background run.

## Design canon (after Dec 2026 grill merge)

- **Newest locks:** `bible/director_locks_2026_10.md` §1–§19 on **`main`**
- **Player war band / raids (planned):** `bible/party_ui.md` + locks §15, §17, §19
- **AI hunting:** `bible/hunting.md` + scripts (may be ahead of `main` until pushed)
- **AI raids:** `bible/raid.md` + locks §3, §4, §11

`Code: pending` in the lock file = agreed design, not necessarily implemented in Godot.

## Godot on the owner’s Mac

- Project root = folder containing `project.godot`
- Prefer bundled Windows paths in docs only when editing Windows tooling; on Mac use local Godot 4.x (`Godot.app` or `GODOT` on PATH)
- Run playtests yourself via CLI where possible (`bash tools/run_instrumented_playtest.sh` if available, or `godot --path . --headless …`)
- See `.cursor/rules/godot-agent-godot-control.mdc` for run policy

## Git

- **`main`** is the integration branch. `git pull origin main` before starting work.
- Feature branches `cursor/<name>-c09a` when using cloud handoffs; otherwise owner’s local branches are fine.
- Commit bible + code together when a change set is one logical unit.

## When Cloud Agent is OK

- Long autonomous doc passes (e.g. grill-me director) **only if the owner started a cloud run on purpose**
- Headless verify (`run_limb_tuner.sh verify`) on Linux CI/cloud
- **Not** the default for hunting, raiding, or Party UI implementation

## Grill-me director

Use `.cursor/skills/grill-me-director/SKILL.md` — works **locally** or in cloud. Prefer **local** AskQuestion on the owner’s machine when they say “grill me.”

## Owner preference (stored)

macOS + Cursor **desktop** + local Godot. Avoid cloud agent sessions and unfamiliar Agents-only UI for normal Stone Age Clans development.
>>>>>>> origin/main
