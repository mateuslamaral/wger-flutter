#!/usr/bin/env bash
# Extra checks for the app lock "Bloquear com Face ID" (health runbooks/freya-login-passkey-PLAN.md §8, §10), run by
# `tool/lamaral/test.sh app_lock` and `all`. Works on the patched (on) and the restored (off) tree.
set -euo pipefail
cd "$(dirname "$0")/../../.."

fail() { echo "app_lock check FAILED: $*" >&2; exit 1; }
PLIST=ios/Runner/Info.plist
PB=/usr/libexec/PlistBuddy
USAGE='O Freya usa o Face ID para desbloquear o app e proteger seus dados de saúde.'
SW=tool/lamaral/swift/app_lock
DART=lib/lamaral/app_lock

state=$(grep -E '^app_lock=' tool/lamaral/features.conf | cut -d= -f2 || true)
case "$state" in
  on)
    plutil -lint "$PLIST" >/dev/null || fail "$PLIST is not a valid plist after A1"
    [ "$("$PB" -c 'Print :NSFaceIDUsageDescription' "$PLIST")" = "$USAGE" ] || fail "NSFaceIDUsageDescription differs"
    grep -q 'final class FreyaAppLockPlugin' ios/RestActivity/RestActivityPlugin.swift || fail "plugin not appended"
    grep -q 'FreyaAppLockPlugin.register' ios/Runner/AppDelegate.swift ios/RestActivity/RestActivityPlugin.swift \
      || fail "plugin never registered"
    ;;
  off)
    ! grep -q 'NSFaceIDUsageDescription' "$PLIST" || fail "app_lock=off but Info.plist has the Face ID string"
    ! grep -rq 'lamaral:app_lock\|FreyaAppLockPlugin' ios --include=*.swift --include=*.plist \
      || fail "app_lock=off but app-lock native code is present"
    ;;
  *) fail "features.conf has no app_lock=on|off" ;;
esac

# Convention 6: snippets carry no marker; Dart never mentions one; no self-guard in the patch
! grep -rnE 'lamaral(-end)?:' "$SW" || fail "an app_lock snippet contains a marker"
! grep -rn 'lamaral:app_lock:' lib/lamaral || fail "lib/lamaral mentions an app_lock marker"
! grep -n 'features.conf\|read_features\|FreyaFeatures' tool/lamaral/patches/70_app_lock.py || fail "70_app_lock.py self-guards"
# Wire constants agree
grep -q "freyaAppLockChannelName = 'org.lamaral.freya/app_lock'" "$DART/channel.dart" \
  && grep -q 'static let channelName = "org.lamaral.freya/app_lock"' "$SW/freya_app_lock_plugin.swift" || fail "channel names differ"
# Policy: device-owner authentication (passcode fallback) everywhere, never biometrics-only
n=$(grep -c 'evaluatePolicy(.deviceOwnerAuthentication' "$SW/freya_app_lock_plugin.swift" || true)
[ "$n" -ge 2 ] || fail "evaluatePolicy(.deviceOwnerAuthentication …) on $n paths (expected >= 2)"
! grep -n 'deviceOwnerAuthenticationWithBiometrics' "$SW"/*.swift || fail "biometrics-only policy"
# C10d: nothing native lowers the cover on activation; only `uncover` (Dart's setCovered or the native button) does
! grep -nE 'didActivateNotification|didBecomeActiveNotification' "$SW/freya_app_lock_plugin.swift" \
  || fail "the cover must not react to activation"
# C10a: the cover at launch follows Swift's persisted copy of the setting
grep -q 'covered: UserDefaults.standard.bool(forKey: enabledDefaultsKey)' "$SW/freya_app_lock_plugin.swift" \
  || fail "launch cover is not tied to the persisted setting"
# Nothing logs in Swift; Dart logs only failures, never a decision input
! grep -nE 'NSLog|print\(|os_log' "$SW"/*.swift || fail "app_lock Swift logs"
! grep -rnE '\b(print|debugPrint)\(' "$DART" || fail "print in $DART"
# D-L6 (plan §8.3): notification actions (log set / +30 s) never consult the lock or the auth gate
! grep -n 'freyaAuthGate\|freyaUiLocked\|AppLock' lib/features/routines/notifications/*.dart \
  || fail "notification actions must not depend on the lock"
echo "app_lock checks OK ($state)"
