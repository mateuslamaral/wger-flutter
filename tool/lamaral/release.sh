#!/usr/bin/env bash
# Freya (lamaral fork) — one command from a committed `lamaral` HEAD to a TestFlight build with a matching tag.
# Plan: health runbooks/freya-groundwork-PLAN.md G7 (convention 9).
# Order: apply + tests → leak/strict guard → build → archive checks → tag locally → upload → push.
# The tag exists before the upload; an EXIT trap removes it if anything fails before the upload has succeeded.
#
# usage: tool/lamaral/release.sh <build-number> [--dry-run]   # build-number = YYYYMMDDnn, e.g. 2026121406
#        tool/lamaral/release.sh <build-number> --push-only   # resume: push branch + existing tag, nothing else
#
# Test hook: FREYA_RELEASE_FAIL_AT=upload makes step 6 fail before xcodebuild runs (trap check).
# Upload uses the Xcode-signed-in account (no API key, no secret in the repo), as for builds 02–05.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

usage() {
  echo "usage: tool/lamaral/release.sh <build-number> [--dry-run]   (build-number = YYYYMMDDnn)" >&2
  echo "       tool/lamaral/release.sh <build-number> --push-only" >&2
  exit 2
}
die() { echo "release: $*" >&2; exit 1; }

[ $# -ge 1 ] || usage
B=$1; shift
MODE=release
case "${1:-}" in
  '') ;;
  --dry-run) MODE=dry ;;
  --push-only) MODE=push ;;
  *) usage ;;
esac
[ $# -le 1 ] || usage
[[ "$B" =~ ^20[0-9]{8}$ ]] || usage
TAG="lamaral-$B"
FLUTTER=${FLUTTER:-$HOME/sdk/flutter-3.47.9/bin/flutter}
mkdir -p build/lamaral

branch=$(git rev-parse --abbrev-ref HEAD)
[ "$branch" = lamaral ] || die "branch is '$branch', not lamaral"

features_line() { grep -v '^#' tool/lamaral/features.conf | grep -v '^[[:space:]]*$' | paste -sd' ' -; }

# Steps 7 + 8, shared by a full release and --push-only.
push_and_summary() {
  if [ "$MODE" = dry ]; then
    echo "dry run: would push: git push origin lamaral $TAG"
  elif ! git push origin lamaral "$TAG"; then
    echo "uploaded OK; push failed — run: tool/lamaral/release.sh $B --push-only" >&2
    exit 1
  fi
  local counts='(see test log)' ipa='n/a'
  if [ -f "build/lamaral/release-$B-tests.log" ]; then
    counts=$(grep -E '^passed [0-9]+' "build/lamaral/release-$B-tests.log" | tail -1 | sed 's/  */ /g')
  fi
  [ -f build/ios/ipa/wger.ipa ] && ipa=$(du -h build/ios/ipa/wger.ipa | cut -f1 | tr -d ' ')
  echo "| $B | $TAG | $(git rev-parse --short HEAD) | $(features_line) | $counts | $ipa |"
}

if [ "$MODE" = push ]; then
  git rev-parse -q --verify "refs/tags/$TAG" >/dev/null || die "tag $TAG does not exist locally (see runbook: confirm the build in App Store Connect, recreate the tag at HEAD, then --push-only)"
  [ "$(git rev-parse "$TAG^{commit}")" = "$(git rev-parse HEAD)" ] || die "tag $TAG does not point at HEAD"
  push_and_summary
  exit 0
fi

# --- 1. Preconditions -------------------------------------------------------------------------------------------------
# Capture first: `cmd | grep -q` under pipefail fails when grep exits early (SIGPIPE to cmd).
fv=$("$FLUTTER" --version 2>/dev/null || true)
[[ "$fv" == *'Flutter 3.47.9'* ]] || die "$FLUTTER is not Flutter 3.47.9"
[ -z "$(git status --porcelain -- tool lib/lamaral test/lamaral)" ] || die "commit our code first (tool/, lib/lamaral, test/lamaral are dirty)"
! git rev-parse -q --verify "refs/tags/$TAG" >/dev/null || die "tag $TAG already exists"
highest=$(git tag -l 'lamaral-20*' | sed 's/^lamaral-//' | grep -E '^[0-9]{10}$' | sort -n | tail -1 || true)
[ -z "$highest" ] || [ "$B" -gt "$highest" ] || die "build $B is not greater than the highest tag (lamaral-$highest)"
git fetch -q origin lamaral || die "git fetch origin lamaral failed"
git merge-base --is-ancestor origin/lamaral HEAD || die "origin/lamaral is not an ancestor of HEAD (diverged)"
xv=$(xcodebuild -version 2>/dev/null || true)
[[ "$xv" == 'Xcode 27.2'* ]] || echo "WARNING: Xcode is not 27.2 (${xv%%$'\n'*})"

# --- 2. Apply + tests (includes the leak guard on HEAD), then the strict guard ---------------------------------------
tool/lamaral/test.sh all 2>&1 | tee "build/lamaral/release-$B-tests.log"
MANIFEST=(ios/Runner.xcodeproj/project.pbxproj ios/Runner/Info.plist ios/fastlane/Appfile
          ios/Runner/Assets.xcassets/AppIcon.appiconset)
while IFS= read -r l; do MANIFEST+=("$l"); done < <(python3 tool/lamaral/patchlib.py targets)
stray=$(git status --porcelain --untracked-files=no | cut -c4- \
        | while IFS= read -r p; do
            ok=0; for m in "${MANIFEST[@]}"; do case "$p" in "$m"|"$m"/*) ok=1 ;; esac; done
            [ "$ok" = 1 ] || echo "$p"
          done)
[ -z "$stray" ] || die "tracked changes outside the patch manifest:
$stray"
echo "strict guard OK"

# --- 3. Build ---------------------------------------------------------------------------------------------------------
"$FLUTTER" build ipa --release --build-number="$B"

# --- 4. Archive checks ------------------------------------------------------------------------------------------------
PB=/usr/libexec/PlistBuddy
APP=build/ios/archive/Runner.xcarchive/Products/Applications/Runner.app
EXT="$APP/PlugIns/WgerRestWidget.appex"
[ -d "$EXT" ] || die "widget extension not found at $EXT"
check() { # <plist> <key> <expected>
  local v; v=$("$PB" -c "Print :$2" "$1/Info.plist" 2>/dev/null || echo '<missing>')
  [ "$v" = "$3" ] || die "archive check: $1 $2 = '$v', expected '$3'"
}
check "$APP" CFBundleVersion "$B"
check "$EXT" CFBundleVersion "$B"
check "$APP" CFBundleIdentifier org.lamaral.wger
check "$EXT" CFBundleIdentifier org.lamaral.wger.rest
check "$APP" CFBundleDisplayName Freya
check "$APP" ITSAppUsesNonExemptEncryption false
check "$APP" NSSupportsLiveActivities true
[ -f build/ios/ipa/wger.ipa ] || die "build/ios/ipa/wger.ipa missing"
echo "archive checks OK"

# --- 5. Tag locally (before upload) -----------------------------------------------------------------------------------
git tag -a "$TAG" -m "Freya build $B · features: $(features_line) · base 0c0ff53d + #1409 08b19250/0b262c4f · HEAD $(git rev-parse --short HEAD)"
# EXIT (not ERR): also covers `exit` from die and failures inside functions.
untag_on_failure() {
  local rc=$?
  if [ "$rc" != 0 ] && [ "$TAG_KEEP" = 0 ]; then
    git tag -d "$TAG" >/dev/null 2>&1 || true
    echo "release FAILED before upload completed: local tag $TAG removed" >&2
  fi
}
TAG_KEEP=0
trap untag_on_failure EXIT
echo "tagged $TAG (local)"

if [ "$MODE" = dry ]; then
  echo "dry run: would upload build/ios/archive/Runner.xcarchive (xcodebuild -exportArchive, destination upload, team HG522KG7YY)"
  push_and_summary
  trap - EXIT
  git tag -d "$TAG" >/dev/null
  echo "dry run OK: local tag $TAG removed, nothing uploaded or pushed"
  exit 0
fi

# --- 6. Upload --------------------------------------------------------------------------------------------------------
[ "${FREYA_RELEASE_FAIL_AT:-}" != upload ] || false   # test hook (trap check)
WORK=$(mktemp -d -t freya-release)
cat > "$WORK/ExportOptions.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>upload</string>
  <key>teamID</key><string>HG522KG7YY</string>
  <key>signingStyle</key><string>automatic</string>
  <key>testFlightInternalTestingOnly</key><true/>
  <key>manageAppVersionAndBuildNumber</key><false/>
  <key>uploadSymbols</key><true/>
</dict></plist>
EOF
plutil -lint "$WORK/ExportOptions.plist" >/dev/null
xcodebuild -exportArchive -archivePath build/ios/archive/Runner.xcarchive \
  -exportOptionsPlist "$WORK/ExportOptions.plist" -exportPath "$WORK/export" -allowProvisioningUpdates \
  2>&1 | tee "build/lamaral/upload-$B.log"
grep -q '\*\* EXPORT SUCCEEDED \*\*' "build/lamaral/upload-$B.log"
TAG_KEEP=1                     # the build is on App Store Connect: from here on the tag must stay
echo "uploaded build $B"

# --- 7 + 8. Push, summary ---------------------------------------------------------------------------------------------
push_and_summary
