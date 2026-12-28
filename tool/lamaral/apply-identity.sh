#!/usr/bin/env bash
# Re-brand the upstream wger app as the private build "Freya" (Norse goddess) and apply the Freya patches.
# Output is never committed; re-run after every rebase or patch edit.
# Plans: health repo runbooks/wger-app-fork-PLAN.md §2, freya-groundwork-PLAN.md §G2 (decision E3), contract v3.
#
# usage: apply-identity.sh [--restore-only] [--only <patch,…>]
#   (no args)        restore the patch manifest from HEAD, then patchlib run → shell identity → asserts
#   --restore-only   restore the manifest from HEAD and stop (clean upstream tree; rebase runbook §6.1)
#   --only a,b       run only these patch files (e.g. 00_identity,10_l10n_fixes); the shell identity always runs
set -euo pipefail
cd "$(dirname "$0")/../.."

RESTORE_ONLY=0
ONLY=
while [ $# -gt 0 ]; do
  case "$1" in
    --restore-only) RESTORE_ONLY=1 ;;
    --only) ONLY="${2:?--only needs a value}"; shift ;;
    -h|--help) sed -n '2,10p' "$0"; exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
  shift
done

TEAM=HG522KG7YY            # Apple team id (public, appears in every signed build)
APP_ID=org.lamaral.wger
REST_ID=org.lamaral.wger.rest
DISPLAY_NAME='Freya'

PBX=ios/Runner.xcodeproj/project.pbxproj
PLIST=ios/Runner/Info.plist
PB=/usr/libexec/PlistBuddy
ICON_DIR=ios/Runner/Assets.xcassets/AppIcon.appiconset

# --- 0. Restore the manifest from HEAD (DG1; always — there is no --no-restore, decision E3) -------------------------
SHELL_TARGETS=("$PBX" "$PLIST" ios/fastlane/Appfile "$ICON_DIR")
PY_TARGETS=()
while IFS= read -r l; do PY_TARGETS+=("$l"); done < <(python3 tool/lamaral/patchlib.py targets)   # bash 3.2: no mapfile
[ "${#PY_TARGETS[@]}" -gt 0 ] || { echo "patchlib.py targets returned nothing" >&2; exit 1; }
MANIFEST=("${SHELL_TARGETS[@]}" "${PY_TARGETS[@]}")
mkdir -p build/lamaral
# Backup of what the restore discards. Icons excluded (regenerated from tool/lamaral/icon-1024.png on every apply,
# and ~1.7 MB of binary per backup); only the last 10 backups are kept.
git diff --binary -- "${MANIFEST[@]}" ":(exclude)$ICON_DIR" > "build/lamaral/pre-apply-$(date +%Y%m%d-%H%M%S).diff"
{ ls -1t build/lamaral/pre-apply-*.diff 2>/dev/null || true; } | tail -n +11 | while IFS= read -r old; do rm -f "$old"; done
# A restored tree has no valid drift baseline until the next successful apply.
restore() { rm -f build/lamaral/manifest.sha256; git restore --source=HEAD --worktree -- "${MANIFEST[@]}"; }
restore
# Guard: no other tracked change in upstream code (warning here, failure in release.sh).
stray=$(git status --porcelain --untracked-files=no -- ios lib ':!lib/lamaral' \
        | grep -vFf <(printf '%s\n' "${MANIFEST[@]}") || true)
[ -z "$stray" ] || { echo "WARNING upstream files changed outside the patch manifest:"; echo "$stray"; }
if [ "$RESTORE_ONLY" = 1 ]; then echo "restored clean upstream"; exit 0; fi

# From here on until the asserts pass, any failure or interrupt puts the manifest back to HEAD: never a half-patched
# tree (DG2).
on_fail() { trap - ERR INT TERM; restore; echo "apply-identity FAILED: manifest restored to HEAD" >&2; exit 1; }
trap on_fail ERR INT TERM

# The icon master must be a real 1024 PNG before anything is written.
ICON_SRC=tool/lamaral/icon-1024.png
[ -s "$ICON_SRC" ] || { echo "$ICON_SRC missing or empty" >&2; on_fail; }
[ "$(sips -g format "$ICON_SRC" 2>/dev/null | awk '/format/{print $2}')" = png ] || { echo "$ICON_SRC is not a PNG" >&2; on_fail; }
[ "$(sips -g pixelWidth "$ICON_SRC" 2>/dev/null | awk '/pixelWidth/{print $2}')" = 1024 ] || { echo "$ICON_SRC is not 1024 px wide" >&2; on_fail; }

# --- 1. Patches: one transaction (edits + lib/lamaral/feature_roster.dart + .arb_applied) ----------------------------
python3 tool/lamaral/patchlib.py run ${ONLY:+--only "$ONLY"}

# --- 2. Shell identity (unchanged from build 05) --------------------------------------------------------------------
# Extension first (its id contains the app id as a prefix).
sed -i '' \
  -e "s/PRODUCT_BUNDLE_IDENTIFIER = de\.wger\.flutter\.community\.rest;/PRODUCT_BUNDLE_IDENTIFIER = ${REST_ID};/" \
  -e "s/PRODUCT_BUNDLE_IDENTIFIER = de\.wger\.flutter\.community;/PRODUCT_BUNDLE_IDENTIFIER = ${APP_ID};/" \
  -e "s/DEVELOPMENT_TEAM = U92KZ4HZ4C;/DEVELOPMENT_TEAM = ${TEAM};/" \
  "$PBX"
# Per-target profile for release.sh FREYA_SIGNING=key (manual signing on the command line). The variables are unset
# by default, so the specifier is empty and automatic signing is unchanged.
perl -pi -e 's{^(\t+)PRODUCT_BUNDLE_IDENTIFIER = \Q'"${REST_ID}"'\E;\n}{$&$1PROVISIONING_PROFILE_SPECIFIER = "\$(FREYA_PROFILE_REST)";\n}; s{^(\t+)PRODUCT_BUNDLE_IDENTIFIER = \Q'"${APP_ID}"'\E;\n}{$&$1PROVISIONING_PROFILE_SPECIFIER = "\$(FREYA_PROFILE_RUNNER)";\n}' "$PBX"

# Insert two keys right after the top-level <dict> (text edit keeps the diff to 4 lines; PlistBuddy reformats the file).
perl -0pi -e 's{\n\t<key>CFBundleDisplayName</key>\n\t<string>[^<]*</string>}{}g; s{\n\t<key>ITSAppUsesNonExemptEncryption</key>\n\t<(?:true|false)/>}{}g' "$PLIST"
perl -0pi -e "s{<dict>}{<dict>\n\t<key>CFBundleDisplayName</key>\n\t<string>${DISPLAY_NAME}</string>\n\t<key>ITSAppUsesNonExemptEncryption</key>\n\t<false/>}" "$PLIST"
plutil -lint "$PLIST" >/dev/null
[ "$($PB -c 'Print :CFBundleDisplayName' "$PLIST")" = "$DISPLAY_NAME" ] || { echo "display name not set"; false; }
[ "$($PB -c 'Print :ITSAppUsesNonExemptEncryption' "$PLIST")" = false ] || { echo "encryption key not set"; false; }

if [ -f ios/fastlane/Appfile ]; then sed -i '' "s/de\.wger\.flutter\.community/${APP_ID}/" ios/fastlane/Appfile; fi

# App icon: every file in the iOS icon set is named <pixels>.png; regenerate each from our 1024 master (RGB, no alpha).
ICONS=("$ICON_DIR"/*.png)
[ -e "${ICONS[0]}" ] || { echo "no PNGs in $ICON_DIR" >&2; on_fail; }
for f in "${ICONS[@]}"; do
  px=$(basename "$f" .png)
  sips -s format png -z "$px" "$px" "$ICON_SRC" --out "$f" >/dev/null
done

# --- 3. Asserts (ERR traps don't fire in conditions: explicit fail flag; the ERR/INT/TERM trap stays armed) ---------
fail=0
# Icons really patched: every PNG differs from HEAD and equals a fresh render (a Google-Drive sync once wrote the old
# copies back right after the restore, silently shipping upstream's icon).
RENDER=$(mktemp -d -t freya-icons)
for f in "${ICONS[@]}"; do
  px=$(basename "$f" .png)
  sips -s format png -z "$px" "$px" "$ICON_SRC" --out "$RENDER/$px.png" >/dev/null
  now=$(md5 -q "$f")
  [ "$now" = "$(md5 -q "$RENDER/$px.png")" ] || { echo "icon $f does not match a fresh render"; fail=1; }
  [ "$now" != "$(git show "HEAD:$f" | md5 -q)" ] || { echo "icon $f is still upstream's (HEAD) copy"; fail=1; }
done
rm -rf "$RENDER"
[ "$(sips -g hasAlpha "$ICON_DIR/1024.png" | awk '/hasAlpha/{print $2}')" = no ] || { echo "icon has alpha (App Store rejects it)"; fail=1; }
[ "$(sips -g pixelWidth "$ICON_DIR/1024.png" | awk '/pixelWidth/{print $2}')" = 1024 ] || { echo "1024 icon has wrong size"; fail=1; }
n_app=$(grep -c "PRODUCT_BUNDLE_IDENTIFIER = ${APP_ID};" "$PBX" || true)
n_rest=$(grep -c "PRODUCT_BUNDLE_IDENTIFIER = ${REST_ID};" "$PBX" || true)
n_team=$(grep -c "DEVELOPMENT_TEAM = ${TEAM};" "$PBX" || true)
[ "$n_app" = 3 ] || { echo "expected 3 app bundle ids, got $n_app"; fail=1; }
[ "$n_rest" = 3 ] || { echo "expected 3 rest bundle ids, got $n_rest"; fail=1; }
[ "$n_team" = 6 ] || { echo "expected 6 team lines, got $n_team"; fail=1; }
n_prof_app=$(grep -c 'PROVISIONING_PROFILE_SPECIFIER = "$(FREYA_PROFILE_RUNNER)";' "$PBX" || true)
n_prof_rest=$(grep -c 'PROVISIONING_PROFILE_SPECIFIER = "$(FREYA_PROFILE_REST)";' "$PBX" || true)
n_prof=$(grep -c 'PROVISIONING_PROFILE_SPECIFIER' "$PBX" || true)
[ "$n_prof_app" = 3 ] && [ "$n_prof_rest" = 3 ] && [ "$n_prof" = 6 ] \
  || { echo "expected 3+3 profile specifiers (FREYA_PROFILE_RUNNER/REST), got $n_prof_app+$n_prof_rest of $n_prof"; fail=1; }
if grep -rn "de\.wger\.flutter\.community\|U92KZ4HZ4C" ios/ --exclude-dir=metadata; then
  echo "upstream identity still present (above)"; fail=1
fi
# Per-count marker assert (convention 7): every comment marker occurs exactly `count` times in lib/ + ios/.
expected=$(python3 tool/lamaral/patchlib.py markers ${ONLY:+--only "$ONLY"} | sort)
actual=$(grep -rhoE 'lamaral:(identity|l10n|hooks|reminders|live_activity|widget|passkeys|app_lock|watch|gym_ui):[a-z0-9-]+' lib ios 2>/dev/null \
         | sort | uniq -c | awk '{print $1 "\t" $2}' | sort || true)
if [ "$expected" != "$actual" ]; then
  echo "marker mismatch (expected < > actual):"; diff <(echo "$expected") <(echo "$actual") || true; fail=1
fi
# Every recorded ARB edit is present (differs from HEAD in its file).
python3 tool/lamaral/manifest.py arb-check || fail=1
if [ "$fail" != 0 ]; then on_fail; fi
trap - ERR INT TERM

# Drift guard baseline: hash of every manifest file as applied (test.sh / release.sh re-check it).
python3 tool/lamaral/manifest.py hash > build/lamaral/manifest.sha256

feats=$(grep -vE '^[[:space:]]*(#|$)' tool/lamaral/features.conf | paste -sd' ' -)
echo "identity OK: ${APP_ID} / ${REST_ID} / team ${TEAM} / '${DISPLAY_NAME}'; patches OK (features: ${feats})"
