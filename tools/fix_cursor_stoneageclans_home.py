#!/usr/bin/env python3
"""
One-shot Cursor home fix (macOS). Run with Cursor.app fully quit.

1. Pinned agents on stoneageclans.code-workspace (global composerHeaders + workspace DB)
2. Rename cloud Project "Game Systems Audit" → "Stone Age Clans"
3. Archive "windows pc" project locally (still on server; hidden in sidebar)

  python3 tools/fix_cursor_stoneageclans_home.py
"""
from __future__ import annotations

import json
import shutil
import sqlite3
import time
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

SOC_WS = "7e4c6fa5ad956ca34bba4e7056d056e3"
MAIN_WS = "aa7b018c14ec4ac9f00213551a7b8295"
MAIN_WS_FILE = Path.home() / "Desktop/stoneageclans/stoneageclans.code-workspace"

PROJECT_BC_STONEAGE = "bc-07a1cbc4-d0aa-4275-84ba-b758e05a7545"
PROJECT_BC_WINDOWS = "bc-75670296-4cdf-421b-afef-f1bb5d7816d0"

APP = Path.home() / "Library/Application Support/Cursor"
GLOBAL_DB = APP / "User/globalStorage/state.vscdb"
WS_DIR = APP / "User/workspaceStorage"
CONV_DB = APP / "User/globalStorage/conversation-search.db"


def _backup_db(path: Path) -> Path:
    stamp = datetime.now().strftime("%Y%m%d_%H%M%S")
    dest = path.with_suffix(path.suffix + f".bak-{stamp}")
    shutil.copy2(path, dest)
    return dest


def _checkpoint_wal(path: Path) -> None:
    con = sqlite3.connect(path)
    con.execute("PRAGMA wal_checkpoint(TRUNCATE)")
    con.close()


def _ws_identifier(ws_id: str) -> dict:
    return {
        "id": ws_id,
        "configPath": {
            "$mid": 1,
            "fsPath": str(MAIN_WS_FILE),
            "external": MAIN_WS_FILE.as_uri(),
            "path": str(MAIN_WS_FILE),
            "scheme": "file",
        },
    }


def _fix_pins_global() -> int:
    con = sqlite3.connect(GLOBAL_DB)
    wid = _ws_identifier(MAIN_WS)
    updated = 0
    # all headers currently on soc-planning workspace → main repo workspace
    rows = con.execute(
        "SELECT composerId, value FROM composerHeaders WHERE workspaceId=?",
        (SOC_WS,),
    ).fetchall()
    for cid, val in rows:
        if not val:
            continue
        try:
            hdr = json.loads(val)
        except json.JSONDecodeError:
            continue
        hdr["workspaceIdentifier"] = wid
        con.execute(
            "UPDATE composerHeaders SET workspaceId=?, value=? WHERE composerId=?",
            (MAIN_WS, json.dumps(hdr), cid),
        )
        updated += 1

    for cid in PIN_IDS:
        row = con.execute(
            "SELECT value FROM composerHeaders WHERE composerId=?", (cid,)
        ).fetchone()
        if not row:
            continue
        hdr = json.loads(row[0])
        hdr["workspaceIdentifier"] = wid
        hdr["name"] = hdr.get("name") or cid[:8]
        con.execute(
            "UPDATE composerHeaders SET workspaceId=?, value=? WHERE composerId=?",
            (MAIN_WS, json.dumps(hdr), cid),
        )
    con.commit()
    con.close()
    return updated


def _fix_pins_workspace_db() -> None:
    db = WS_DIR / MAIN_WS / "state.vscdb"
    if not db.is_file():
        raise SystemExit(f"Missing {db}")

    _backup_db(db)
    con = sqlite3.connect(db)

    # load headers from global for pin ids
    g = sqlite3.connect(f"file:{GLOBAL_DB}?mode=ro", uri=True)
    composers: list[dict] = []
    for cid in PIN_IDS:
        row = g.execute(
            "SELECT value FROM composerHeaders WHERE composerId=?", (cid,)
        ).fetchone()
        if row:
            h = json.loads(row[0])
            h.setdefault("type", "head")
            composers.append(h)
        else:
            composers.append(
                {
                    "type": "head",
                    "composerId": cid,
                    "name": cid[:8],
                    "unifiedMode": "agent",
                    "forceMode": "edit",
                    "isArchived": False,
                }
            )
    g.close()

    row = con.execute(
        "SELECT value FROM ItemTable WHERE key='composer.composerData'"
    ).fetchone()
    data = json.loads(row[0]) if row else {}
    existing = {c["composerId"]: c for c in data.get("allComposers", []) if c.get("composerId")}
    for c in composers:
        existing[c["composerId"]] = c
    data["allComposers"] = list(existing.values())
    data["hasMigratedComposerData"] = True
    data["hasMigratedMultipleComposers"] = True

    con.execute(
        "INSERT OR REPLACE INTO ItemTable (key, value) VALUES (?, ?)",
        ("composer.composerData", json.dumps(data)),
    )
    con.execute(
        "INSERT OR REPLACE INTO ItemTable (key, value) VALUES (?, ?)",
        ("cursor/pinnedComposers", json.dumps(PIN_IDS)),
    )
    for key, val in [
        ("agentSidebar.section.pinned.collapsed", "false"),
        ("ideSidebar.section.pinned.collapsed", "false"),
    ]:
        con.execute(
            "INSERT OR REPLACE INTO ItemTable (key, value) VALUES (?, ?)",
            (key, val),
        )
    con.commit()
    con.close()


def _fix_cloud_projects() -> None:
    con = sqlite3.connect(GLOBAL_DB)
    key_row = con.execute(
        "SELECT key FROM ItemTable WHERE key LIKE 'cloudAgentRepository.agents.google%'"
    ).fetchone()
    if not key_row:
        con.close()
        return
    key = key_row[0]
    agents = json.loads(con.execute("SELECT value FROM ItemTable WHERE key=?", (key,)).fetchone()[0])

    now = int(time.time() * 1000)
    for a in agents:
        if a.get("bcId") == PROJECT_BC_STONEAGE:
            a["name"] = "Stone Age Clans"
            meta = a.get("projectMetadata") or {}
            app = meta.get("appearance") or {}
            app.setdefault("icon", "flame")
            app.setdefault("colorId", "orange")
            meta["appearance"] = app
            a["projectMetadata"] = meta
            a["projectAppearance"] = app
            a["isArchived"] = False
            a["rowUpdatedAtMs"] = now
        if a.get("bcId") == PROJECT_BC_WINDOWS:
            a["isArchived"] = True
            a["rowUpdatedAtMs"] = now

    con.execute("UPDATE ItemTable SET value=? WHERE key=?", (json.dumps(agents), key))

    row = con.execute(
        "SELECT value FROM ItemTable WHERE key='glass.cloudAgentProjects.v1'"
    ).fetchone()
    if row:
        projects = json.loads(row[0])
        for p in projects:
            auth = (p.get("workspace") or {}).get("uri", {}).get("authority", "")
            if auth.endswith(PROJECT_BC_STONEAGE):
                p["name"] = "Stone Age Clans"
                p["lastUpdatedAt"] = now
            if auth.endswith(PROJECT_BC_WINDOWS):
                p["isArchived"] = True
                p["lastUpdatedAt"] = now
        con.execute(
            "UPDATE ItemTable SET value=? WHERE key='glass.cloudAgentProjects.v1'",
            (json.dumps(projects),),
        )

    # last viewed project
    snap = {
        "authId": "google-oauth2|user_01K0WT7VMCEQYE718XDHXJEN55",
        "projectsEnabled": True,
        "project": {
            "id": PROJECT_BC_STONEAGE,
            "name": "Stone Age Clans",
            "reason": "last_viewed",
            "lastActiveAtMs": now,
        },
    }
    con.execute(
        "INSERT OR REPLACE INTO ItemTable (key, value) VALUES (?, ?)",
        ("cursor/glass.lastActiveProjectSnapshot", json.dumps(snap)),
    )
    con.execute(
        "INSERT OR REPLACE INTO ItemTable (key, value) VALUES (?, ?)",
        (
            "cursor/glass.lastViewedProject",
            json.dumps(
                {
                    "authId": snap["authId"],
                    "projectIds": [PROJECT_BC_STONEAGE],
                }
            ),
        ),
    )

    # additional workspaces — bump stoneageclans first
    row = con.execute(
        "SELECT value FROM ItemTable WHERE key='cursor/glass.additionalProjects'"
    ).fetchone()
    if row:
        items = json.loads(row[0])
        for it in items:
            if it.get("id") == f"workspace:{MAIN_WS}":
                it["name"] = "Stone Age Clans"
                it["lastUsedAt"] = now
        items.sort(key=lambda x: x.get("lastUsedAt", 0), reverse=True)
        con.execute(
            "UPDATE ItemTable SET value=? WHERE key='cursor/glass.additionalProjects'",
            (json.dumps(items),),
        )

    con.commit()
    con.close()


def main() -> None:
    if not MAIN_WS_FILE.is_file():
        raise SystemExit(f"Missing {MAIN_WS_FILE}")

    _backup_db(GLOBAL_DB)
    _checkpoint_wal(GLOBAL_DB)
    ws_db = WS_DIR / MAIN_WS / "state.vscdb"
    if ws_db.is_file():
        _checkpoint_wal(ws_db)

    n = _fix_pins_global()
    print(f"Moved {n} chat headers to stoneageclans.code-workspace ({MAIN_WS})")
    _fix_pins_workspace_db()
    print(f"Pinned {len(PIN_IDS)} chats on workspace DB")
    _fix_cloud_projects()
    print('Renamed Project → "Stone Age Clans"; archived "windows pc" locally')
    print()
    print("Restart Cursor, open:")
    print(f"  {MAIN_WS_FILE}")
    print("Agents → Workspaces → Stone Age Clans → Pinned")
    print('Agents → Projects → "Stone Age Clans"')


if __name__ == "__main__":
    main()