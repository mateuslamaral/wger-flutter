#!/usr/bin/env bash
# Re-brand the upstream wger app as Mateus's private build "Freya" (Norse goddess; App Store Connect app 6847155372).
# Idempotent: re-run after every rebase onto upstream; it never needs to be merged.
# Plan: health repo runbooks/wger-app-fork-PLAN.md §2.
set -euo pipefail
cd "$(dirname "$0")/../.."

TEAM=HG522KG7YY            # Apple team id (public, appears in every signed build)
APP_ID=org.lamaral.wger
REST_ID=org.lamaral.wger.rest
DISPLAY_NAME='Freya'

PBX=ios/Runner.xcodeproj/project.pbxproj
PLIST=ios/Runner/Info.plist
PB=/usr/libexec/PlistBuddy

# Extension first (its id contains the app id as a prefix).
sed -i '' \
  -e "s/PRODUCT_BUNDLE_IDENTIFIER = de\.wger\.flutter\.community\.rest;/PRODUCT_BUNDLE_IDENTIFIER = ${REST_ID};/" \
  -e "s/PRODUCT_BUNDLE_IDENTIFIER = de\.wger\.flutter\.community;/PRODUCT_BUNDLE_IDENTIFIER = ${APP_ID};/" \
  -e "s/DEVELOPMENT_TEAM = U92KZ4HZ4C;/DEVELOPMENT_TEAM = ${TEAM};/" \
  "$PBX"

# Insert two keys right after the top-level <dict> (text edit keeps the diff to 4 lines; PlistBuddy reformats the file).
perl -0pi -e 's{\n\t<key>CFBundleDisplayName</key>\n\t<string>[^<]*</string>}{}g; s{\n\t<key>ITSAppUsesNonExemptEncryption</key>\n\t<(?:true|false)/>}{}g' "$PLIST"
perl -0pi -e "s{<dict>}{<dict>\n\t<key>CFBundleDisplayName</key>\n\t<string>${DISPLAY_NAME}</string>\n\t<key>ITSAppUsesNonExemptEncryption</key>\n\t<false/>}" "$PLIST"
plutil -lint "$PLIST" >/dev/null
[ "$($PB -c 'Print :CFBundleDisplayName' "$PLIST")" = "$DISPLAY_NAME" ] || { echo "display name not set"; exit 1; }
[ "$($PB -c 'Print :ITSAppUsesNonExemptEncryption' "$PLIST")" = false ] || { echo "encryption key not set"; exit 1; }

[ -f ios/fastlane/Appfile ] && sed -i '' "s/de\.wger\.flutter\.community/${APP_ID}/" ios/fastlane/Appfile

# App icon: every file in the iOS icon set is named <pixels>.png; regenerate each from our 1024 master (RGB, no alpha).
ICON_SRC=tool/lamaral/icon-1024.png
ICON_DIR=ios/Runner/Assets.xcassets/AppIcon.appiconset
for f in "$ICON_DIR"/*.png; do
  px=$(basename "$f" .png)
  sips -s format png -z "$px" "$px" "$ICON_SRC" --out "$f" >/dev/null
done
[ "$(sips -g hasAlpha "$ICON_DIR/1024.png" | awk '/hasAlpha/{print $2}')" = no ] || { echo "icon has alpha (App Store rejects it)"; exit 1; }
[ "$(sips -g pixelWidth "$ICON_DIR/1024.png" | awk '/pixelWidth/{print $2}')" = 1024 ] || { echo "1024 icon has wrong size"; exit 1; }

# In-app name and simplified login (exact-match edits; fails loudly if upstream moved the code).
python3 tool/lamaral/freya_patch.py

# --- asserts ---
fail=0
n_app=$(grep -c "PRODUCT_BUNDLE_IDENTIFIER = ${APP_ID};" "$PBX" || true)
n_rest=$(grep -c "PRODUCT_BUNDLE_IDENTIFIER = ${REST_ID};" "$PBX" || true)
n_team=$(grep -c "DEVELOPMENT_TEAM = ${TEAM};" "$PBX" || true)
[ "$n_app" = 3 ] || { echo "expected 3 app bundle ids, got $n_app"; fail=1; }
[ "$n_rest" = 3 ] || { echo "expected 3 rest bundle ids, got $n_rest"; fail=1; }
[ "$n_team" = 6 ] || { echo "expected 6 team lines, got $n_team"; fail=1; }
if grep -rn "de\.wger\.flutter\.community\|U92KZ4HZ4C" ios/ --exclude-dir=metadata; then
  echo "upstream identity still present (above)"; fail=1
fi
[ "$fail" = 0 ] && echo "identity OK: ${APP_ID} / ${REST_ID} / team ${TEAM} / '${DISPLAY_NAME}'"
exit "$fail"
