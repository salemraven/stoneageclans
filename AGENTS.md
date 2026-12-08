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