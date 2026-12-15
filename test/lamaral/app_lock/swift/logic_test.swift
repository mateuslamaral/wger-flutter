// sources: tool/lamaral/swift/app_lock/freya_app_lock_logic.swift
// Freya app lock: host tests for FreyaLockCover (health runbooks/freya-login-passkey-PLAN.md §8.2 C10a/C10d,
// §10.2), compiled by `tool/lamaral/test.sh swift` (first line).
import Foundation

var failures = 0
var passed = 0

func check(_ ok: Bool, _ name: String, _ detail: @autoclosure () -> String = "", line: Int = #line) {
  if !ok {
    failures += 1
    print("FAIL \(name) (line \(line)) \(detail())")
  }
}

func run(_ name: String, _ body: () throws -> Void) {
  let before = failures
  do { try body() } catch { check(false, name, "threw \(error)") }
  if failures == before {
    passed += 1
    print("PASS \(name)")
  }
}

@main
struct AppLockLogicTests {
  static func main() {
    run("SL1 C10a: lock on → covered from launch; lock off → never covered at launch") {
      check(FreyaLockCover(now: 1, covered: true).covered, "on")
      check(!FreyaLockCover(now: 1, covered: false).covered, "off")
    }
    run("SL2 C10a: an 'unlocked' uncover needs an authentication after the cover went up") {
      var c = FreyaLockCover(now: 10, covered: true)
      check(!c.uncover(seq: c.seq, mode: .unlocked), "no auth at all")
      c.authenticated(now: 5)  // older than the cover
      check(!c.uncover(seq: c.seq, mode: .unlocked), "stale auth")
      c.authenticated(now: 11)
      check(c.uncover(seq: c.seq, mode: .unlocked) && !c.covered, "fresh auth")
    }
    run("SL3 a stale seq is refused (an answer for an older cover)") {
      var c = FreyaLockCover(now: 0, covered: false)
      check(c.deactivate(now: 1, enabled: true), "raised")
      let old = c.seq
      check(c.uncover(seq: old, mode: .notRequired), "down")
      c.deactivate(now: 2, enabled: true)
      check(!c.uncover(seq: old, mode: .notRequired) && c.covered, "old seq refused")
      check(c.uncover(seq: c.seq, mode: .notRequired), "current seq")
    }
    run("SL4 C10d: willDeactivate covers only when the lock is on; an up cover keeps its seq and time") {
      var c = FreyaLockCover(now: 0, covered: false)
      check(!c.deactivate(now: 1, enabled: false) && !c.covered, "off: nothing")
      check(c.deactivate(now: 2, enabled: true) && c.covered, "on: covered")
      let (seq, at) = (c.seq, c.coveredAt)
      check(!c.deactivate(now: 3, enabled: true), "already up")
      check(c.seq == seq && c.coveredAt == at, "unchanged")
    }
    run("SL5 background time counts from the first background since the last uncover; uncover resets it") {
      var c = FreyaLockCover(now: 0, covered: false)
      check(c.backgroundFor(now: 5) == nil, "none yet")
      c.deactivate(now: 9, enabled: true)
      c.enterBackground(now: 10, enabled: true)
      c.enterBackground(now: 50, enabled: true)  // a second one does not move the start
      check(c.backgroundFor(now: 310) == 300, "300 s")
      check(c.backgroundFor(now: 5) == 0, "never negative")
      _ = c.uncover(seq: c.seq, mode: .notRequired)
      check(c.backgroundFor(now: 400) == nil, "reset")
    }
    run("SL6 raise (Dart asks) bumps the seq only when the cover was down") {
      var c = FreyaLockCover(now: 0, covered: false)
      c.raise(now: 1)
      let s = c.seq
      c.raise(now: 2)
      check(c.covered && c.seq == s && c.coveredAt == 1, "idempotent")
    }
    run("SL7 uncover of a down cover is a no-op success") {
      var c = FreyaLockCover(now: 0, covered: false)
      check(c.uncover(seq: 999, mode: .unlocked), "already down")
    }
    run("SL8 LAError mapping") {
      check(FreyaLockCover.errorCode(laCode: -2) == "CANCELED", "user cancel")
      check(FreyaLockCover.errorCode(laCode: -4) == "CANCELED", "system cancel")
      check(FreyaLockCover.errorCode(laCode: -5) == "PASSCODE_NOT_SET", "no passcode")
      check(FreyaLockCover.errorCode(laCode: -1) == "FAILED", "failed")
      check(FreyaLockCover.errorCode(laCode: -6) == "NOT_AVAILABLE", "no biometry")
      check(FreyaLockCover.errorCode(laCode: 42) == "FAILED", "unknown")
      check(FreyaLockCover.errorCode(laCode: -1004) == "CANCELED", "notInteractive is a retry, not unavailable")
      check(FreyaLockCover.errorCode(laCode: -7) == "NOT_AVAILABLE", "not enrolled")
    }
    run("SL9 the monotonic clock advances") {
      let a = FreyaLockCover.now()
      let b = FreyaLockCover.now()
      check(a > 0 && b >= a, "\(a) \(b)")
    }
    run("SL10 review fix 2: no stale background from a time the lock was off") {
      var c = FreyaLockCover(now: 0, covered: false)
      c.enterBackground(now: 1, enabled: false)  // lock off: not recorded
      check(c.backgroundFor(now: 1000) == nil, "off → nothing")
      c.enterBackground(now: 2, enabled: true)
      check(!c.covered && c.uncover(seq: c.seq, mode: .notRequired), "no cover to lower")
      check(c.backgroundFor(now: 1000) == nil, "an uncover with no cover still ends the absence")
      // enabled later: a Control Center pull (deactivate, no background) must not inherit an old start
      c.deactivate(now: 2000, enabled: true)
      check(c.backgroundFor(now: 2001) == nil, "no stale backgroundedAt")
    }
    print("app lock logic: \(passed) passed, \(failures) failures")
    if failures > 0 { exit(1) }
  }
}
