#!/usr/bin/env bash
# Builds the bar's assets for the iOS app from a checkout of the web app.
#   web-embed/build.sh <web-app-checkout> <bar-scene-out> <bottle-kit-out>
# <bar-scene-out>:  the web app's 3D back bar (main.jsx), the fallback for the
#                   native one, and the room compiler (scene/) it is built with.
# <bottle-kit-out>: the bottle kit (bottles.sh). If it already holds one (the
#                   TestFlight workflow downloads it), it is used as it is.
# The web app's node_modules must be installed (npm ci) first.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
web=$(cd "$1" && pwd)
mkdir -p "$2" "$3"
out=$(cd "$2" && pwd)
kit=$(cd "$3" && pwd)
[ -f "$kit/kit.json" ] || bash "$here/bottles.sh" "$web" "$kit"
rm -rf "$web/ios-embed"
mkdir -p "$web/ios-embed"
cp "$here/index.html" "$here/main.jsx" "$here/vite.config.mjs" "$web/ios-embed/"
cp -r "$here/scene" "$web/ios-embed/scene"
(cd "$web" && EMBED_OUT="$out" npx vite build --config ios-embed/vite.config.mjs)
cp "$web/public/logo.webp" "$out/" 2>/dev/null || true
(cd "$web" && SCENE_OUT="$out/scene" npx vite build --config ios-embed/scene/vite.config.mjs)
rm -rf "$web/ios-embed"
echo "3D bar: $(du -sh "$out" | cut -f1) · bottle kit: $(du -sh "$kit" | cut -f1)"
