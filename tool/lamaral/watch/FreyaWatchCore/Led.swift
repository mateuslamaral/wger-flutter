// Freya watch: Watch-led (step 5, tool/lamaral/watch/STEP5-PLAN.md §2.9, §3). The phone follows the watch's own
// workout and sends numbered commands; the watch stays its only writer and applies each one with its own Registrar
// path, or refuses it. Foundation only: host-tested (test/lamaral/watch/swift/led_test.swift).
import Foundation

/// What a phone command did to the watch's own workout; the app then does the rest (record, rest alert, HealthKit).
public enum LedOutcome: Equatable {
  /// A set logged: record the event, start its rest, tap.
  case logged(WatchEvent)
  /// The rest was skipped or extended.
  case rest
  /// Paused (true) or resumed (false).
  case paused(Bool)
  /// Ended: record the event and save to Health at once.
  case ended(WatchEvent)
  /// Nothing changed: another account or workout, a seq already applied, or refused. The reply's `lastSeq` says
  /// which (a refused command's seq stays above it).
  case answered
}

public enum LedCommands {
  /// Applies [c] to the watch's own workout [s] when it is that account's workout and the seq is new (STEP5-PLAN
  /// §2.9); its seq is taken (`phoneSeq`) only when it applied. `log`: the current set only, not logged, active, no
  /// hold, in the page's weight unit; dated by the watch. `skipRest` / `addRest`: only the rest the phone saw. `pause`:
  /// the target state (already there applies without a change). `end`: the phone's tap time, clamped (`endTime`); an
  /// end without one (Together's form) is refused; at `.ended` it is answered.
  public static func apply(_ c: LinkCommand, to s: inout SessionState, now: Date, ids: IDSource) -> LedOutcome {
    guard c.owner == s.owner, c.sessionId == s.session.id, let seq = c.seq, seq > (s.phoneSeq ?? 0) else {
      return .answered
    }
    switch c.op {
    case .log:
      guard let values = c.values, c.setKey == s.page.key, canLog(s),
            values.weightUnit == nil || values.weightUnit == s.page.weightUnitId else { return .answered }
      let e = SessionEngine.log(&s, values: SetValues(reps: values.reps, weight: values.weight, rir: values.rir),
                                now: now, ids: ids)
      s.phoneSeq = seq
      return .logged(e)
    case .skipRest, .addRest:
      guard s.phase != .ended, let r = s.rest, let named = c.rest, RestClock.matches(named, r.endsAt) else {
        return .answered
      }
      if c.op == .skipRest { SessionEngine.skipRest(&s) } else { SessionEngine.addRest(&s, now: now) }
      s.phoneSeq = seq
      return .rest
    case .pause:
      guard s.phase != .ended, let target = c.paused else { return .answered }
      s.phoneSeq = seq
      if target == s.isPaused { return .answered }
      if target { SessionEngine.pause(&s, now: now) } else { SessionEngine.unpause(&s, now: now) }
      return .paused(target)
    case .end:
      guard let tap = c.at else { return .answered }
      if s.phase == .ended {
        s.phoneSeq = seq
        return .answered
      }
      let e = SessionEngine.end(&s, now: endTime(s, phoneAt: Date(timeIntervalSince1970: TimeInterval(tap) / 1000),
                                                 now: now))
      s.phoneSeq = seq
      return .ended(e)
    case .select, .draft:
      return .answered
    }
  }

  /// The phone's end time, clamped between the watch's last logged set (or the workout's start) and the watch's own
  /// clock: a phone clock that runs ahead or behind can't cut a set off or end in the future.
  public static func endTime(_ s: SessionState, phoneAt: Date, now: Date) -> Date {
    let lower = max(s.session.start, s.logs.values.map(\.date).max() ?? s.session.start)
    return max(lower, min(phoneAt, now))
  }

  /// Whether the watch would apply a `log` for its shown set now: active, not logged, no hold running.
  public static func canLog(_ s: SessionState) -> Bool {
    s.phase == .active && s.logs[s.page.key] == nil && s.hold == nil
  }

  /// The watch's own workout as the phone shows it (§2.3): the shown set with its draft and exercise, whether a `log`
  /// would apply, the last phone command applied, and the done sets with the values of the latest 100.
  public static func live(_ s: SessionState, unsent: Int, now: Date) -> LinkLive {
    let rest = s.rest.map { LinkRest(endsAt: RestClock.millis($0.endsAt), total: min(3600, max(0, $0.total))) }
    let phase: LinkPhase = s.phase == .ended ? .ended : (s.phase == .endPrompt ? .endPrompt : .active)
    let shown = s.phase == .active
    let p = s.page
    let draft = shown ? SessionEngine.draft(s, at: s.index) : nil
    let done = Array(s.logs.keys.sorted().prefix(500))
    let recent = done.compactMap { s.logs[$0] }.sorted { ($0.date, $0.pageKey) > ($1.date, $1.pageKey) }.prefix(100)
    var doneValues: [String: LinkValues] = [:]
    for l in recent {
      doneValues[l.pageKey] = LinkValues(reps: l.repetitions, weight: l.weight, rir: l.rir, weightUnit: l.weightUnitId)
    }
    return LinkLive(owner: s.owner, sessionId: s.session.id, routineId: s.session.routineId, dayId: s.session.dayId,
                    iteration: s.session.iteration, setKey: shown ? p.key : nil,
                    draft: draft.map { LinkValues(reps: $0.reps, weight: $0.weight, rir: $0.rir,
                                                  weightUnit: p.weightUnitId) },
                    canLog: canLog(s), rest: rest, paused: s.isPaused, phase: phase, done: done,
                    lastSeq: min(1_000_000, s.phoneSeq ?? 0), unsent: min(100_000, unsent),
                    workoutStart: RestClock.millis(s.session.start), sentAt: RestClock.millis(now),
                    exercise: shown ? String(p.exerciseName.prefix(120)) : nil, doneValues: doneValues)
  }
}
