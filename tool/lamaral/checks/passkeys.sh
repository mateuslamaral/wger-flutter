#!/usr/bin/env bash
# Extra checks for passkeys / login AutoFill (health runbooks/freya-login-passkey-PLAN.md §4, §10), run by
# `tool/lamaral/test.sh passkeys` and `all`. Works on the patched (on) and the restored (off) tree.
set -euo pipefail
cd "$(dirname "$0")/../../.."

fail() { echo "passkeys check FAILED: $*" >&2; exit 1; }
RUNNER_ENT=ios/Runner/Runner.entitlements
PB=/usr/libexec/PlistBuddy
DOMAIN='webcredentials:health.lamaral.org'

state=$(grep -E '^passkeys=' tool/lamaral/features.conf | cut -d= -f2 || true)
case "$state" in
  on)
    n=$(grep -c 'lamaral:passkeys:associated-domains' "$RUNNER_ENT" || true)
    [ "$n" = 1 ] || fail "associated-domains marker found $n times in $RUNNER_ENT"
    plutil -lint "$RUNNER_ENT" >/dev/null || fail "$RUNNER_ENT is not a valid plist after P1"
    doms=$("$PB" -c 'Print :com.apple.developer.associated-domains' "$RUNNER_ENT" 2>/dev/null | sed -n 's/^[[:space:]]*\([a-z].*\)$/\1/p')
    [ "$doms" = "$DOMAIN" ] || fail "associated domains must be exactly $DOMAIN, got: $doms"
    ;;
  off)
    ! grep -q 'associated-domains' "$RUNNER_ENT" || fail "passkeys=off but Runner has associated domains"
    ! grep -rq 'lamaral:passkeys' ios lib --include=*.swift --include=*.dart --include=*.entitlements --include=*.plist \
      || fail "passkeys=off but a passkeys marker is present"
    ;;
  *) fail "passkeys= missing or not on/off in features.conf" ;;
esac
# Plan §4: never applinks, never developer mode
! grep -n 'applinks:\|mode=developer' "$RUNNER_ENT" || fail "applinks / developer mode in $RUNNER_ENT"
# Contract: no feature self-guard in the patch file
! grep -nE 'features\.conf|FEATURES|enabled\(' tool/lamaral/patches/60_passkeys.py || fail "60_passkeys.py self-guards"
echo "passkeys checks OK ($state)"
