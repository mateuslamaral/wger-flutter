// sources: tool/lamaral/swift/live_activity/model.swift
// Freya Live Activity: the pure Swift sync/end rules and the codec (plan §7), run by `tool/lamaral/test.sh swift`.
// The Dart FakeActivityHost (test/lamaral/live_activity/fake_activity_host.dart) mirrors these same rules.
import Foundation

var failures = 0
var checks = 0
func expect(_ ok: Bool, _ what: String, line: Int = #line) {
  checks += 1
  if !ok {
    failures += 1
    print("FAIL (line \(line)): \(what)")
  }
}

typealias R = FreyaLaRules
let now: TimeInterval = 1_800_000_000
let key = "r1:d2:i3"

func plan(
  enabled: Bool = true, dismissed: R.Dismissed? = nil, activities: [R.Live] = [], started: String? = nil,
  foreground: Bool = true, appActive: Bool = true
) -> R.SyncPlan {
  R.sync(
    key: key, enabled: enabled, dismissed: dismissed, now: now, activities: activities, startedKey: started,
    foreground: foreground, appActive: appActive)
}

func stateMap(_ title: String = "Supino") -> [String: Any] {
  [
    "v": 1, "phase": "working", "title": title, "setLine": "Série 2 de 4 · 10 rep.", "setNo": 2, "setCount": 4,
    "detail": "10 × 60 kg", "nextTitle": NSNull(), "nextSetLine": NSNull(), "nextLine": NSNull(),
    "nextDetail": NSNull(), "restStart": NSNull(), "restEnd": NSNull(), "workoutStart": now, "doneSets": 7,
    "totalSets": 18, "progressText": "7/18 séries", "restLabel": "Descanso", "restOverText": "O descanso acabou",
    "staleText": "Sem atualização há 45 min", "future": "ignored",
  ]
}

@main
struct LogicTest {
  static func main() {
    // Constants shared with Dart
    expect(R.dismissTtl == 5 * 3600, "dismissTtl == DEFAULT_DURATION")
    expect(FreyaLaCodec.maxEncodedBytes == 3500, "maxEncodedBytes == kLaMaxEncodedBytes")

    // step 2: disabled first
    expect(plan(enabled: false, started: key).status == "disabled", "disabled wins")

    // step 3: dismissed within the TTL → dismissed; expired → cleared and started
    expect(plan(dismissed: .init(key: key, at: now - 60)).status == "dismissed", "dismissed honoured")
    let expired = plan(dismissed: .init(key: key, at: now - R.dismissTtl - 1))
    expect(expired.status == "request" && expired.clearDismissed, "dismissed expires after 5 h (B24)")
    let other = plan(dismissed: .init(key: "r9:d9:i9", at: now - 60))
    expect(other.status == "request" && !other.clearDismissed, "another session's dismissal doesn't block")

    // step 4: update mine, end other sessions and duplicates
    let live = plan(activities: [
      .init(id: "a", key: "r9:d9:i9", ended: false), .init(id: "b", key: key, ended: false),
      .init(id: "c", key: key, ended: false),
    ])
    expect(live.status == "updated" && live.updateId == "b", "updates the first live one of this session")
    expect(live.endIds == ["a", "c"], "ends other sessions and duplicates: \(live.endIds)")
    expect(plan(activities: [.init(id: "b", key: key, ended: false)], foreground: false).status == "updated",
      "update works in the background (T16)")

    // step 5: dismissal by absence
    let absent = plan(activities: [], started: key, foreground: false)
    expect(absent.status == "dismissed" && absent.persistDismissed && absent.clearStartedKey, "absence → dismissed (B21)")
    expect(plan(activities: [], started: "r9:d9:i9").status == "request", "another startedKey isn't absence")

    // step 6: never request in the background
    expect(plan(foreground: false).status == "notStarted", "Dart background → notStarted")
    let inactive = plan(appActive: false)
    expect(inactive.status == "notStarted" && !inactive.request, "UIKit not active → notStarted (B22)")

    // step 7: request; a lingering finished card goes first
    let fresh = plan(activities: [.init(id: "old", key: key, ended: true)])
    expect(fresh.status == "request" && fresh.request && fresh.endIds == ["old"], "request after ending the ended card")
    let ended = plan(activities: [.init(id: "old", key: key, ended: true)], started: key)
    expect(ended.status == "dismissed", "ended-but-lingering is not live: absence still applies")

    // end rules
    expect(R.endClearsDismissed(reason: "finished") && R.endClearsDismissed(reason: "abandoned"), "finish/abandon clear")
    expect(!R.endClearsDismissed(reason: "cleanup"), "cleanup keeps the dismissal")
    expect(R.validReason("cleanup") && !R.validReason("other") && !R.validReason(nil), "reasons")

    // review fix 2: the observer's dismissal tracking starts from the state seen at observe time
    func dismissedByPerson(_ initial: FreyaLaActivityState, _ updates: [FreyaLaActivityState], app: Bool = false)
      -> Bool
    {
      var t = FreyaLaDismissalTracker(initial: initial)
      var hit = false
      for u in updates where t.see(u, endingByApp: app) { hit = true }
      return hit
    }
    expect(dismissedByPerson(.active, [.dismissed]), "swipe of a live activity → the person's dismissal")
    expect(dismissedByPerson(.stale, [.dismissed]), "swipe of a stale activity → the person's dismissal")
    expect(dismissedByPerson(.pending, [.active, .dismissed]), "pending → active → swipe → the person's")
    expect(!dismissedByPerson(.ended, [.dismissed]),
      "relaunch: a lingering ended card that iOS removes is NOT a dismissal (fix 2)")
    expect(!dismissedByPerson(.active, [.ended, .dismissed]), "finished linger (.after) runs out → not a dismissal")
    expect(!dismissedByPerson(.active, [.dismissed], app: true), "the app's own .immediate end → not a dismissal")
    expect(!dismissedByPerson(.pending, [.dismissed]), "never shown → not a dismissal")
    expect(FreyaLaDismissalTracker.isFinal(.dismissed) && !FreyaLaDismissalTracker.isFinal(.ended),
      "the stream ends at .dismissed only")

    // codec
    do {
      let s = try FreyaLaCodec.decodeState(stateMap())
      expect(s.phase == .working && s.setNo == 2 && s.nextTitle == nil && s.restEnd == nil, "decodes state")
      expect(abs(s.workoutStart.timeIntervalSince1970 - now) < 0.001, "dates are epoch seconds")
      let a = try FreyaLaCodec.decodeStatic([
        "routineId": 1, "dayId": 2, "iteration": 3, "sessionKey": key, "deepLink": NSNull(),
      ])
      expect(a.sessionKey == key && a.deepLink == nil, "decodes attributes")
      let n = try FreyaLaCodec.encodedSize(a, s)
      expect(n > 0 && n < 1024, "typical size \(n) < 1024")
    } catch {
      expect(false, "decode threw \(error)")
    }
    var bad = stateMap()
    bad["phase"] = "dancing"
    do {
      _ = try FreyaLaCodec.decodeState(bad)
      expect(false, "unknown phase must fail")
    } catch FreyaLaCodecError.badArgs {
      expect(true, "unknown phase → BAD_ARGS")
    } catch {
      expect(false, "wrong error \(error)")
    }
    do {
      _ = try FreyaLaCodec.decodeState("nope")
      expect(false, "a string state must fail")
    } catch FreyaLaCodecError.badArgs {
      expect(true, "non-map → BAD_ARGS")
    } catch {
      expect(false, "wrong error \(error)")
    }
    // the size backstop: 12 strings far over the Dart cap
    do {
      let huge = try FreyaLaCodec.decodeState(stateMap(String(repeating: "👨‍👩‍👧‍👦", count: 200)))
      try FreyaLaCodec.checkSize(nil, huge)
      expect(false, "oversized content must be refused")
    } catch FreyaLaCodecError.badArgs(let m) {
      expect(m.hasPrefix("content too large: "), "size refusal message: \(m)")
    } catch {
      expect(false, "wrong error \(error)")
    }

    print("logic_test: \(checks) checks, \(failures) failed")
    if failures > 0 { exit(1) }
  }
}
