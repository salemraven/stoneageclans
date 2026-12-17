#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
export SKIP_SINGLE_INSTANCE=1
G="${GODOT:-godot}"
"$G" --path . --headless -s res://tools/check_noses.gd "$@"