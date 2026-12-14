/// Freya whole-workout Live Activity: the wire model and the pure `sync` / `end` rules (health runbooks
/// freya-live-activity-PLAN.md §5.1, §7). Foundation only, no availability, so it compiles in both targets and in
/// the macOS logic harness (test/lamaral/live_activity/swift/logic_test.swift). Appended to RestAttributes.swift;
/// the import is for the harness (the host already imports Foundation; HOST_IMPORTS allows it): an accepted
/// deviation from "snippets carry no imports" (implementation review, 2026-12-14).
import Foundation

/// = Dart FreyaActivityPhase (raw values are the wire format).
enum FreyaWorkoutPhase: String, Codable, Hashable {
  case general, working, resting, countUp, restOver, finished
}

/// = Dart FreyaActivityState, field for field. `detail` / `nextDetail` may carry the weight: only the expanded
/// Dynamic Island reads them (FreyaExpandedBottom; checked by tool/lamaral/checks/live_activity.sh).
struct FreyaWorkoutContentState: Codable, Hashable {
  var v: Int
  var phase: FreyaWorkoutPhase
  var title: String
  var setLine: String
  var setNo: Int?
  var setCount: Int?
  var detail: String?
  var nextTitle: String?
  var nextSetLine: String?
  var nextLine: String?
  var nextDetail: String?
  var restStart: Date?
  var restEnd: Date?
  var workoutStart: Date
  var doneSets: Int
  var totalSets: Int
  var progressText: String
  var restLabel: String
  var restOverText: String
  var staleText: String
}

/// The static fields of FreyaWorkoutAttributes (never displayed).
struct FreyaWorkoutStatic: Codable, Hashable {
  var routineId: Int
  var dayId: Int
  var iteration: Int
  var sessionKey: String
  var deepLink: String?
}

enum FreyaLaCodecError: Error {
  case badArgs(String)
}

/// Decoding of the channel arguments and the size backstop.
enum FreyaLaCodec {
  static let maxEncodedBytes = 3500

  private static func data(_ any: Any?, _ name: String) throws -> Data {
    guard let map = any as? [String: Any], JSONSerialization.isValidJSONObject(map) else {
      throw FreyaLaCodecError.badArgs("\(name) is not a map")
    }
    return try JSONSerialization.data(withJSONObject: map)
  }

  static func decodeState(_ any: Any?) throws -> FreyaWorkoutContentState {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .secondsSince1970
    do {
      return try decoder.decode(FreyaWorkoutContentState.self, from: try data(any, "state"))
    } catch let e as FreyaLaCodecError {
      throw e
    } catch {
      throw FreyaLaCodecError.badArgs("state: \(error)")
    }
  }

  static func decodeStatic(_ any: Any?) throws -> FreyaWorkoutStatic {
    do {
      return try JSONDecoder().decode(FreyaWorkoutStatic.self, from: try data(any, "attributes"))
    } catch let e as FreyaLaCodecError {
      throw e
    } catch {
      throw FreyaLaCodecError.badArgs("attributes: \(error)")
    }
  }

  /// JSONEncoder bytes of attributes + state (the plugin refuses more than maxEncodedBytes before ActivityKit).
  static func encodedSize(_ a: FreyaWorkoutStatic?, _ s: FreyaWorkoutContentState?) throws -> Int {
    let e = JSONEncoder()
    e.dateEncodingStrategy = .secondsSince1970
    var n = 0
    if let a = a { n += try e.encode(a).count }
    if let s = s { n += try e.encode(s).count }
    return n
  }

  static func checkSize(_ a: FreyaWorkoutStatic?, _ s: FreyaWorkoutContentState?) throws {
    let n = try encodedSize(a, s)
    if n > maxEncodedBytes { throw FreyaLaCodecError.badArgs("content too large: \(n) bytes") }
  }
}

/// The `sync` / `end` decisions of plan §7, separated from ActivityKit so they can be tested on the Mac.
enum FreyaLaRules {
  /// == Dart kDismissTtl == DEFAULT_DURATION (checked by checks/live_activity.sh).
  static let dismissTtl: TimeInterval = 5 * 3600

  /// A live (.active / .stale) or a lingering ended activity, as the plugin sees it.
  struct Live: Equatable {
    var id: String
    var key: String
    var ended: Bool
  }

  struct Dismissed: Equatable {
    var key: String
    var at: TimeInterval
  }

  /// What the plugin records after a successful request: the session, the device's boot time
  /// (sysctl kern.boottime) and when. Absence only means "the person swiped it away" while all three still hold.
  struct Started: Equatable {
    var key: String
    var bootTime: TimeInterval
    var startedAt: TimeInterval
  }

  /// iOS ends an activity after at most 8 h; an older record says nothing about a swipe.
  static let startedMaxAge: TimeInterval = 8 * 3600
  /// kern.boottime moves slightly with clock adjustments; a reboot moves it by far more.
  static let bootTolerance: TimeInterval = 60

  /// What `sync` does, in order: end `endIds` (.immediate), update `updateId` or request, persist, answer.
  struct SyncPlan: Equatable {
    /// started is answered only after a successful request ("request" here).
    var status: String
    var updateId: String? = nil
    var endIds: [String] = []
    var request = false
    var persistDismissed = false
    var clearStarted = false
    var clearDismissed = false
  }

  static func sync(
    key: String, enabled: Bool, dismissed: Dismissed?, now: TimeInterval, activities: [Live],
    started: Started?, bootTime: TimeInterval, foreground: Bool, appActive: Bool
  ) -> SyncPlan {
    // 2. Live Activities switched off for the app: forget what we started, so a re-enabled session requests anew
    guard enabled else { return SyncPlan(status: "disabled", clearStarted: started != nil) }
    // 3. A dismissed session stays away for dismissTtl, unless finish/abandon cleared it
    var clearDismissed = false
    if let d = dismissed {
      if now - d.at < dismissTtl {
        if d.key == key { return SyncPlan(status: "dismissed") }
      } else {
        clearDismissed = true
      }
    }
    // 4. Other sessions' activities end; this session's first live one is updated, duplicates end
    let live = activities.filter { !$0.ended }
    var endIds = live.filter { $0.key != key }.map { $0.id }
    let mine = live.filter { $0.key == key }
    if let first = mine.first {
      endIds += mine.dropFirst().map { $0.id }
      return SyncPlan(status: "updated", updateId: first.id, endIds: endIds, clearDismissed: clearDismissed)
    }
    // 5. Dismissal by absence: we started this session and nobody of ours ended it, yet it's gone. Not when the
    //    phone rebooted since, the record is older than iOS's 8 h limit, or iOS ended it (an .ended activity of
    //    this session is still listed): then the record is stale and is dropped.
    var clearStarted = false
    if let st = started, st.key == key {
      let rebooted = abs(st.bootTime - bootTime) > bootTolerance
      let tooOld = now - st.startedAt > startedMaxAge
      let systemEnded = activities.contains { $0.ended && $0.key == key }
      if !(rebooted || tooOld || systemEnded) {
        return SyncPlan(
          status: "dismissed", endIds: endIds, persistDismissed: true, clearStarted: true,
          clearDismissed: clearDismissed)
      }
      clearStarted = true
    }
    // 6. Never request in the background (Dart's view and UIKit's)
    guard foreground && appActive else {
      return SyncPlan(
        status: "notStarted", endIds: endIds, clearStarted: clearStarted, clearDismissed: clearDismissed)
    }
    // 7. Request; a lingering finished card ("Treino concluído") of an earlier session goes first
    endIds += activities.filter { $0.ended }.map { $0.id }
    return SyncPlan(
      status: "request", endIds: endIds, request: true, clearStarted: clearStarted, clearDismissed: clearDismissed)
  }

  /// `end`: the started record is removed first (so our own end is never read as a dismissal); finish/abandon also
  /// forget a dismissal (the same day + iteration may run again).
  static func endClearsDismissed(reason: String) -> Bool {
    reason == "finished" || reason == "abandoned"
  }

  static func validReason(_ r: String?) -> Bool {
    r == "cleanup" || r == "finished" || r == "abandoned"
  }
}

/// ActivityKit's `ActivityAuthorizationError` cases (Xcode 27.2 SDK swiftinterface) as the rules see them.
enum FreyaLaRequestError: Equatable {
  case attributesTooLarge, malformedActivityIdentifier
  case denied, unsupported, unsupportedTarget, unentitled
  case visibility, globalMaximumExceeded, targetMaximumExceeded, persistenceFailure
  /// missingProcessIdentifier, reconnectNotPermitted and any future case
  case other
}

/// What a failed `Activity.request` answers Dart.
enum FreyaLaRequestOutcome: Equatable {
  /// BAD_ARGS: Dart never re-sends this content.
  case badArgs
  /// A sync status ("disabled" / "notStarted"): Dart retries at the next foreground transition.
  case status(String)

  static func of(_ e: FreyaLaRequestError) -> FreyaLaRequestOutcome {
    switch e {
    case .attributesTooLarge, .malformedActivityIdentifier: return .badArgs
    case .denied, .unsupported, .unsupportedTarget, .unentitled: return .status("disabled")
    case .visibility, .globalMaximumExceeded, .targetMaximumExceeded, .persistenceFailure, .other:
      return .status("notStarted")
    }
  }
}

/// ActivityKit's `ActivityState` as the rules see it (`pending`: iOS 26, requested but not shown yet).
enum FreyaLaActivityState: Equatable {
  case pending, active, stale, ended, dismissed
}

/// The state observer's memory of one activity (the fast path of the dismissal tracking). It starts from the
/// activity's state when observation begins, so after a relaunch a lingering ended card ("Treino concluído")
/// that iOS later removes is not read as the person's swipe.
struct FreyaLaDismissalTracker {
  private(set) var last: FreyaLaActivityState

  init(initial: FreyaLaActivityState) { last = initial }

  /// Feeds one state update. True only for the person's dismissal: `.dismissed` straight from `.active` /
  /// `.stale`, and not an `.immediate` end the app itself sent. After `.ended` a dismissal is never theirs.
  mutating func see(_ s: FreyaLaActivityState, endingByApp: Bool) -> Bool {
    defer { last = s }
    return s == .dismissed && (last == .active || last == .stale) && !endingByApp
  }

  /// No more updates follow (the observer stops and forgets the id).
  static func isFinal(_ s: FreyaLaActivityState) -> Bool { s == .dismissed }
}
