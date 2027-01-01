// Guided session state machine (plan §2.1.2, W-D13/W-D14/W-D15). Pure value type: every action returns the
// events to queue; the app persists the state after each action (crash recovery, §3.4).
import Foundation

public struct RestState: Codable, Equatable {
  public var endsAt: Date
  public var total: Int
  /// Page shown after the rest.
  public var nextIndex: Int
  /// Page just logged (for `Última: …`).
  public var lastKey: String
}

public struct HoldState: Codable, Equatable {
  public var key: String
  public var start: Date
}

public enum SessionPhase: String, Codable, Equatable { case active, endPrompt, ended }

public enum DotState: String, Equatable { case done, current, todo }

public struct SessionState: Codable, Equatable {
  public var owner: String
  public var dayName: String
  public var session: SessionRecord
  public var pages: [Page]
  public var units: Units
  public var plateStep: Double
  public var logs: [String: LogRecord] = [:]
  public var skipped: Set<String> = []
  public var index: Int = 0
  public var phase: SessionPhase = .active
  public var rest: RestState?
  public var hold: HoldState?
  public var pausedAt: Date?
  public var pausedTotal: TimeInterval = 0
  /// Set after a crash recovery; cleared by the next log (`Treino retomado` banner).
  public var recovered = false
  /// HealthKit workout saved to Health (`Salvar no Saúde`) or discarded (`Não salvar`); nil until chosen.
  public var savedToHealth: Bool?
  /// Follow mode (part 2): sets whose numbers came from the phone. Their draft is the page's (the phone's numbers),
  /// never the watch's own last set. Nil outside follow mode (and in a session saved before part 2).
  public var phoneNumbers: Set<String>?
  /// Watch-led (step 5): the last phone command applied to this, the watch's own workout (`live.lastSeq`). Nil before
  /// the first (and in a session saved before step 5).
  public var phoneSeq: Int?
  /// The watch's own workout, ended: its Health save failed ("O Saúde não salvou o treino", Tentar de novo / Não
  /// salvar). Nil while it saves (Encerrar saves at once, step 5 plan).
  public var healthSaveFailed: Bool?
  /// The watch's own workout, ended: its Health save started (written before HealthKit is asked, as follow mode's
  /// `saveStarted`). After a relaunch without the HealthKit session it is never saved again. Nil before.
  public var healthSaveStarted: Bool?

  public var page: Page { pages[index] }
  public var isPaused: Bool { pausedAt != nil }
}

public typealias IDSource = () -> String

public enum SessionEngine {
  public enum Failure: Error, Equatable { case noDay, restDay, noPages, noRoutine }

  // MARK: start / end

  public static func start(copy: WatchCopy, dayId: Int, now: Date, ids: IDSource) throws -> (SessionState, WatchEvent) {
    guard let routine = copy.routine else { throw Failure.noRoutine }  // never a session with routine id 0
    guard let day = copy.day(dayId) else { throw Failure.noDay }
    guard !day.isRest else { throw Failure.restDay }
    guard !day.pages.isEmpty else { throw Failure.noPages }
    let rec = SessionRecord(id: ids(), routineId: routine.id, dayId: day.dayId, iteration: day.iteration,
                            start: now, rev: 1)
    let s = SessionState(owner: copy.owner, dayName: day.name, session: rec, pages: day.pages, units: copy.units,
                         plateStep: copy.plateStep)
    return (s, event(.sessionOpen, s, log: nil, now: now))
  }

  public static func event(_ kind: EventKind, _ s: SessionState, log: LogRecord?, now: Date) -> WatchEvent {
    WatchEvent(kind: kind, owner: s.owner, id: log?.id ?? s.session.id, sentAt: now, session: s.session, log: log)
  }

  /// Encerrar (confirmed): closes the session record (rev + 1) and emits `session_close`.
  public static func end(_ s: inout SessionState, now: Date, impression: String? = nil) -> WatchEvent {
    if let p = s.pausedAt { s.pausedTotal += now.timeIntervalSince(p); s.pausedAt = nil }
    s.session.end = now
    s.session.impression = impression
    s.session.rev += 1
    s.phase = .ended
    s.rest = nil
    s.hold = nil
    return event(.sessionClose, s, log: nil, now: now)
  }

  // MARK: drafts (W-D14)

  /// Values the set page shows: the page's own log (re-log), else the last values logged for the same exercise
  /// (warmups and working sets do not feed each other), else the plan.
  public static func draft(_ s: SessionState, at i: Int) -> SetValues {
    let p = s.pages[i]
    if let l = s.logs[p.key] { return SetValues(reps: l.repetitions, weight: l.weight, rir: l.rir) }
    // The phone sent numbers for this set: they win over the watch's own last set.
    if s.phoneNumbers?.contains(p.key) == true { return SetValues(reps: p.reps, weight: p.weight, rir: p.rir) }
    let same = s.logs.values.filter { l in
      guard let lp = s.pages.first(where: { $0.key == l.pageKey }) else { return false }
      return lp.exerciseId == p.exerciseId && lp.isWarmup == p.isWarmup
        && lp.repsUnitId == p.repsUnitId && lp.weightUnitId == p.weightUnitId
    }
    if let last = same.max(by: { ($0.date, $0.pageKey) < ($1.date, $1.pageKey) }) {
      return SetValues(reps: last.repetitions, weight: last.weight, rir: p.rir ?? last.rir)
    }
    return SetValues(reps: p.reps, weight: p.weight, rir: p.rir)
  }

  /// True when the draft is still the plan (the set page then shows plan ranges `8–10 × 60`).
  public static func draftIsPlan(_ s: SessionState, at i: Int) -> Bool {
    let p = s.pages[i]
    return draft(s, at: i) == SetValues(reps: p.reps, weight: p.weight, rir: p.rir) && s.logs[p.key] == nil
  }

  // MARK: log → rest → next

  /// Registrar. A page logged before is re-logged under the same id with rev + 1 and does not move on.
  @discardableResult
  public static func log(_ s: inout SessionState, values: SetValues, now: Date, ids: IDSource) -> WatchEvent {
    let i = s.index
    let p = s.pages[i]
    let previous = s.logs[p.key]
    let rec = LogRecord(id: previous?.id ?? ids(), sessionId: s.session.id, pageKey: p.key, slotEntryId: p.slotEntryId,
                        exerciseId: p.exerciseId, routineId: s.session.routineId, iteration: s.session.iteration,
                        repetitions: values.reps, repetitionsTarget: p.reps, repetitionsUnitId: p.repsUnitId,
                        weight: values.weight, weightTarget: p.weight, weightUnitId: p.weightUnitId,
                        rir: values.rir, rirTarget: p.rir, date: now, rev: (previous?.rev ?? 0) + 1)
    s.logs[p.key] = rec
    s.skipped.remove(p.key)
    s.recovered = false
    s.hold = nil
    if previous == nil { advance(&s, from: i, now: now) }
    return event(.logUpsert, s, log: rec, now: now)
  }

  static func nextOpen(_ s: SessionState, after i: Int) -> Int? {
    let open = { (j: Int) in s.logs[s.pages[j].key] == nil && !s.skipped.contains(s.pages[j].key) }
    if let j = s.pages.indices.first(where: { $0 > i && open($0) }) { return j }
    return s.pages.indices.first(where: { $0 != i && open($0) })
  }

  /// Superset: no rest between members of a round (next page is the same slot and the same set number).
  public static func restsAfter(_ s: SessionState, page i: Int, next j: Int) -> Bool {
    restSeconds(s, page: i, next: j) != nil
  }

  /// The shared rest rule (`RestRule`) for page i followed by page j. The watch has no default countdown: the phone
  /// resolves "no rest set" into the copy's seconds.
  static func restSeconds(_ s: SessionState, page i: Int, next j: Int) -> Int? {
    let p = s.pages[i], n = s.pages[j]
    let inRound = p.isSuperset && j == i + 1 && n.slotIndex == p.slotIndex && n.setNr == p.setNr
    return RestRule.seconds(planned: p.restSeconds, defaultSeconds: nil, insideSupersetRound: inRound)
  }

  static func advance(_ s: inout SessionState, from i: Int, now: Date) {
    guard let j = nextOpen(s, after: i) else {
      s.rest = nil
      s.phase = .endPrompt
      return
    }
    if let secs = restSeconds(s, page: i, next: j) {
      s.rest = RestState(endsAt: now.addingTimeInterval(TimeInterval(secs)), total: secs, nextIndex: j,
                         lastKey: s.pages[i].key)
    } else {
      s.rest = nil
    }
    s.index = j
  }

  public static func restRemaining(_ s: SessionState, now: Date) -> Int {
    guard let r = s.rest else { return 0 }
    return max(0, Int(r.endsAt.timeIntervalSince(now).rounded(.up)))
  }

  /// Pular / Próxima série.
  public static func skipRest(_ s: inout SessionState) {
    guard let r = s.rest else { return }
    s.rest = nil
    s.index = r.nextIndex
  }

  /// +30 s.
  public static func addRest(_ s: inout SessionState, seconds: Int = 30, now: Date) {
    guard var r = s.rest else { return }
    if r.endsAt < now { r.endsAt = now }
    r.endsAt = r.endsAt.addingTimeInterval(TimeInterval(seconds))
    r.total += seconds
    s.rest = r
  }

  // MARK: navigation

  /// Anterior / Próximo (swipe or Crown): moves the current page; a running rest stays.
  public static func select(_ s: inout SessionState, index: Int) {
    guard s.pages.indices.contains(index) else { return }
    s.index = index
    if s.phase == .endPrompt { s.phase = .active }
  }

  /// `Pular exercício`: skips this exercise's open pages in the slot and moves on.
  public static func skipExercise(_ s: inout SessionState, now: Date) {
    let p = s.page
    for q in s.pages where q.slotIndex == p.slotIndex && q.exerciseId == p.exerciseId && s.logs[q.key] == nil {
      s.skipped.insert(q.key)
    }
    s.rest = nil
    s.hold = nil
    if let j = nextOpen(s, after: s.index) { s.index = j } else { s.phase = .endPrompt }
  }

  /// Encerrar on the controls page → `Encerrar agora?`.
  public static func askEnd(_ s: inout SessionState) { if s.phase == .active { s.phase = .endPrompt; s.hold = nil } }

  /// `Voltar ao treino` from `Encerrar agora?`.
  public static func resume(_ s: inout SessionState) { if s.phase == .endPrompt { s.phase = .active } }

  // MARK: pause

  public static func pause(_ s: inout SessionState, now: Date) { if s.pausedAt == nil { s.pausedAt = now } }
  public static func unpause(_ s: inout SessionState, now: Date) {
    if let p = s.pausedAt { s.pausedTotal += now.timeIntervalSince(p); s.pausedAt = nil }
  }

  public static func elapsed(_ s: SessionState, now: Date) -> TimeInterval {
    let endAt = s.session.end ?? now
    let paused = s.pausedTotal + (s.pausedAt.map { endAt.timeIntervalSince($0) } ?? 0)
    return max(0, endAt.timeIntervalSince(s.session.start) - paused)
  }

  // MARK: timed sets (Seconds / Minutes)

  public static func isTimed(_ s: SessionState, at i: Int) -> Bool { s.units.pair(for: s.pages[i]).reps.isTime }

  /// Hold target in seconds (from the draft), nil when none.
  public static func holdTarget(_ s: SessionState, at i: Int) -> TimeInterval? {
    guard let v = draft(s, at: i).reps, v > 0 else { return nil }
    return s.units.pair(for: s.pages[i]).reps == .minutes ? v * 60 : v
  }

  /// Iniciar on a timed set.
  public static func startHold(_ s: inout SessionState, now: Date) {
    s.hold = HoldState(key: s.page.key, start: now)
  }

  /// Parar (or the target reached): logs the held time on the HOLD's page (even after swiping to another page),
  /// clamped to the Crown bounds (3600 s / 60 min) and snapped to the field's step like an Ajustar edit.
  @discardableResult
  public static func finishHold(_ s: inout SessionState, now: Date, ids: IDSource) -> WatchEvent? {
    guard let h = s.hold, let i = s.pages.firstIndex(where: { $0.key == h.key }) else { return nil }
    s.index = i
    var secs = min(Crown.seconds.max, max(0, now.timeIntervalSince(h.start)).rounded())
    if let target = holdTarget(s, at: i), secs > target, secs - target < 1 { secs = target }
    var v = draft(s, at: i)
    let kind = s.units.pair(for: s.pages[i]).reps
    v.reps = kind == .minutes ? Crown.minutes.snap(secs / 60) : secs
    return log(&s, values: v, now: now, ids: ids)
  }

  /// Order of a recorded event (review fix): enqueue (persist) FIRST, send ALWAYS, then save the session state.
  /// A crash after the enqueue can at worst replay a logged set on screen; it can never lose one.
  /// Returns the failure codes to log (fixed strings, no payload).
  public static func record(_ e: WatchEvent, state: SessionState,
                            enqueue: (WatchEvent) throws -> String,
                            send: (String) -> Void,
                            save: (SessionState) throws -> Void) -> [String] {
    var failures: [String] = []
    var json: String?
    do { json = try enqueue(e) } catch { failures.append("queue.write.failed") }
    if json == nil { json = try? e.json() }
    if let json { send(json) } else { failures.append("event.encode.failed") }
    do { try save(state) } catch { failures.append("session.write.failed") }
    return failures
  }

  // MARK: counting (warmups are not counted)

  static func group(_ s: SessionState, _ i: Int) -> [Int] {
    let p = s.pages[i]
    return s.pages.indices.filter {
      s.pages[$0].slotIndex == p.slotIndex && s.pages[$0].exerciseId == p.exerciseId && !s.pages[$0].isWarmup
    }
  }

  /// `Série n de N` for page i; nil for a warmup.
  public static func position(_ s: SessionState, _ i: Int) -> (n: Int, of: Int)? {
    guard !s.pages[i].isWarmup else { return nil }
    let g = group(s, i)
    guard let k = g.firstIndex(of: i) else { return nil }
    return (k + 1, g.count)
  }

  public static func dots(_ s: SessionState, _ i: Int) -> [DotState] {
    guard !s.pages[i].isWarmup else { return [] }
    return group(s, i).map { j in j == i ? .current : (s.logs[s.pages[j].key] != nil ? .done : .todo) }
  }

  /// `Superset · k de m` for page i.
  public static func supersetPosition(_ s: SessionState, _ i: Int) -> (k: Int, of: Int)? {
    let p = s.pages[i]
    guard p.isSuperset else { return nil }
    var members: [Int] = []
    for q in s.pages where q.slotIndex == p.slotIndex && !members.contains(q.exerciseId) { members.append(q.exerciseId) }
    guard let k = members.firstIndex(of: p.exerciseId) else { return nil }
    return (k + 1, members.count)
  }

  /// Next member of the same superset round (`Depois: Tríceps corda`).
  public static func nextInRound(_ s: SessionState, _ i: Int) -> Page? {
    guard s.pages.indices.contains(i + 1) else { return nil }
    let p = s.pages[i], n = s.pages[i + 1]
    return p.isSuperset && n.slotIndex == p.slotIndex && n.setNr == p.setNr ? n : nil
  }

  /// `10 de 12 séries` / `1 de 1 série` (plural by the total; `logged` = `… registradas`).
  public static func countText(done: Int, total: Int, logged: Bool, _ L: Localizer) -> String {
    let one = Plural.isOne(total, L.lang)
    let key = logged ? (one ? "%lld de %lld série registrada" : "%lld de %lld séries registradas")
                     : (one ? "%lld de %lld série" : "%lld de %lld séries")
    return L.t(key, done, total)
  }

  /// Summary `10 de 12 séries` (working sets only).
  public static func counts(_ s: SessionState) -> (done: Int, total: Int) {
    let work = s.pages.filter { !$0.isWarmup }
    return (work.filter { s.logs[$0.key] != nil }.count, work.count)
  }
}

// MARK: - Start requests (W-F7) and workout recovery (plan §3.4, §12)

public enum StartDecision: Equatable {
  /// A Freya session already runs: change nothing, only bring the app forward (never end, replace or fork it).
  case bringForward
  case start(dayId: Int)
  /// Rest day, old copy, no copy or no routine: open on Hoje, start nothing.
  case openHoje
}

public enum StartRequest {
  /// Action button `StartWorkoutIntent`, phone `startWatchApp` → `handle(_:)`, and a repeat of either.
  public static func decide(session: SessionState?, home: HomeState) -> StartDecision {
    if session != nil { return .bringForward }
    if case .training(let d) = home { return .start(dayId: d.dayId) }
    return .openHoje
  }
}

public enum RecoveryAction: Equatable {
  /// A HealthKit session came back with Freya's own session running: keep Freya's id, mark it `recovered`.
  case resume
  /// Encerrar already ran: keep the recovered builder for the summary (Salvar must still save it).
  case keepForSummary
  /// HealthKit session without a Freya session: end it without saving.
  case endOrphan
  /// Nothing recovered at launch yet: wait the grace period for a late `handleActiveWorkoutRecovery`.
  case waitGrace
  /// Still nothing after the grace period: start a new HealthKit session at the Freya session's start.
  case restart(at: Date)
  case nothing
}

public enum Recovery {
  public static let grace: TimeInterval = 5

  /// `hkRecovered`: `recoverActiveWorkoutSession` returned a session. `system`: from `handleActiveWorkoutRecovery`.
  /// `afterGrace`: the launch path already waited `grace` and tried once more.
  public static func decide(freya: SessionState?, hkRecovered: Bool, system: Bool, afterGrace: Bool) -> RecoveryAction {
    if hkRecovered {
      guard let s = freya else { return .endOrphan }
      return s.phase == .ended ? .keepForSummary : .resume
    }
    guard !system, let s = freya else { return .nothing }
    // Ended before its save finished: a late recovery gets its grace too, then the save goes on without it
    // (`OwnHealth.route`).
    if s.phase == .ended { return afterGrace ? .nothing : .waitGrace }
    return afterGrace ? .restart(at: s.session.start) : .waitGrace
  }

  /// The rebuilt Freya state: same session id, pages and logs; only `recovered` is set.
  public static func rebuilt(_ s: SessionState) -> SessionState {
    var r = s
    r.recovered = true
    return r
  }
}

/// How the watch's own ended workout reaches Health (the own workout's `FollowEndRoute`).
public enum OwnHealthRoute: Equatable {
  /// Finish the HealthKit session.
  case healthKit
  /// Recovery may still bring the session back: it runs the save once it has decided.
  case wait
  /// No session, never saved: save from the recorded start, without heart rate.
  case withoutSession
  /// No session and a save had started (it finished before the app stopped): close, never save again.
  case clear
}

/// Follow mode's route (`FollowData.endRoute`) for the watch's own workout.
public enum OwnHealth {
  /// With the HealthKit session it is finished; while recovery may still bring it back, nothing yet; without it, saved
  /// from the recorded start, never once a save had started (it finished before the app stopped).
  public static func route(_ s: SessionState, hasSession: Bool, recovering: Bool) -> OwnHealthRoute {
    guard s.phase == .ended else { return .clear }
    if hasSession { return .healthKit }
    if recovering { return .wait }
    if s.healthSaveStarted == true { return .clear }
    return .withoutSession
  }
}

// MARK: - Haptics and the rest-end alert (watch rest fixes, gym build 2026-12-29)

public enum WatchHaptic: Equatable {
  /// `.success`: a set logged with no rest after it.
  case logged
  /// `.start`: a rest starts (the same tap confirms the log).
  case restStart
  /// `.notification`: the rest is over (stronger than the start tap).
  case restEnd
}

/// How the rest-end backup notification shows when it reaches `willPresent`.
/// `hidden`: app on screen (the in-app tap and the green screen say it). `silentBanner`: wrist down and the in-app tap
/// already played. `banner`: wrist down and no tap yet: the system plays its own sound and tap, and claims the rest
/// end so the in-app tap skips it (exactly one tap, whichever fires first).
public enum RestBackupPresentation: Equatable { case hidden, silentBanner, banner }

public enum RestAlertPlan {
  /// The tap after a log: a rest starting gets the rest-start tap, otherwise the log tap.
  public static func afterLog(_ s: SessionState) -> WatchHaptic {
    s.rest != nil && !s.isPaused ? .restStart : .logged
  }

  /// When the rest-end tap fires: nil with no rest or while the workout is paused (no taps while paused).
  public static func alertAt(_ s: SessionState) -> Date? {
    guard let r = s.rest, !s.isPaused else { return nil }
    return r.endsAt
  }

  /// After Retomar: only a rest still running gets its tap; one that ran out during the pause stays silent.
  public static func alertAfterResume(_ s: SessionState, now: Date) -> Date? {
    guard let end = alertAt(s), end > now else { return nil }
    return end
  }

  public static func backup(appActive: Bool, alreadyTapped: Bool) -> RestBackupPresentation {
    appActive ? .hidden : (alreadyTapped ? .silentBanner : .banner)
  }

  /// After the in-app tap: on screen, the backup is removed (nothing more to say); off screen it stays, so the alert
  /// is still there when the wrist comes up.
  public static func removeBackupAfterTap(appActive: Bool) -> Bool { appActive }
}

/// One rest rule for both apps and every mode (health review §4.2); the phone's copy is `watchRestRule` in
/// lib/lamaral/watch/link.dart, and both are tested against test/lamaral/watch/fixtures/rest_rule.json.
public enum RestRule {
  /// - planned > 0 → that rest; planned 0 → no rest (drop sets);
  /// - nothing planned → the default countdown when it is on (`defaultSeconds` non-nil and > 0), else no rest;
  /// - never between members of one superset round, only after the round's last member.
  public static func seconds(planned: Int?, defaultSeconds: Int?, insideSupersetRound: Bool) -> Int? {
    if insideSupersetRound { return nil }
    if let planned { return planned > 0 ? planned : nil }
    if let d = defaultSeconds, d > 0 { return d }
    return nil
  }
}
