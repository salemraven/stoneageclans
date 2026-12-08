#!/usr/bin/env python3
"""
Restore pinned agents (Dev, Bible, NPCs, …) on the **soc planning** workspace.

Pins are bound to this exact file (do not move it):
  ~/Desktop/soc planning/StoneAgeClans.code-workspace

Quit Cursor completely before running:
  python3 tools/restore_soc_planning_pinned_workspace.py
"""
from __future__ import annotations

import json
import shutil
import sqlite3
from datetime import datetime
from pathlib import Path

SOC_WS_ID = "7e4c6fa5ad956ca34bba4e7056d056e3"
AA7B_WS_ID = "aa7b018c14ec4ac9f00213551a7b8295"

APP_SUPPORT = Path.home() / "Library/Application Support/Cursor"
WS_STORAGE = APP_SUPPORT / "User/workspaceStorage"
CONV_DB = APP_SUPPORT / "User/globalStorage/conversation-search.db"
GLASS_DIR = APP_SUPPORT / "glassMultiRootWorkspaces"
REPO = Path(__file__).resolve().parents[1]

SOC_WORKSPACE_FILE = Path.home() / "Desktop/soc planning/StoneAgeClans.code-workspace"
ARCHIVED_MULTI = REPO / "backups/cursor_archived/soc-planning-stoneageclans-workspace.code-workspace"


def _db_path(ws_id: str) -> Path:
    return WS_STORAGE / ws_id / "state.vscdb"


def _title_and_times(composer_id: str) -> tuple[str, int, int]:
    con = sqlite3.connect(f"file:{CONV_DB}?mode=ro", uri=True)
    row = con.execute(
        "SELECT title, updated_at FROM conversations WHERE id=?", (composer_id,)
    ).fetchone()
    con.close()
    if row and row[0]:
        t = int(row[1] or 0)
        return row[0], t, t
    return composer_id[:8], 0, 0


def _load_composers_from_aa7b() -> dict[str, dict]:
    db = _db_path(AA7B_WS_ID)
    if not db.is_file():
        return {}
    con = sqlite3.connect(f"file:{db}?mode=ro", uri=True)
    row = con.execute(
        "SELECT value FROM ItemTable WHERE key='composer.composerData'"
    ).fetchone()
    con.close()
    if not row:
        return {}
    raw = row[0]
    if isinstance(raw, bytes):
        raw = raw.decode("utf-8")
    data = json.loads(raw)
    return {
        c["composerId"]: c
        for c in data.get("allComposers", [])
        if c.get("composerId")
    }


def _composer_head(composer_id: str, by_id_aa7b: dict[str, dict]) -> dict:
    if composer_id in by_id_aa7b:
        return dict(by_id_aa7b[composer_id])
    title, created, updated = _title_and_times(composer_id)
    return {
        "type": "head",
        "composerId": composer_id,
        "name": title,
        "lastUpdatedAt": updated or created,
        "createdAt": created or updated,
        "unifiedMode": "agent",
        "forceMode": "edit",
        "hasUnreadMessages": False,
        "isArchived": False,
        "isDraft": False,
        "isWorktree": False,
        "isSpec": False,
        "isProject": False,
        "numSubComposers": 0,
    }


def _restore_glass_multi_root() -> None:
    if not ARCHIVED_MULTI.is_file():
        return
    GLASS_DIR.mkdir(parents=True, exist_ok=True)
    dest = GLASS_DIR / ARCHIVED_MULTI.name
    shutil.copy2(ARCHIVED_MULTI, dest)


def _repair_soc_workspace_db() -> None:
    db = _db_path(SOC_WS_ID)
    if not db.is_file():
        raise SystemExit(f"Missing soc planning workspace DB: {db}")

    stamp = datetime.now().strftime("%Y%m%d_%H%M%S")
    backup = db.with_suffix(f".vscdb.bak-restore-{stamp}")
    shutil.copy2(db, backup)
    print(f"Backup: {backup}")

    con = sqlite3.connect(db)
    row = con.execute(
        "SELECT value FROM ItemTable WHERE key='composer.composerData'"
    ).fetchone()
    if not row:
        raise SystemExit("No composer.composerData on soc planning workspace")

    raw = row[0]
    if isinstance(raw, bytes):
        raw = raw.decode("utf-8")
    data = json.loads(raw)

    pin_row = con.execute(
        "SELECT value FROM ItemTable WHERE key='cursor/pinnedComposers'"
    ).fetchone()
    pin_ids: list[str] = []
    if pin_row:
        pv = pin_row[0]
        if isinstance(pv, bytes):
            pv = pv.decode("utf-8")
        pin_ids = json.loads(pv)

    ids: list[str] = []
    seen: set[str] = set()
    for cid in pin_ids + data.get("selectedComposerIds", []):
        if cid and cid not in seen:
            seen.add(cid)
            ids.append(cid)

    by_aa7b = _load_composers_from_aa7b()
    data["allComposers"] = [_composer_head(cid, by_aa7b) for cid in ids]
    data["hasMigratedComposerData"] = True
    data["hasMigratedMultipleComposers"] = True

    con.execute(
        "UPDATE ItemTable SET value=? WHERE key='composer.composerData'",
        (json.dumps(data),),
    )
    if pin_ids:
        con.execute(
            "INSERT OR REPLACE INTO ItemTable (key, value) VALUES (?, ?)",
            ("cursor/pinnedComposers", json.dumps(pin_ids)),
        )
    con.commit()
    con.close()
    print(f"Rebuilt {len(ids)} chat headers on soc planning workspace ({SOC_WS_ID})")
    print(f"Pinned: {len(pin_ids)} — Dev, Bible, NPCs, GRILL, UI, …")


def main() -> None:
    if not SOC_WORKSPACE_FILE.is_file():
        raise SystemExit(f"Missing workspace file: {SOC_WORKSPACE_FILE}")
    _restore_glass_multi_root()
    _repair_soc_workspace_db()
    print()
    print("Open this file in Cursor (Cmd+Q first, then):")
    print(f"  {SOC_WORKSPACE_FILE}")
    print()
    print("Agents sidebar → Workspaces → StoneAgeClans → expand Pinned.")


if __name__ == "__main__":
    main()