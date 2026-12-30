#!/usr/bin/env bash
# Freya (lamaral fork) — one command from a committed `lamaral` HEAD to a TestFlight build with a matching tag.
# Plan: health runbooks/freya-groundwork-PLAN.md G7 (convention 9).
# Order: apply + tests (test.sh all, incl. verify-known + swift) → strict guard → manifest hash → build (drift
# re-checked right before and after) → archive checks → tag locally → upload → atomic push of branch + tag.
# The tag exists before the upload; an EXIT trap removes it on failure, but only until the export/upload starts:
# from then on a failed run may still have delivered the build, so the tag is kept and must be resolved by hand —
# unless the export log proves it failed on signing/account before anything was uploaded (release_guard.py).
# Stale-IPA guard (review R1, build 09): build/ios/ipa and build/ios/archive are deleted before the build, and the
# IPA must be announced by flutter ("Built IPA to") and be newer than the build start (`flutter build ipa` exits 0
# even when its IPA export fails).
#
# usage: tool/lamaral/release.sh <build-number> [--dry-run]   # build-number = YYYYMMDDnn, e.g. 2026121406
#        tool/lamaral/release.sh <build-number> --push-only   # resume: push branch + existing tag, nothing else
#        tool/lamaral/release.sh --unattended [--dry-run]     # nobody at the Mac (below)
#        tool/lamaral/release.sh --check-signing              # monthly: days left of the certificate and profiles
#
# Unattended (plan: unattended-signing-plan.md v2; runbook: health runbooks/freya-release-signing.md §5):
#   Settings come only from release.conf (FREYA_RELEASE_CONF, default ~/Library/Application Support/Freya/
#   release.conf, parsed by unattended.py, never sourced): key mode with the local signing folder, and optionally the
#   internal TestFlight group. The same variables set in the environment are refused. The build number is the next
#   free YYYYMMDDnn (São Paulo date). Refuses unless HEAD == origin/lamaral (only reviewed code, nothing to push but
#   the tag), on AC power, lid open, Xcode past its first launch. caffeinate keeps the Mac awake in the background.
#   After the upload it follows the build until App Store Connect has processed it and an internal group has it.
#   Every run ends with one status line (also in build/lamaral/status-<build>.txt): OK, or the step that failed.
#   --check-signing reads the same release.conf and fails when the certificate or a profile has under 60 days left.
#   Review gate: every real upload, unattended or by hand (account or key mode), refuses to start, before anything is
#   built, unless reviews/<commit>.review next to release.conf (FREYA_RELEASE_CONF's folder; by hand too) records goals
#   and requirements met and the UI, usability and security reviews passed for exactly the commit released, each by
#   someone other than the author (format: unattended.py review). The record lives outside the repo, so a coding
#   session's commits can never carry it. Dry runs and --check-signing go on without it; the unattended ones say that a
#   real release would be refused.
#   The record guards against forgetting the reviews; it is not proof that they happened (anyone at this Mac can write it).
#
# Test hook: FREYA_RELEASE_FAIL_AT=upload makes step 6 fail before the upload runs (trap check).
#
# Signing (FREYA_SIGNING):
#   account (default) — Xcode's signed-in Apple ID signs (cloud signing) and uploads, as for builds 02–05.
#   key — no Xcode account needed: an Apple Distribution certificate and App Store profiles from the password
#         manager sign an offline export, and a Developer-role App Store Connect key uploads it with altool
#         (tool/lamaral/signing.sh; needs FREYA_SIGNING_OP_ITEM, or FREYA_SIGNING_DIR for --unattended). No key material is ever kept in the repo
#         (release_guard.py no-asc-key + no-signing-files). Rollback = FREYA_SIGNING=account.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

usage() {
  echo "usage: tool/lamaral/release.sh <build-number> [--dry-run]   (build-number = YYYYMMDDnn)" >&2
  echo "       tool/lamaral/release.sh <build-number> --push-only" >&2
  echo "       tool/lamaral/release.sh --unattended [--dry-run]" >&2
  echo "       tool/lamaral/release.sh --check-signing" >&2
  exit 2
}
die() { echo "release: $*" >&2; exit 1; }

# Status line from the very start: every run, however early it stops (arguments, release.conf, network, branch),
# ends with one line, also written to build/lamaral/status-last.txt and, once the number is known,
# build/lamaral/status-<build>.txt. A run that ends without one counts as failed (runbook §5.3).
mkdir -p build/lamaral
# Overwritten by the final line: if this one stays, the run was stopped before it could write one (killed, the Mac
# asleep or restarted), and that counts as a failure. Never the previous run's OK.
echo "STARTED $(date -u +%Y-%m-%dT%H:%M:%SZ): release.sh $* (no final status line yet: if this stays, the run was stopped)" \
  >build/lamaral/status-last.txt
LABEL='FREYA RELEASE'
B=''
TAG=''
STEP=arguments                 # the step a failure is reported at
STATUS_OK=''                   # the status line of a successful run, set where it ends
TAG_SET=0
TAG_KEEP=0
# shellcheck source=tool/lamaral/signing.sh
. tool/lamaral/signing.sh
# EXIT (not ERR): also covers `exit` from die and failures inside functions. Removes the local tag while nothing can
# have been uploaded (TAG_KEEP=0) and always deletes the key-mode signing material (temp keychain, files, profiles).
on_exit() {
  local rc=$? line
  if [ "$TAG_SET" = 1 ] && [ "$rc" != 0 ]; then
    if [ "$TAG_KEEP" = 0 ]; then
      git tag -d "$TAG" >/dev/null 2>&1 || true
      echo "release FAILED before the upload started: local tag $TAG removed" >&2
    else
      echo "release FAILED after the upload started: build $B may already be on App Store Connect." >&2
      echo "  Verify in App Store Connect (TestFlight → builds). Delivered → tool/lamaral/release.sh $B --push-only" >&2
      echo "  Not delivered → git tag -d $TAG, fix, and release again with a NEW build number." >&2
    fi
  fi
  signing_cleanup
  # Every successful end sets STATUS_OK. Exit 0 without it means the run was cut short (e.g. a signal that left
  # the shell with status 0): a failure, never an OK.
  [ "$rc" != 0 ] || [ -n "$STATUS_OK" ] || { rc=1; STEP="$STEP (ended early, no final step reached)"; }
  if [ "$rc" = 0 ]; then line=$STATUS_OK
  else line="$LABEL${B:+ $B} FAILED at step '$STEP' (exit $rc): see the lines above and build/lamaral/"
  fi
  echo "$line" >build/lamaral/status-last.txt 2>/dev/null || true
  [ -z "$B" ] || echo "$line" >"build/lamaral/status-$B.txt" 2>/dev/null || true
  echo "$line"
  exit "$rc"                   # the script's exit status matches its status line
}
trap on_exit EXIT
trap 'exit 130' INT TERM
trap 'exit 129' HUP           # the terminal or session that runs this closed

[ $# -ge 1 ] || usage
UNATTENDED=0
MODE=release
case "$1" in
  --unattended)
    UNATTENDED=1; shift
    case "${1:-}" in '') ;; --dry-run) MODE=dry; shift ;; *) usage ;; esac
    [ $# -eq 0 ] || usage ;;
  --check-signing)
    MODE=check; LABEL='FREYA SIGNING CHECK'; shift
    [ $# -eq 0 ] || usage ;;
  *)
    [[ "$1" =~ ^20[0-9]{8}$ ]] || usage
    B=$1; shift
    case "${1:-}" in
      '') ;;
      --dry-run) MODE=dry ;;
      --push-only) MODE=push ;;
      *) usage ;;
    esac
    [ $# -le 1 ] || usage ;;
esac

CONF=${FREYA_RELEASE_CONF:-"$HOME/Library/Application Support/Freya/release.conf"}
REVIEWS="$(dirname "$CONF")/reviews"        # review records (header: review gate), for every real upload
# Unattended and the monthly check: settings from release.conf only (parsed, never sourced).
if [ "$UNATTENDED" = 1 ] || [ "$MODE" = check ]; then
  STEP=settings
  for v in FREYA_SIGNING FREYA_SIGNING_DIR FREYA_SIGNING_OP_ITEM FREYA_TESTFLIGHT_GROUP; do
    [ -z "${!v:-}" ] || die "$v is set in the environment: this mode reads its settings from release.conf only"
  done
  conf_out=$(python3 tool/lamaral/unattended.py conf "$CONF") || die "release.conf ($CONF) is not usable (above)"
  while IFS=$'\t' read -r k v; do
    case "$k" in FREYA_SIGNING|FREYA_SIGNING_DIR|FREYA_TESTFLIGHT_GROUP) export "$k=$v" ;; esac
  done <<<"$conf_out"
fi
if [ "$UNATTENDED" = 1 ]; then
  STEP=build-number
  git fetch -q --tags origin || die "git fetch --tags origin failed (network?)"
  # shellcheck disable=SC2046  # one tag per word
  B=$(python3 tool/lamaral/unattended.py next-build "$(TZ=America/Sao_Paulo date +%Y%m%d)" \
        $(git tag -l 'lamaral-20*' | sed 's/^lamaral-//')) || die "no build number (above)"
  echo "unattended: build number $B"
fi
TAG="lamaral-$B"
SIGNING=${FREYA_SIGNING:-account}
case "$SIGNING" in account|key) ;; *) die "FREYA_SIGNING must be 'account' or 'key', not '$SIGNING'" ;; esac
FLUTTER=${FLUTTER:-$HOME/sdk/flutter-3.47.9/bin/flutter}

STEP=branch
branch=$(git rev-parse --abbrev-ref HEAD)
[ "$MODE" = check ] || [ "$branch" = lamaral ] || die "branch is '$branch', not lamaral"

# The review record of a commit (header: review gate). Prints the summary or the problems; status 1 when incomplete.
review_check() { python3 tool/lamaral/unattended.py review "$REVIEWS" "$1" "$PWD"; }
review_refused() { # <commit>
  die "no complete review record for $1 in $REVIEWS (above): a real release needs goals and requirements met and UI, usability and security reviews passed, each by someone other than the author; nothing was built"
}
review_refusal_note() { # <commit> <what goes on anyway>
  echo "NOTE: a real release of $(git rev-parse --short "$1") would be refused at step 'review' (above); $2"
}

features_line() { grep -v '^#' tool/lamaral/features.conf | grep -v '^[[:space:]]*$' | paste -sd' ' -; }

# Steps 7 + 8, shared by a full release and --push-only. Unattended: the tag only (HEAD is origin/lamaral already,
# so nothing else needs pushing, and nothing merged on GitHub or committed here during the run can go along or make
# the push fail after the upload).
push_and_summary() {
  if [ "$UNATTENDED" = 1 ]; then
    if [ "$MODE" = dry ]; then
      echo "dry run: would push: git push origin refs/tags/$TAG"
    elif ! git push origin "refs/tags/$TAG"; then
      echo "uploaded OK; tag push failed — run: git push origin refs/tags/$TAG" >&2
      exit 1
    fi
  elif [ "$MODE" = dry ]; then
    echo "dry run: would push: git push --atomic origin lamaral $TAG"
  elif ! git push --atomic origin lamaral "$TAG"; then
    echo "uploaded OK; push failed — run: tool/lamaral/release.sh $B --push-only" >&2
    exit 1
  fi
  local counts='(see test log)' ipa='n/a'
  if [ -f "build/lamaral/release-$B-tests.log" ]; then
    counts=$(grep -E '^passed [0-9]+' "build/lamaral/release-$B-tests.log" | tail -1 | sed 's/  */ /g')
  fi
  local f=${UPLOAD_IPA:-build/ios/ipa/wger.ipa}       # key mode: the exported IPA that was uploaded
  [ -f "$f" ] && ipa=$(du -h "$f" | cut -f1 | tr -d ' ')
  echo "| $B | $TAG | $(git rev-parse --short HEAD) | $(features_line) | $counts | $ipa |"
}

if [ "$MODE" = check ]; then
  STEP=signing-check
  review_check "$(git rev-parse HEAD)" || review_refusal_note HEAD "the signing check goes on"
  signing_preflight
  signing_setup
  if ! signing_days_ok "$SIGN_MIN_DAYS"; then
    STEP="renewal due ($SIGN_MIN_DAYS days left, limit $SIGN_RENEW_DAYS)"
    die "renew the certificate and profiles now: the soonest expires in $SIGN_MIN_DAYS days (runbook §4)"
  fi
  STATUS_OK="FREYA SIGNING CHECK OK: the certificate and four profiles have $SIGN_MIN_DAYS or more days left"
  exit 0
fi

if [ "$MODE" = push ]; then
  STEP=push
  git rev-parse -q --verify "refs/tags/$TAG" >/dev/null || die "tag $TAG does not exist locally (see runbook: confirm the build in App Store Connect, recreate the tag at HEAD, then --push-only)"
  [ "$(git rev-parse "$TAG^{commit}")" = "$(git rev-parse HEAD)" ] || die "tag $TAG does not point at HEAD"
  push_and_summary
  STATUS_OK="FREYA RELEASE $B OK: branch and tag pushed"
  exit 0
fi

# Awake for the whole run: in the background, it ends when this script does (-w). -s holds only on AC power.
if command -v caffeinate >/dev/null; then caffeinate -i -s -w $$ >/dev/null 2>&1 & fi

# --- 1. Preconditions -------------------------------------------------------------------------------------------------
# Capture first: `cmd | grep -q` under pipefail fails when grep exits early (SIGPIPE to cmd).
fv=$("$FLUTTER" --version 2>/dev/null || true)
[[ "$fv" == *'Flutter 3.47.9'* ]] || die "$FLUTTER is not Flutter 3.47.9"
[ -z "$(git status --porcelain -- tool lib/lamaral test/lamaral)" ] || die "commit our code first (tool/, lib/lamaral, test/lamaral are dirty)"
# Untracked files are never shipped silently: anything not gitignored must be committed or removed first.
untracked=$(git status --porcelain --untracked-files=all | grep '^??' | cut -c4- || true)
[ -z "$untracked" ] || die "untracked files (commit, delete or gitignore them):
$untracked"
git fetch -q --tags origin || die "git fetch --tags origin failed"
! git rev-parse -q --verify "refs/tags/$TAG" >/dev/null || die "tag $TAG already exists"
highest=$(git tag -l 'lamaral-20*' | sed 's/^lamaral-//' | grep -E '^[0-9]{10}$' | sort -n | tail -1 || true)
[ -z "$highest" ] || [ "$B" -gt "$highest" ] || die "build $B is not greater than the highest tag (lamaral-$highest)"
git fetch -q origin lamaral || die "git fetch origin lamaral failed"
if ! git merge-base --is-ancestor origin/lamaral HEAD; then
  if git merge-base --is-ancestor HEAD origin/lamaral; then
    die "HEAD is behind origin/lamaral by $(git rev-list --count HEAD..origin/lamaral) commit(s): update first (git merge --ff-only origin/lamaral)"
  fi
  die "HEAD and origin/lamaral have diverged (each has commits the other lacks): origin/lamaral must be an ancestor of HEAD"
fi
START_HEAD=$(git rev-parse HEAD)          # the commit that is tested, built and tagged: checked again before the tag
if [ "$UNATTENDED" = 0 ] && [ "$MODE" = release ]; then
  # Review gate by hand (header): the same record as unattended, before anything is built. By-hand dry runs skip it.
  STEP=review
  review_check "$START_HEAD" || review_refused "$START_HEAD"
fi
if [ "$UNATTENDED" = 1 ]; then
  STEP=unattended-checks
  # Only reviewed code: exactly origin/lamaral, so the push afterwards carries the tag and nothing else.
  [ "$(git rev-parse HEAD)" = "$(git rev-parse origin/lamaral)" ] \
    || die "unattended releases build origin/lamaral exactly; HEAD is $(git rev-parse --short HEAD), origin/lamaral is $(git rev-parse --short origin/lamaral)"
  signing_unattended_ok || die "unattended releases sign from the local folder only (release.conf)"
  # Review gate (header), before the Mac checks and long before the build: exactly this commit, reviewed by others.
  STEP=review
  if ! review_check "$START_HEAD"; then
    [ "$MODE" = dry ] || review_refused "$START_HEAD"
    review_refusal_note "$START_HEAD" "this dry run goes on"
  fi
  STEP=unattended-checks
  pm=$(pmset -g batt 2>/dev/null || true)
  python3 tool/lamaral/unattended.py power <<<"$pm" || die "not on AC power (above)"
  lid=$(ioreg -r -k AppleClamshellState -d 1 2>/dev/null || true)
  python3 tool/lamaral/unattended.py lid <<<"$lid" || die "lid closed (above)"
  xcodebuild -checkFirstLaunchStatus >/dev/null 2>&1 \
    || die "Xcode needs its first launch after an update: Mateus runs 'xcodebuild -runFirstLaunch' (admin password)"
  # The tag push at the end must work with nobody there: a credential prompt or a Touch ID (e.g. git signing in through
  # 1Password) would stop it after the upload. Prove it now, with no prompt allowed and a 2-minute limit.
  GIT_TERMINAL_PROMPT=0 perl -e 'alarm shift; exec @ARGV or exit 127' 120 \
    git push --dry-run origin "HEAD:refs/tags/$TAG" >/dev/null 2>&1 \
    || die "git push --dry-run to origin failed or waited for someone: the tag push after the upload would too (credentials, Touch ID, network)"
fi
STEP=preconditions
python3 tool/lamaral/release_guard.py no-asc-key tool/lamaral/*.sh tool/lamaral/signing.py tool/lamaral/asc_status.py tool/lamaral/unattended.py tool/lamaral/watch/*.sh \
  tool/lamaral/watch/*.plist || die "literal App Store Connect key material in the release tooling (W-F10)"
# ITMS-90626 (build 2026122801 was refused after upload): App Intent texts must not name Apple's brands. Our sources
# first, before anything is built; the compiled metadata again after the archive (step 4).
python3 tool/lamaral/release_guard.py intent-text $(git ls-files 'tool/lamaral/*.swift' 'tool/lamaral/*.xcstrings') \
  || die "an App Intent text names an Apple brand (ITMS-90626); reword it (e.g. 'relógio', not 'Apple Watch')"
python3 tool/lamaral/release_guard.py no-signing-files || die "a signing secret is tracked by git (remove it, then rotate it)"
# The push publishes every commit since origin/lamaral to the public fork, not just HEAD's tree.
python3 tool/lamaral/release_guard.py no-signing-history origin/lamaral..HEAD \
  || die "a signing secret was committed since origin/lamaral (rewrite that history and rotate the secret)"
[ "$SIGNING" = account ] || signing_preflight
echo "signing: $SIGNING"
if [ "$SIGNING" = key ]; then
  # Certificate and profiles checked before the tests, not after them: an expired or wrong item stops the run now.
  STEP=signing-precheck
  ( trap signing_cleanup EXIT; signing_setup ) || die "the signing material is not usable (above); nothing was built"
  STEP=preconditions
fi
xv=$(xcodebuild -version 2>/dev/null || true)
[[ "$xv" == 'Xcode 27.2'* ]] || echo "WARNING: Xcode is not 27.2 (${xv%%$'\n'*})"

# watch on → off (plan v5 §9.6, §14): the last watch-on build must have shipped `Desligar relógio` and the watch must
# show 0 pending, or unsynced sets stay stranded on the watch.
prev_tag=${highest:+lamaral-$highest}
if [ -n "$prev_tag" ] && git show "$prev_tag:tool/lamaral/features.conf" 2>/dev/null | grep -qx 'watch=on' \
   && ! grep -qx 'watch=on' tool/lamaral/features.conf; then
  [ "$UNATTENDED" = 0 ] || die "watch goes on → off versus $prev_tag: that needs Mateus at the Mac (plan §14), not an unattended run"
  echo "WARNING: watch goes on → off versus $prev_tag. Tap 'Desligar relógio' in the installed build first; the watch"
  echo "         must show 0 pending (plan §14). Type 'off' to continue:"
  read -r answer || die "watch on → off needs confirmation (no tty)"
  [ "$answer" = off ] || die "watch on → off not confirmed"
fi

# --- 2. Apply + tests (includes the leak guard on HEAD), then the strict guard ---------------------------------------
STEP=tests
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
# Drift guard (B2): hash every manifest file now; the tree that is built must be exactly the tree that was tested.
python3 tool/lamaral/manifest.py arb-check || die "ARB edits missing after tests"
HASHES="build/lamaral/release-$B-manifest.sha256"
python3 tool/lamaral/manifest.py hash > "$HASHES"
cmp -s "$HASHES" build/lamaral/manifest.sha256 || die "manifest changed between apply and the end of the tests"
drift_check() { python3 tool/lamaral/manifest.py check "$HASHES" || die "patched tree drifted $1 (see list above)"; }

# --- 3. Build ---------------------------------------------------------------------------------------------------------
# account: `flutter build ipa` archives and exports with automatic signing (Xcode account). key: flutter only writes
# the Xcode config; xcodebuild archives with manual signing (temp keychain identity + App Store profiles, no
# -allowProvisioningUpdates), and the IPA comes from the offline export in step 4b. Kept bash 3.2 compatible (while-read loops).
# Signing needs the unlocked screen for Xcode's sign-in (account) and for 1Password's Touch ID (key from the item):
# stop now rather than after the archive. Key mode from the local folder needs nobody at the Mac.
STEP=signing
if ! signing_needs_screen "$SIGNING"; then
  echo "signing: local folder; screen at signing: $(python3 tool/lamaral/release_guard.py screen-state)"
else
  python3 tool/lamaral/release_guard.py screen-lock || die "screen locked before signing (above); nothing was built"
fi
PHONE_SIGN_ARGS=()
WATCH_SIGN_ARGS=(-allowProvisioningUpdates)
if [ "$SIGNING" = key ]; then
  signing_setup                                    # cleaned up by on_exit, whatever happens next
  while IFS= read -r l; do PHONE_SIGN_ARGS+=("$l"); done < <(signing_archive_args phone)
  WATCH_SIGN_ARGS=()
  while IFS= read -r l; do WATCH_SIGN_ARGS+=("$l"); done < <(signing_archive_args watch)
fi
drift_check "before flutter build ipa"
STEP=build
rm -rf build/ios/ipa build/ios/archive     # R1: nothing from an earlier build can pass as this one's
BUILD_START=$(date +%s)
BUILD_LOG="build/lamaral/build-$B.log"
if [ "$SIGNING" = account ]; then
  "$FLUTTER" build ipa --release --build-number="$B" 2>&1 | tee "$BUILD_LOG"
else
  "$FLUTTER" build ios --config-only --release --build-number="$B" 2>&1 | tee "$BUILD_LOG"
  xcodebuild archive -workspace ios/Runner.xcworkspace -scheme Runner -configuration Release \
    -destination 'generic/platform=iOS' -archivePath build/ios/archive/Runner.xcarchive "${PHONE_SIGN_ARGS[@]}" \
    2>&1 | tee -a "$BUILD_LOG" | grep -E 'ARCHIVE (SUCCEEDED|FAILED)|error:' || true
  grep -q '\*\* ARCHIVE SUCCEEDED \*\*' "$BUILD_LOG" || die "phone archive failed (log: $BUILD_LOG)"
fi
drift_check "during flutter build ipa"

# Signed entitlements, exact (security review W-F6; not the profile: Apple's profile lists background-delivery for
# every HealthKit App ID). Keys other than the signing identity ones must be exactly the expected set.
watch_entitlements() { # <watch.app> <widgets.appex>
  python3 - "$1" "$2" <<'PY'
import plistlib, subprocess, sys
SIGNING = {"application-identifier", "com.apple.developer.team-identifier", "get-task-allow",
           "beta-reports-active", "com.apple.developer.healthkit.access"}
want = {
    sys.argv[1]: {"com.apple.developer.healthkit": True,
                  "com.apple.security.application-groups": ["group.org.lamaral.wger.watch"]},
    sys.argv[2]: {"com.apple.security.application-groups": ["group.org.lamaral.wger.watch"]},
}
ok = True
for path, expected in want.items():
    raw = subprocess.run(["codesign", "-d", "--entitlements", ":-", path], capture_output=True).stdout
    ent = plistlib.loads(raw) if raw else {}
    got = {k: v for k, v in ent.items() if k not in SIGNING}
    if got != expected:
        print(f"{path}: {got} != {expected}"); ok = False
    if ent.get("com.apple.developer.healthkit.access") not in (None, []):
        print(f"{path}: healthkit.access extras {ent['com.apple.developer.healthkit.access']}"); ok = False
sys.exit(0 if ok else 1)
PY
}

# --- 4. Archive checks ------------------------------------------------------------------------------------------------
STEP=archive-checks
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
if [ "$SIGNING" = account ]; then
  lock_hint=''
  python3 tool/lamaral/release_guard.py screen-lock >/dev/null 2>&1 \
    || lock_hint=" The screen is locked now: that hides Xcode's sign-in, so unlock it, stay at the Mac, and run again."
  python3 tool/lamaral/release_guard.py ipa-fresh "$BUILD_LOG" build/ios/ipa/wger.ipa "$BUILD_START" \
    || die "no fresh IPA from this build (log: $BUILD_LOG). Signing errors (No Accounts / iOS Distribution): Xcode → Settings → Accounts, or FREYA_SIGNING=key.$lock_hint"
else
  [ "$(stat -f %m "$APP/Info.plist")" -ge "$BUILD_START" ] || die "archive is older than this build"
fi

# Watch app (plan v5 §6, S1 path (a)): archive the xcodegen project with the phone's versions and inject it into
# Runner.app/Watch/ before the export re-signs everything. watch=off → nothing injected, and the archive must not
# contain a watch app.
if grep -qx 'watch=on' tool/lamaral/features.conf; then
  WATCH_ARCHIVE=build/lamaral/FreyaWatch-$B.xcarchive
  rm -rf "$WATCH_ARCHIVE"
  SHORT=$("$PB" -c 'Print :CFBundleShortVersionString' "$APP/Info.plist")
  xcodebuild archive -project tool/lamaral/watch/FreyaWatch.xcodeproj -scheme FreyaWatch \
    -destination 'generic/platform=watchOS' -archivePath "$WATCH_ARCHIVE" "${WATCH_SIGN_ARGS[@]}" \
    MARKETING_VERSION="$SHORT" CURRENT_PROJECT_VERSION="$B" 2>&1 | tee "build/lamaral/watch-build-$B.log" \
    | grep -E 'ARCHIVE (SUCCEEDED|FAILED)|error:' || true
  grep -q '\*\* ARCHIVE SUCCEEDED \*\*' "build/lamaral/watch-build-$B.log" || die "watch archive failed (build/lamaral/watch-build-$B.log)"
  drift_check "during the watch archive"
  tool/lamaral/watch/inject-a.sh build/ios/archive/Runner.xcarchive "$WATCH_ARCHIVE" || die "watch inject"
  WAPP="$APP/Watch/FreyaWatch.app"
  check "$WAPP" CFBundleIdentifier org.lamaral.wger.watchkitapp
  check "$WAPP" WKCompanionAppBundleIdentifier org.lamaral.wger
  check "$WAPP" CFBundleVersion "$B"
  check "$WAPP" CFBundleShortVersionString "$SHORT"
  check "$WAPP" ITSAppUsesNonExemptEncryption false   # a Developer key cannot answer "Missing Compliance"
  WEXT="$WAPP/PlugIns/FreyaWatchWidgets.appex"
  [ -d "$WEXT" ] || die "complications extension not embedded at $WEXT"
  check "$WEXT" CFBundleIdentifier org.lamaral.wger.watchkitapp.widgets
  check "$WEXT" CFBundleVersion "$B"
  watch_entitlements "$WAPP" "$WEXT" || die "watch entitlements differ from the allow-list (above)"
  # Required-reason API declarations (ITMS-91053): the watch app reads UserDefaults (CA92.1).
  [ -f "$WAPP/PrivacyInfo.xcprivacy" ] || die "watch app has no PrivacyInfo.xcprivacy"
  echo "watch app injected: $SHORT ($B)"
else
  [ ! -e "$APP/Watch" ] || die "watch=off but the archive contains Runner.app/Watch"
fi
python3 tool/lamaral/release_guard.py intent-metadata build/ios/archive/Runner.xcarchive \
  || die "the archive's App Intent metadata names an Apple brand (ITMS-90626, above)"
echo "archive checks OK"

# --- 4b. Key mode: offline export, then check what will be uploaded ---------------------------------------------------
if [ "$SIGNING" = key ]; then
  STEP='export'
  EXPORT_LOG="build/lamaral/export-$B.log"
  xcodebuild -exportArchive -archivePath build/ios/archive/Runner.xcarchive \
    -exportOptionsPlist "$SIGN_WORK/ExportOptions.plist" -exportPath "$SIGN_WORK/export" 2>&1 | tee "$EXPORT_LOG" \
    | grep -E 'EXPORT (SUCCEEDED|FAILED)|error:' || true
  grep -q '\*\* EXPORT SUCCEEDED \*\*' "$EXPORT_LOG" || die "offline export failed (log: $EXPORT_LOG); nothing was uploaded"
  shopt -s nullglob; ipas=("$SIGN_WORK"/export/*.ipa); shopt -u nullglob
  [ ${#ipas[@]} = 1 ] || die "offline export: expected one .ipa, found ${#ipas[@]}"
  UPLOAD_IPA=${ipas[0]}
  rm -rf "$SIGN_WORK/ipa"; mkdir "$SIGN_WORK/ipa"
  ditto -x -k "$UPLOAD_IPA" "$SIGN_WORK/ipa"
  XAPP="$SIGN_WORK/ipa/Payload/Runner.app"
  codesign --verify --deep --strict "$XAPP" || die "exported app fails codesign --verify"
  signed=("$XAPP" "$XAPP/PlugIns/WgerRestWidget.appex")
  grep -qx 'watch=on' tool/lamaral/features.conf \
    && signed+=("$XAPP/Watch/FreyaWatch.app" "$XAPP/Watch/FreyaWatch.app/PlugIns/FreyaWatchWidgets.appex")
  for x in "${signed[@]}"; do
    [ -d "$x" ] || die "exported IPA lacks $x"
    sig=$(codesign -dvv "$x" 2>&1) || die "codesign -dvv $x failed"     # captured: grep -q in a pipe → SIGPIPE
    grep -q "^Authority=Apple Distribution: .*($SIGN_TEAM)\$" <<<"$sig" \
      || die "$x is not signed with the team's Apple Distribution certificate"
  done
  python3 - "$XAPP" "$XAPP/PlugIns/WgerRestWidget.appex" <<'PY' || die "exported phone entitlements wrong (above)"
import plistlib, subprocess, sys
ok = True
for path in sys.argv[1:]:
    raw = subprocess.run(["codesign", "-d", "--entitlements", ":-", path], capture_output=True).stdout
    ent = plistlib.loads(raw) if raw else {}
    if ent.get("com.apple.security.application-groups") != ["group.org.lamaral.wger"]:
        print(f"{path}: App Groups {ent.get('com.apple.security.application-groups')!r}"); ok = False
    if ent.get("get-task-allow") is True:
        print(f"{path}: get-task-allow is true (debuggable)"); ok = False
sys.exit(0 if ok else 1)
PY
  if grep -qx 'watch=on' tool/lamaral/features.conf; then
    watch_entitlements "$XAPP/Watch/FreyaWatch.app" "$XAPP/Watch/FreyaWatch.app/PlugIns/FreyaWatchWidgets.appex" \
      || die "exported watch entitlements differ from the allow-list (above)"
  fi
  echo "offline export OK: $(du -h "$UPLOAD_IPA" | cut -f1 | tr -d ' '), Apple Distribution, entitlements checked"
fi

# --- 5. Tag locally (before upload) -----------------------------------------------------------------------------------
STEP=tag
[ "$(git rev-parse HEAD)" = "$START_HEAD" ] \
  || die "HEAD moved during the run ($START_HEAD → $(git rev-parse HEAD)): the tested build is not HEAD any more"
UPSTREAM_REF=${FREYA_UPSTREAM_REF:-upstream/master}
base=$(git merge-base HEAD "$UPSTREAM_REF") || die "no merge-base with $UPSTREAM_REF"
git tag -a "$TAG" -m "Freya build $B · features: $(features_line) · base ${base:0:8} ($UPSTREAM_REF) · HEAD $(git rev-parse --short "$START_HEAD")" "$START_HEAD"
TAG_SET=1
echo "tagged $TAG (local)"

if [ "$MODE" = dry ]; then
  STEP=validate
  if [ "$SIGNING" = key ]; then
    echo "screen at validation: $(python3 tool/lamaral/release_guard.py screen-state)"
    # Proves the key and the signed IPA without creating a build: altool validation, no upload.
    signing_altool --validate-app "$UPLOAD_IPA" "build/lamaral/validate-$B.log" \
      || die "validation failed: $(signing_refusal_hint "build/lamaral/validate-$B.log") (log: build/lamaral/validate-$B.log)"
    echo "dry run: key accepted, IPA validated; would upload with altool --upload-package"
  else
    echo "dry run: would upload build/ios/archive/Runner.xcarchive (xcodebuild -exportArchive, destination upload, team HG522KG7YY)"
  fi
  push_and_summary
  git tag -d "$TAG" >/dev/null
  TAG_SET=0
  echo "dry run OK: local tag $TAG removed, nothing uploaded or pushed"
  validated=''                 # not $([ … ] && echo …): that returns 1 in account mode, and set -e stops the run
  [ "$SIGNING" != key ] || validated=' and validated'
  STATUS_OK="FREYA RELEASE $B DRY RUN OK: built, signed$validated, nothing uploaded"
  exit 0
fi

# --- 6. Upload --------------------------------------------------------------------------------------------------------
STEP=upload
[ "${FREYA_RELEASE_FAIL_AT:-}" != upload ] || false   # test hook (trap check)
if [ "$SIGNING" = key ]; then
  echo "screen at upload: $(python3 tool/lamaral/release_guard.py screen-state)"
  UPLOAD_LOG="build/lamaral/upload-$B.log"
  TAG_KEEP=1                   # upload starts now: a failure from here on may still have delivered the build
  if ! signing_altool --upload-package "$UPLOAD_IPA" "$UPLOAD_LOG"; then
    if ! python3 tool/lamaral/release_guard.py upload-started "$UPLOAD_LOG"; then
      TAG_KEEP=0               # refused before any transfer (auth, role, arguments, file): nothing delivered
      die "upload did not start: $(signing_refusal_hint "$UPLOAD_LOG") (log: $UPLOAD_LOG)"
    fi
    die "altool upload failed (log: $UPLOAD_LOG)"
  fi
  echo "uploaded build $B (key)"
  STEP=push
  push_and_summary
  TAG_SET=0                    # the tag is pushed: nothing to undo from here on
  # Uploaded is not delivered: Apple can still refuse the build (2026122801). Follow it to processed, the internal
  # group and IN_BETA_TESTING. The keychain goes first, so other builds on this Mac never see it during the wait.
  signing_drop_keychain
  STEP=processing
  signing_asc_wait "$B" || die "build $B is uploaded and its tag pushed, but App Store Connect did not finish it (above)"
  STATUS_OK="FREYA RELEASE $B OK: uploaded, processed by Apple, in beta testing for the internal TestFlight group"
  exit 0
fi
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
TAG_KEEP=1                     # export/upload starts now: a failure from here on may still have delivered the build
UPLOAD_LOG="build/lamaral/upload-$B.log"
set +e
xcodebuild -exportArchive -archivePath build/ios/archive/Runner.xcarchive \
  -exportOptionsPlist "$WORK/ExportOptions.plist" -exportPath "$WORK/export" -allowProvisioningUpdates \
  2>&1 | tee "$UPLOAD_LOG"
set -e
if ! grep -q '\*\* EXPORT SUCCEEDED \*\*' "$UPLOAD_LOG"; then
  if ! python3 tool/lamaral/release_guard.py export-started "$UPLOAD_LOG"; then
    TAG_KEEP=0                 # R1: signing/account failure before any upload — nothing can have been delivered
    die "export failed on signing/account before the upload started (log: $UPLOAD_LOG): Xcode → Settings → Accounts"
  fi
  die "export/upload did not report EXPORT SUCCEEDED (log: $UPLOAD_LOG)"
fi
echo "uploaded build $B"

# --- 7 + 8. Push, summary ---------------------------------------------------------------------------------------------
STEP=push
push_and_summary
STATUS_OK="FREYA RELEASE $B OK: uploaded (account mode: App Store Connect processing not followed)"
