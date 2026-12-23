#!/usr/bin/env bash
# Installs the prebuilt XcodeGen release on a CI Mac, pinned by version and checksum.
# (Homebrew has no ready-made copy for the Intel Macs and compiles it for 5 to 10 minutes.)
set -euo pipefail

version=2.49.1
sha256=85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b

dir="${RUNNER_TEMP:?run this on a CI runner}/xcodegen-$version"
mkdir -p "$dir"
curl -fsSL --retry 3 -o "$dir/xcodegen.zip" \
  "https://github.com/yonaskolb/XcodeGen/releases/download/$version/xcodegen.zip"
echo "$sha256  $dir/xcodegen.zip" | shasum -a 256 -c -
unzip -q -o "$dir/xcodegen.zip" -d "$dir"
echo "$dir/xcodegen/bin" >> "$GITHUB_PATH"
"$dir/xcodegen/bin/xcodegen" --version
