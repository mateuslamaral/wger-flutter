#!/usr/bin/env bash
# Path (a): copy a separately archived watch app (with its embedded PlugIns/FreyaWatchWidgets.appex) into
# Runner.xcarchive/.../Runner.app/Watch/ (+ the app's and the extension's dSYMs), then export.
# usage: inject-a.sh <Runner.xcarchive> <FreyaWatch.xcarchive>
set -euo pipefail
R=$1; W=$2
APP="$R/Products/Applications/Runner.app"
mkdir -p "$APP/Watch"
rm -rf "$APP/Watch/FreyaWatch.app"
ditto "$W/Products/Applications/FreyaWatch.app" "$APP/Watch/FreyaWatch.app"
for d in FreyaWatch.app.dSYM FreyaWatchWidgets.appex.dSYM; do
  [ -d "$W/dSYMs/$d" ] || { echo "missing $d in the watch archive" >&2; exit 1; }
  ditto "$W/dSYMs/$d" "$R/dSYMs/$d"
done
EXT="$APP/Watch/FreyaWatch.app/PlugIns/FreyaWatchWidgets.appex"
[ -d "$EXT" ] || { echo "FreyaWatchWidgets.appex not embedded" >&2; exit 1; }
PB=/usr/libexec/PlistBuddy
pv=$($PB -c 'Print :CFBundleVersion' "$APP/Info.plist"); wv=$($PB -c 'Print :CFBundleVersion' "$APP/Watch/FreyaWatch.app/Info.plist")
ps=$($PB -c 'Print :CFBundleShortVersionString' "$APP/Info.plist"); ws=$($PB -c 'Print :CFBundleShortVersionString' "$APP/Watch/FreyaWatch.app/Info.plist")
xv=$($PB -c 'Print :CFBundleVersion' "$EXT/Info.plist"); xs=$($PB -c 'Print :CFBundleShortVersionString' "$EXT/Info.plist")
echo "phone $ps ($pv) / watch $ws ($wv) / widgets $xs ($xv)"
[ "$pv" = "$wv" ] && [ "$ps" = "$ws" ] && [ "$pv" = "$xv" ] && [ "$ps" = "$xs" ] || { echo "version mismatch" >&2; exit 1; }
