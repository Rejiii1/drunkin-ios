#!/usr/bin/env bash
# Did only bottles change in the web repo since a time, and do phones get those from iCloud?
# Exits 0 if so (no app build needed), 1 if the app needs a build.
# only-bottles.sh <ISO time>   (GH_TOKEN, WEB_REPO=owner/name)
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
notes=$(bash "$here/../web-embed/kit/store.sh" notes 2>/dev/null) || exit 1
[ "$(jq -r '.published // false' <<<"$notes")" = true ] || exit 1
base=$(gh api "repos/$WEB_REPO/commits?sha=main&until=$1&per_page=1" --jq '.[0].sha')
[ -n "$base" ] || exit 1
files=$(gh api "repos/$WEB_REPO/compare/$base...main" --jq '.files[].filename')
# GitHub lists 300 files at most.
[ "$(wc -l <<<"$files")" -lt 300 ] || exit 1
# What a build takes from the web repo besides the bottles: the room and the shelf's order.
built_in='^(src/three/|src/index\.css|tailwind\.config\.js|package-lock\.json|shared/(derive|batches|quiver|cocktails|picker|capacity)\.js)'
bottles='^src/three/(parts\.js|BottleModel\.jsx|DetailBottle\.jsx)$'
if grep -E "$built_in" <<<"$files" | grep -vE "$bottles"; then exit 1; fi
