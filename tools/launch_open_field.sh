#!/usr/bin/env bash
# Campfire in bag only. No other clans. Two women, two sheep, one goat, four deer near the origin.
exec bash "$(cd "$(dirname "$0")" && pwd)/launch_game_mac.sh" --open-field "$@"
