#!/bin/sh
# Imports the project and prints what Godot said. Do not run it while a scene is
# rendering: importing swaps shaders underneath it.
set -eu
cd "$(dirname "$0")/.."
godot="${GODOT:-/Applications/Godot.app/Contents/MacOS/Godot}"
# Godot misses changes to .glslinc files, so compute shaders are always rebuilt.
rm -f .godot/imported/*.glsl-*
# Godot 4.7 sometimes crashes in its own import threads. The first pass
# absorbs that, and the second reports what is really wrong.
"$godot" --headless --import >/dev/null 2>&1 || true
"$godot" --headless --import 2>&1
