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
SW=tool/lamaral/swift/passkeys
DART=lib/lamaral/passkeys
# Convention 6: snippets carry no marker; Dart never mentions one
! grep -rnE 'lamaral(-end)?:' "$SW" || fail "a passkeys snippet contains a marker"
! grep -rn 'lamaral:passkeys:' lib/lamaral || fail "lib/lamaral mentions a passkeys marker"
# Convention 5: strings are top-level functions
! grep -nw 'class' "$DART/strings.dart" || fail "passkeys strings.dart declares a class"
# lib/lamaral compiles on the off tree: it never names the feature-private AuthNotifier.completeExternalLogin
! grep -rn 'completeExternalLogin(' lib/lamaral || fail "lib/lamaral calls the patched completeExternalLogin"
# Swift and Dart agree on the wire constants and the C5 pin
grep -q "freyaPasskeyChannelName = 'org.lamaral.freya/passkey'" "$DART/passkey_channel.dart" \
  && grep -q 'static let channelName = "org.lamaral.freya/passkey"' "$SW/freya_passkey_plugin.swift" || fail "channel names differ"
grep -q "freyaPasskeyServer = 'https://health.lamaral.org'" "$DART/webauthn_json.dart" \
  && grep -q 'static let rpId = "health.lamaral.org"' "$SW/freya_passkey_logic.swift" || fail "RP id / server differ"
# The provider is only ever built with the pinned constant (C5)
n=$(grep -c 'relyingPartyIdentifier: FreyaPasskeyLogic.rpId' "$SW/freya_passkey_plugin.swift" || true)
m=$(grep -c 'relyingPartyIdentifier:' "$SW/freya_passkey_plugin.swift" || true)
[ "$n" = "$m" ] && [ "$n" -ge 3 ] || fail "a provider is built without FreyaPasskeyLogic.rpId ($n of $m)"
# UV required on every ceremony (C1 is enforced server-side; the app asks for it anyway)
n=$(grep -c 'userVerificationPreference = .required' "$SW/freya_passkey_plugin.swift" || true)
[ "$n" -ge 3 ] || fail "userVerificationPreference = .required on $n requests (expected >= 3)"
! grep -n 'userVerificationPreference = .preferred\|userVerificationPreference = .discouraged' "$SW"/*.swift || fail "UV not required"
# C11 logging (plan §7 F9): Swift logs only inside #if DEBUG … #endif; the logic file never logs
awk 'FNR==1{d=0} /#if DEBUG/{d=1} /#endif/{d=0} /NSLog|print\(|os_log|Logger\(/{ if (!d) { print FILENAME ":" FNR ": " $0; bad=1 } } END{exit bad}' "$SW"/*.swift \
  || fail "Swift logging outside #if DEBUG (above)"
! grep -nE 'NSLog|print\(|os_log' "$SW/freya_passkey_logic.swift" || fail "freya_passkey_logic.swift logs"
# Dart: no print; the only logger call is the kDebugMode-guarded clientData type/origin line
! grep -rnE '\b(print|debugPrint)\(' "$DART" || fail "print in $DART"
n=$(grep -rnE '_logger\.' "$DART" | wc -l | tr -d ' ')
[ "$n" = 1 ] || fail "$DART has $n logger calls (expected exactly the debug clientData one)"
grep -A2 '^void debugLogClientData' "$DART/passkey_api.dart" | grep -q 'if (!kDebugMode)' || fail "debugLogClientData is not kDebugMode-guarded"
! grep -rnE '_logger\..*(token|challenge|credential\b|signature|password|code)' "$DART" || fail "a logger call names a secret"
echo "passkeys checks OK ($state)"
