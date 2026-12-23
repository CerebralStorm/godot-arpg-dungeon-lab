#!/bin/sh
# Runs every GPU test at once in small windows. Fails if any test fails, stalls or logs an engine error.
set -eu
cd "$(dirname "$0")/.."
godot="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
logs="$(mktemp -d)"
trap 'rm -rf "$logs"' EXIT
tools/import.sh >"$logs/import"
# macOS does not draw covered windows, so these stay on top and beside each other.
offset=0
for test in tests/test_*.gd; do
	"$godot" --path . --resolution 960x540 --always-on-top --position "$offset,$offset" --quit-after 900 --script "$test" >"$logs/$(basename "$test")" 2>&1 &
	offset=$((offset + 40))
done
wait
grep -hE 'PASS|FAIL|^  |ERROR' "$logs"/* || true
if grep -qE 'FAIL|ERROR' "$logs"/* || [ "$(grep -lE 'PASS' "$logs"/* | wc -l)" -ne "$(ls tests/test_*.gd | wc -l)" ]; then
	echo "TESTS FAILED"
	exit 1
fi
echo "TESTS PASSED"
