#!/bin/bash
# run_mac_driver.sh <script-file> <empty result folder>
# Runs Tests/MacDriverUITests.swift on a driver script and collects its log and screenshots.
# Needs the logged-in desktop session. The copy under test is SANEBAR_APP_PATH (default /Applications/SaneBar.app).
set -euo pipefail
[ "$#" -eq 2 ] && [ -f "$1" ] || exit 64
app="${SANEBAR_APP_PATH:-/Applications/SaneBar.app}"
[ -d "$app" ] || { echo "No SaneBar at $app" >&2; exit 66; }
mkdir -p "$2"; dest="$(cd "$2" && pwd -P)"
[ -z "$(ls -A "$dest")" ] || { echo "Keep previous results and select a fresh folder." >&2; exit 78; }
work="$HOME/Library/Containers/com.sanebar.app.ProUITests.xctrunner/Data/tmp/sbproof"
mkdir -p "$work"
[ ! -e "$work/out" ] || mv "$work/out" "$work/older-$(date +%Y%m%d-%H%M%S)"
cp "$1" "$work/script.txt"
printf '%s' "$app" > "$work/app.txt"

# The test build registers a second copy of the Safari extension, and Safari then answers "no extension found".
# Keep only the copy under test registered while the driver works.
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
one_extension() {
  pluginkit -mADv -i com.sanebar.app.SafariExtension 2>/dev/null | awk -F'\t' '{print $NF}' | grep '\.appex$' |
    grep -vF "$app/" | while read -r extra; do
      pluginkit -r "$extra" || true
      "$lsregister" -u "${extra%/Contents/PlugIns/*}" >/dev/null 2>&1 || true
      echo "unregistered extension copy $extra"
    done || true
}
( for _ in $(seq 1 1600); do one_extension; sleep 2; done ) > "$dest/extension-copies.log" 2>&1 &
watch=$!
trap 'kill "$watch" 2>/dev/null || true; mv "$work/script.txt" "$dest/script.txt" 2>/dev/null || true' EXIT

rc=0
"$(dirname "$0")/SaneMaster.rb" monitor_tests --scheme SaneBarProUITests \
  --test SaneBarProUITests/MacDriverUITests --timeout 3000 || rc=$?
[ ! -d "$work/out" ] || find "$work/out" -mindepth 1 -maxdepth 1 -exec mv {} "$dest/" \;
one_extension
exit "$rc"
