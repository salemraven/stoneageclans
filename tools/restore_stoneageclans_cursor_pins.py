#!/usr/bin/env python3
"""
Move pinned Agents (Dev, Bible, NPCs, …) onto stoneageclans.code-workspace.

Run with Cursor fully quit:
  python3 tools/restore_stoneageclans_cursor_pins.py

Backs up workspace state DB before editing.
"""
from __future__ import annotations

import json
import shutil
import sqlite3
import sys
from datetime import datetime
from pathlib import Path

PIN_IDS = [
    "5a74f24e-fb34-4519-9320-db3ae0eba57e",
    "a7791ee6-86ac-41e6-a771-233344320f50",
    "3a16e9ae-40f3-4e00-9139-f7d400ab1647",
    "6c1f780c-8192-436d-bc0b-ba76a5cb8750",
    "ef12c3f3-7b52-4ed1-9d92-821be9f54da1",
    "7373d6d3-2b30-4283-8c2e-ae095b0c9948",
    "176d49e8-f9a8-4461-aace-b38339933743",
    "d7a89634-5dd5-48ab-b972-c48d544b7b4a",
    "1bf7d33b-fe04-4c8a-8ef0-2dcd479a1543",
    "b399bb7e-bd12-4832-a961-fcd1afe1611b",
    "fa27b7f6-c1ce-453b-b012-4b1ff071ccb0",
]

OLD_WS = "7e4c6fa5ad956ca34bba4e7056d056e3"
TARGET_WS = "aa7b018c14ec4ac9f00213551a7b8295"

APP_SUPPORT = Path.home() / "Library/Application Support/Cursor"
WS_STORAGE = APP_SUPPORT / "User/workspaceStorage"
CONV_DB = APP_SUPPORT / "User/globalStorage/conversation-search.db"
GLASS_DIR = APP_SUPPORT / "glassMultiRootWorkspaces"
REPO = Path(__file__).resolve().parents[1]

TRANSCRIPTS_OLD = Path.home() / ".cursor/projects/Users-macbook-Desktop-soc-planning/agent-transcripts"
TRANSCRIPTS_NEW = Path.home() / ".cursor/projects/Users-macbook-Desktop-stoneageclans/agent-transcripts"


def _title_for(composer_id: str) -> tuple[str, int, int]:
    con = sqlite3.connect(f"file:{CONV_DB}?mode=ro", uri=True)
    row = con.execute(
        "SELECT title, updated_at FROM conversations WHERE id=?",
        (composer_id,),
    ).fetchone()
    con.close()
    if row and row[0]:
        updated = int(row[1] or 0)
        return row[0], updated, updated
  # fallback folder name
    return composer_id[:8], 0, 0


def _merge_transcripts() -> int:
    TRANSCRIPTS_NEW.mkdir(parents=True, exist_ok=True)
    copied = 0
    if not TRANSCRIPTS_OLD.is_dir():
        return 0
    for child in TRANSCRIPTS_OLD.iterdir():
        if not child.is_dir():
            continue
        dest = TRANSCRIPTS_NEW / child.name
        if dest.exists():
            continue
        shutil.copytree(child, dest)
        copied += 1
    return copied


def _restore_glass_multi_root() -> None:
    src = REPO / "backups/cursor_archived/soc-planning-stoneageclans-workspace.code-workspace"
    if not src.is_file():
        return
    GLASS_DIR.mkdir(parents=True, exist_ok=True)
    dest = GLASS_DIR / src.name
    if not dest.exists():
        shutil.copy2(src, dest)


def _migrate_workspace_db() -> None:
    src_db = WS_STORAGE / OLD_WS / "state.vscdb"
    dst_db = WS_STORAGE / TARGET_WS / "state.vscdb"
    if not dst_db.is_file():
        raise SystemExit(f"Missing target workspace DB: {dst_db}")

    stamp = datetime.now().strftime("%Y%m%d_%H%M%S")
    backup = dst_db.with_suffix(f".vscdb.bak-{stamp}")
    shutil.copy2(dst_db, backup)
    print(f"Backup: {backup}")

    pins_json = None
    if src_db.is_file():
        scon = sqlite3.connect(src_db)
        row = scon.execute(
            "SELECT value FROM ItemTable WHERE key='cursor/pinnedComposers'"
        ).fetchone()
        scon.close()
        if row:
            pins_json = row[0]
            if isinstance(pins_json, bytes):
                pins_json = pins_json.decode("utf-8")

    if not pins_json:
        pins_json = json.dumps(PIN_IDS)

    con = sqlite3.connect(dst_db)
    con.execute(
        "INSERT OR REPLACE INTO ItemTable (key, value) VALUES (?, ?)",
        ("cursor/pinnedComposers", pins_json),
    )

    row = con.execute(
        "SELECT value FROM ItemTable WHERE key='composer.composerData'"
    ).fetchone()
    if not row:
        con.close()
        raise SystemExit("No composer.composerData in target workspace")

    raw = row[0]
    if isinstance(raw, bytes):
        raw = raw.decode("utf-8")
    data = json.loads(raw)
    composers = data.setdefault("allComposers", [])
    by_id = {c.get("composerId"): c for c in composers if c.get("composerId")}

    for cid in json.loads(pins_json):
        if cid in by_id:
            continue
        title, created, updated = _title_for(cid)
        composers.append(
            {
                "type": "head",
                "composerId": cid,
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
        )

    con.execute(
        "UPDATE ItemTable SET value=? WHERE key='composer.composerData'",
        (json.dumps(data),),
    )
    con.commit()
    con.close()
    print(f"Pinned {len(json.loads(pins_json))} composers on {TARGET_WS}")


def main() -> None:
    if sys.platform != "darwin":
        print("This script is written for macOS Cursor paths.")
    copied = _merge_transcripts()
    print(f"Transcript folders copied into stoneageclans project: {copied}")
    _restore_glass_multi_root()
    print("Restored glass multi-root workspace file (if missing).")
    _migrate_workspace_db()
    print("Done. Quit Cursor completely, then open stoneageclans.code-workspace.")
    print("In Agents sidebar: expand Pinned — expect Dev, Bible, NPCs, GRILL, UI, …")


if __name__ == "__main__":
    main()