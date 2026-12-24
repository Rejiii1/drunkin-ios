#!/usr/bin/env bash
# Draws the bottle kit: every bottle's meshes and label art, plus the catalog that goes with them.
#   web-embed/bottles.sh <web-app-checkout> <kit-out> [last-kit]
# With the last kit, only bottles that changed since are drawn. The art is made by running the web
# app's own bottle code in headless Chrome (export/); the web app's node_modules must be installed.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
web=$(cd "$1" && pwd)
mkdir -p "$2"
kit=$(cd "$2" && pwd)
last=${3:+$(cd "$3" && pwd)}
page=$(mktemp -d)
trap 'rm -rf "$page" "$web/ios-embed"' EXIT
rm -rf "$web/ios-embed"
mkdir -p "$web/ios-embed"
cp -r "$here/export" "$web/ios-embed/export"
(cd "$web" && EXPORT_PAGE_OUT="$page" npx vite build --config ios-embed/export/vite.config.mjs)
PREV="$last" node "$here/export/run.mjs" "$page" "$kit" "$web"
node "$here/kit/finish.mjs" "$kit" "$web" "$last"
