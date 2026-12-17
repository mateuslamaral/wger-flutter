#!/usr/bin/env bash
# Path (a): copy a separately archived watch app into Runner.xcarchive/.../Runner.app/Watch/ (+ dSYM), then export.
# usage: inject-a.sh <Runner.xcarchive> <FreyaWatch.xcarchive>
set -euo pipefail
R=$1; W=$2
APP="$R/Products/Applications/Runner.app"
mkdir -p "$APP/Watch"
rm -rf "$APP/Watch/FreyaWatch.app"
ditto "$W/Products/Applications/FreyaWatch.app" "$APP/Watch/FreyaWatch.app"
ditto "$W/dSYMs/FreyaWatch.app.dSYM" "$R/dSYMs/FreyaWatch.app.dSYM"
PB=/usr/libexec/PlistBuddy
pv=$($PB -c 'Print :CFBundleVersion' "$APP/Info.plist"); wv=$($PB -c 'Print :CFBundleVersion' "$APP/Watch/FreyaWatch.app/Info.plist")
ps=$($PB -c 'Print :CFBundleShortVersionString' "$APP/Info.plist"); ws=$($PB -c 'Print :CFBundleShortVersionString' "$APP/Watch/FreyaWatch.app/Info.plist")
echo "phone $ps ($pv) / watch $ws ($wv)"
[ "$pv" = "$wv" ] && [ "$ps" = "$ws" ] || { echo "version mismatch" >&2; exit 1; }
