import Foundation

/// Freya app lock: the Foundation-only cover state machine of `org.lamaral.freya/app_lock` (health
/// runbooks/freya-login-passkey-PLAN.md §8.2, security review C10a/C10d). Runner only (appended to
/// RestActivityPlugin.swift); host-tested by test/lamaral/app_lock/swift/logic_test.swift.
///
/// - C10a fail closed: with the lock on (Swift's persisted copy of the setting) the cover is UP from the first
///   instant (`init`), before Dart has read the setting. With the lock off nothing covers at launch, so a Dart
///   failure can never trap the user behind a cover they did not ask for.
/// - C10d: `deactivate` (UIScene.willDeactivate, before the app-switcher snapshot) raises it again when the lock is
///   enabled; nothing native ever lowers it on activation. Only Dart's `uncover` does.
/// - An uncover must name the current cover `seq` (a stale answer for an older cover is refused), and an
///   "unlocked" uncover also needs an authentication that finished AFTER this cover went up (timestamp check).
/// Times are seconds of a monotonic clock that keeps counting while the phone sleeps (CLOCK_MONOTONIC).
struct FreyaLockCover: Equatable {
  enum UncoverMode: String {
    /// Dart decided no unlock is due (lock off, logged out, short absence, gym pause).
    case notRequired
    /// Dart reports a successful device-owner authentication.
    case unlocked
  }

  private(set) var covered: Bool
  private(set) var seq = 1
  private(set) var coveredAt: Double
  private(set) var lastAuthAt: Double?
  private(set) var backgroundedAt: Double?

  init(now: Double, covered: Bool) {
    self.covered = covered
    coveredAt = now
  }

  /// willDeactivate. Raises the cover when the lock is on; an already raised cover keeps its seq and time.
  @discardableResult
  mutating func deactivate(now: Double, enabled: Bool) -> Bool {
    guard enabled, !covered else {
      return false
    }
    covered = true
    seq += 1
    coveredAt = now
    return true
  }

  /// Dart asks for the cover (e.g. it decided a lock is due while the cover was down).
  mutating func raise(now: Double) {
    if !covered {
      covered = true
      seq += 1
      coveredAt = now
    }
  }

  /// Recorded only while the lock is on: a background from before the lock was enabled must never count later
  /// (review fix 2: a stale start would lock on the next Control Center pull or passkey sheet).
  mutating func enterBackground(now: Double, enabled: Bool) {
    if enabled && backgroundedAt == nil {
      backgroundedAt = now
    }
  }

  mutating func authenticated(now: Double) {
    lastAuthAt = now
  }

  /// Seconds since the app went to the background (nil: it has not, since the last uncover).
  func backgroundFor(now: Double) -> Double? {
    backgroundedAt.map { max(0, now - $0) }
  }

  /// True = the cover is (now) down.
  mutating func uncover(seq requested: Int, mode: UncoverMode) -> Bool {
    guard covered else {
      backgroundedAt = nil  // nothing to lower, but the absence is over
      return true
    }
    guard requested == seq else {
      return false
    }
    if mode == .unlocked {
      guard let at = lastAuthAt, at >= coveredAt else {
        return false
      }
    }
    covered = false
    backgroundedAt = nil
    return true
  }

  /// Monotonic seconds, counting while the device sleeps (unlike ProcessInfo.systemUptime).
  static func now() -> Double {
    Double(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1_000_000_000
  }

  /// LAError codes (LocalAuthentication), as plain numbers so this file stays Foundation-only.
  static func errorCode(laCode: Int) -> String {
    switch laCode {
    case -2, -4, -9:  // userCancel, systemCancel, appCancel
      return "CANCELED"
    case -5:  // passcodeNotSet
      return "PASSCODE_NOT_SET"
    case -1:  // authenticationFailed
      return "FAILED"
    case -8:  // biometryLockout (deviceOwnerAuthentication falls back to the passcode; reported anyway)
      return "LOCKOUT"
    case -1004:  // notInteractive (the app was not active): try again, never "unavailable"
      return "CANCELED"
    case -6, -7:  // biometryNotAvailable, biometryNotEnrolled (the passcode still works)
      return "NOT_AVAILABLE"
    default:
      return "FAILED"
    }
  }
}
