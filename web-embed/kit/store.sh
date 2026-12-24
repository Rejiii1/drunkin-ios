#!/usr/bin/env bash
# The last drawn kit, kept as a release (tag bottle-kit) of the private web repo, so a run only
# draws what changed and app builds don't draw at all. Its notes are the state:
#   { asset, web, published }   published: phones get this from iCloud (publish.mjs)
# store.sh get <dir>          the kit into <dir>; fails if there is none
# store.sh put <dir>          saves a kit
# store.sh published          marks the saved kit as published
# store.sh notes              prints the state
# Needs GH_TOKEN and WEB_REPO (owner/name).
set -euo pipefail
tag=bottle-kit
: "${WEB_REPO:?}"
notes() { gh api "repos/$WEB_REPO/releases/tags/$tag" --jq .body; }
say() { gh release edit "$tag" -R "$WEB_REPO" --notes "$1" >/dev/null; }
case "$1" in
  notes) notes ;;
  get)
    asset=$(notes | jq -er .asset)
    mkdir -p "$2"
    gh release download "$tag" -R "$WEB_REPO" -p "$asset" -O - | tar -x -C "$2"
    ;;
  put)
    asset="kit-$(jq -r .hash "$2/kit.json" | cut -c1-16)-$(jq -r .made "$2/kit.json").tar"
    file="$(mktemp -d)/$asset"
    tar -cf "$file" -C "$2" .
    gh release view "$tag" -R "$WEB_REPO" >/dev/null 2>&1 ||
      gh release create "$tag" -R "$WEB_REPO" --title "Bottle kit" --prerelease --notes '{}'
    was=$(notes)
    gh release upload "$tag" -R "$WEB_REPO" "$file" --clobber
    say "$(jq -nc --argjson was "${was:-{\}}" --arg asset "$asset" --arg web "$(jq -r .web "$2/kit.json")" '{asset: $asset, web: $web, published: ($was.published // false)}')"
    # Keep the one before as well: an app build may be downloading it.
    before=$(jq -r '.asset // ""' <<<"${was:-{\}}")
    gh api "repos/$WEB_REPO/releases/tags/$tag" --jq '.assets[].name' | while read -r a; do
      [ "$a" = "$asset" ] || [ "$a" = "$before" ] || gh release delete-asset "$tag" "$a" -R "$WEB_REPO" -y
    done
    rm -rf "$(dirname "$file")"
    ;;
  published) say "$(notes | jq -c '.published = true')" ;;
  *) echo "unknown: $1" >&2; exit 2 ;;
esac
