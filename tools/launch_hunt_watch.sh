#!/usr/bin/env bash
# One AI clan, five clansmen, low meat, and one prey layout.
# Layouts: stalk (one healthy deer), drive (three deer), run (one wounded deer), mammoth.
#
#   bash tools/launch_hunt_watch.sh
#   bash tools/launch_hunt_watch.sh drive
#   bash tools/launch_hunt_watch.sh run
#   bash tools/launch_hunt_watch.sh mammoth

set -euo pipefail
STYLE="${1:-stalk}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
exec bash "$ROOT/tools/launch_game_mac.sh" --hunt-watch "$STYLE" --playtest-log-dir "$ROOT/Tests/logs"
