#!/bin/sh
# Imports the project, then boots every test scene without a window, all at once.
# Fails on any engine error or warning.
set -eu
cd "$(dirname "$0")/.."
godot="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
logs="$(mktemp -d)"
trap 'rm -rf "$logs"' EXIT
tools/import.sh >"$logs/import"
for scene in test_scenes/*.tscn; do
	[ -e "$scene" ] || continue
	"$godot" --headless --path . "res://$scene" --quit-after 60 >"$logs/$(basename "$scene")" 2>&1 &
done
wait
if grep -E 'ERROR|WARNING|Parse Error|Failed' "$logs"/*; then
	echo "CHECK FAILED"
	exit 1
fi
echo "CHECK PASSED"
