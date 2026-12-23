#!/bin/sh
# Runs a test scene in a window: tools/run_scene.sh SCENE [play|capture|benchmark] [WIDTHxHEIGHT] [DRIVER]
# GODOT overrides the engine path. DRIVER is metal or vulkan on macOS.
set -eu
cd "$(dirname "$0")/.."
godot="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
scene="res://test_scenes/$1.tscn"
mode="${2:-play}"
resolution="${3:-2560x1440}"
tools/import.sh >/dev/null
set -- --path . --resolution "$resolution" ${4:+--rendering-driver "$4"} "$scene"
case "$mode" in
	play) exec "$godot" "$@" ;;
	# macOS does not draw covered windows, so these two stay on top.
	capture) exec "$godot" --always-on-top --fixed-fps 60 "$@" -- --capture ;;
	benchmark) exec "$godot" --always-on-top --disable-vsync "$@" -- --benchmark=600 ;;
	*) echo "Unknown mode: $mode" >&2; exit 2 ;;
esac
