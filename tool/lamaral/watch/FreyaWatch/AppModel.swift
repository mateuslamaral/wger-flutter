// App state: routine copy, event queue, the running session, HealthKit and WatchConnectivity glue.
// All decisions live in FreyaWatchCore (host-tested); this file persists, sends and plays haptics.
import Combine
import Foundation
import WatchKit
import WidgetKit

@MainActor
final class AppModel: ObservableObject {
  static let shared = AppModel()

  @Published private(set) var data = WatchData()
  @Published private(set) var queue = EventQueue() {
    didSet { if !demo, queue.entries.count != oldValue.entries.count { wc.reportQueue(queue.entries.count) } }
  }
  @Published private(set) var session: SessionState?
  /// Set page whose Ajustar screen is pushed (W-D13).
  @Published var adjustingIndex: Int?
  /// Bumped to pop the navigation back to Hoje (a start request on a rest day or without a copy).
  @Published private(set) var homeRequest = 0
  /// DEBUG screenshot switches (always false in normal runs).
  @Published var debugDim = false
  @Published var debugShowControls = false

  let L: Localizer = BundleLocalizer()
  let workout = WorkoutManager()
  let wc = Connectivity()
  let ids = UUIDv7Generator()
  private var files: FileStore?
  private var queueStore: QueueStore?
  private var restTask: Task<Void, Never>?
  private var forward: AnyCancellable?
  private var recovering = false

  /// DEBUG fixture mode (`-FreyaFixture`): no HealthKit, no WatchConnectivity, no notifications, nothing persisted.
  var demo = false
  var demoHeartRate: Double?
  var demoAverageHeartRate: Double?
  var demoHRDenied = false
  var demoNow: Date?

  enum File {
    static let copy = "copy.json", pending = "pending_copy.json", meta = "meta.json", session = "session.json"
  }

  init() {
    forward = workout.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("freya_watch", isDirectory: true)
    guard let f = try? FileStore(directory: dir) else { Log.error("store.open.failed"); return }
    files = f
    let qs = QueueStore(store: f)
    queueStore = qs
    queue = qs.queue
    data.copy = f.load(WatchCopy.self, from: File.copy)
    data.pendingCopy = f.load(WatchCopy.self, from: File.pending)
    data.meta = f.load(WatchMeta.self, from: File.meta) ?? WatchMeta()
    session = f.load(SessionState.self, from: File.session)
  }

  var now: Date { demoNow ?? Date() }

  // MARK: launch / foreground

  func launch() {
    #if DEBUG
    if applyDebugLaunchArguments() { return }
    #endif
    wc.onInbound = { [weak self] in self?.receive($0) }
    wc.onActivated = { [weak self] in self?.activated() }
    wc.activate()
    Task { await recoverWorkout() }
    writeSnapshot()
  }

  func becameActive() async {
    guard !demo else { return }
    // The copy is `complete`-protected: a launch while locked could not read it; retry once unlocked.
    if data.copy == nil, let f = files, f.exists(File.copy) { data.copy = f.load(WatchCopy.self, from: File.copy) }
    await workout.requestAuthorization()
    resendDue()
    writeSnapshot()
    reloadComplications()
  }

  /// At every launch (`system: false`) and from `handleActiveWorkoutRecovery()` (`system: true`) (R2-19).
  /// Decisions in FreyaWatchCore `Recovery.decide` (host-tested); this only drives HealthKit.
  func recoverWorkout(system: Bool = false) async {
    guard !demo else { return }
    if workout.hasSession { if system { apply(Recovery.decide(freya: session, hkRecovered: true, system: true, afterGrace: false)) }; return }
    var action = Recovery.decide(freya: session, hkRecovered: await workout.recover(), system: system, afterGrace: false)
    if action == .waitGrace {
      guard !recovering else { return }
      recovering = true
      defer { recovering = false }
      try? await Task.sleep(nanoseconds: UInt64(Recovery.grace * 1_000_000_000))
      if workout.hasSession { return }  // adopted by the system path meanwhile
      action = Recovery.decide(freya: session, hkRecovered: await workout.recover(), system: false, afterGrace: true)
      if case .restart = action, workout.hasSession { return }
    }
    apply(action)
  }

  private func apply(_ action: RecoveryAction) {
    switch action {
    case .resume:
      guard let s = session else { return }
      commit(Recovery.rebuilt(s))
      rescheduleRestIfRunning()
    case .keepForSummary:
      workout.end(at: session?.session.end ?? now)
      Log.code("hk.recovered.summary")
    case .endOrphan:
      workout.endDiscarding()
      Log.code("hk.orphan.ended")
    case .restart(let start):
      guard let s = session else { return }
      workout.start(at: start)
      commit(Recovery.rebuilt(s))
      rescheduleRestIfRunning()
      Log.code("hk.restarted")
    case .waitGrace, .nothing:
      break
    }
  }

  // MARK: Hoje

  var homeState: HomeState { Home.state(data, queue: queue, now: now) }

  /// `N/M treinos esta semana` on Hoje (same week rules as the complication, D6).
  var week: Week? { data.copy.map { Home.week($0, queue: queue, now: now) } }

  var syncLine: String? {
    Home.syncLine(pendingLogs: queue.pendingLogs, review: data.meta.review, lastAckAt: data.meta.lastAckAt, now: now,
                  tz: .current, L)
  }

  var staleFooter: String? {
    data.copy.flatMap { Home.staleFooter(updatedAt: $0.updatedAt, now: now, tz: .current, L) }
  }

  var hrDenied: Bool { demo ? demoHRDenied : (workout.sharingDenied || data.meta.hrMissing) }

  var heartRate: Double? { demo ? demoHeartRate : workout.heartRate }
  var averageHeartRate: Double? { demo ? demoAverageHeartRate : workout.averageHeartRate }

  func weekdayToday() -> String { Home.weekday(now, tz: .current, L) }

  // MARK: session actions

  func start(dayId: Int) {
    guard session == nil, let copy = data.copy,
          let started = try? SessionEngine.start(copy: copy, dayId: dayId, now: now, ids: ids.next) else { return }
    let (s, e) = started
    record(e, s)
    if !demo {
      data.meta.noteStart(s.session.start, tz: .current)
      persistMeta()
    }
    if !demo {
      workout.start(at: s.session.start)
      RestAlert.requestAuthorization()
    }
    writeSnapshot()
    reloadComplications()
  }

  /// Action button `FreyaStartWorkoutIntent`: today's session, or nothing when a session already runs (W-F7).
  func startFromIntent() { startToday() }

  /// `handle(_ workoutConfiguration:)` (phone `startWatchApp`), the Action button and the Hoje button.
  /// FreyaWatchCore `StartRequest.decide` (W-F7): a running session is a no-op; no training today → open on Hoje.
  func startToday() {
    switch StartRequest.decide(session: session, home: homeState) {
    case .bringForward: Log.code("start.request.running")
    case .start(let dayId): start(dayId: dayId)
    case .openHoje:
      homeRequest += 1
      Log.code("start.today.none")
    }
  }

  func log(_ values: SetValues) {
    guard var s = session else { return }
    let e = SessionEngine.log(&s, values: values, now: now, ids: ids.next)
    record(e, s)
    scheduleRest()
    play(RestAlertPlan.afterLog(s))
  }

  func skipRest() { mutate { SessionEngine.skipRest(&$0) }; cancelRest() }
  func addRest() { mutate { SessionEngine.addRest(&$0, now: now) }; scheduleRest() }
  func select(_ i: Int) { guard session?.index != i else { return }; mutate { SessionEngine.select(&$0, index: i) } }
  func skipExercise() { mutate { SessionEngine.skipExercise(&$0, now: now) }; cancelRest() }
  func startHold() { mutate { SessionEngine.startHold(&$0, now: now) } }

  /// Logs the running hold on its own page (Core finds it by key, even after a swipe away).
  func finishHold(at date: Date? = nil) {
    guard var s = session, let e = SessionEngine.finishHold(&s, now: date ?? now, ids: ids.next) else { return }
    record(e, s)
    scheduleRest()
    play(RestAlertPlan.afterLog(s))
  }

  func togglePause() {
    guard let s = session else { return }
    if s.isPaused {
      mutate { SessionEngine.unpause(&$0, now: now) }
      if !demo { workout.resume() }
      // A rest still running gets its end tap back; one that ran out during the pause stays silent.
      rescheduleRestIfRunning()
    } else {
      mutate { SessionEngine.pause(&$0, now: now) }
      if !demo { workout.pause() }
      cancelRest() // no taps while paused
    }
  }

  func lock() { if !demo { WKInterfaceDevice.current().enableWaterLock() } }
  func askEnd() { mutate { SessionEngine.askEnd(&$0) } }
  func backToWorkout() { mutate { SessionEngine.resume(&$0) } }

  /// `Encerrar` in `Encerrar agora?`.
  func endWorkout() {
    guard var s = session, s.phase != .ended else { return }
    let e = SessionEngine.end(&s, now: now)
    record(e, s)
    cancelRest()
    if !demo {
      workout.end(at: s.session.end ?? now)
      wc.nudge()
    }
    writeSnapshot()
    reloadComplications()
  }

  /// Summary: `Salvar no Saúde` / `Não salvar` (sets are kept either way, W-D12).
  func finish(saveToHealth: Bool) async {
    guard session?.phase == .ended else { return }
    if !demo {
      data.meta.hrMissing = !workout.sawHeartRate
      await workout.finish(save: saveToHealth, end: session?.session.end ?? now)
    }
    session = nil
    if !demo { files?.delete(File.session) }
    if data.applyPendingCopy() { persistCopy() }
    persistMeta()
    writeSnapshot()
    reloadComplications()
  }

  // MARK: rest alert

  /// The rest end this app already tapped for (the in-app tap and the backup never both tap).
  private(set) var restAlerted: Date?

  private func play(_ h: WatchHaptic) {
    guard !demo else { return }
    switch h {
    case .logged: WKInterfaceDevice.current().play(.success)
    case .restStart: WKInterfaceDevice.current().play(.start)
    case .restEnd: RestAlert.haptic()
    }
  }

  /// `willPresent` for the backup: decides how it shows and, when the system is to tap, claims the rest end so the
  /// in-app tap skips it.
  func presentRestBackup(endsAt: Date?) -> RestBackupPresentation {
    let active = WKApplication.shared().applicationState == .active
    let shown = RestAlertPlan.backup(appActive: active, alreadyTapped: endsAt != nil && restAlerted == endsAt)
    if shown == .banner, let endsAt { restAlerted = endsAt }
    return shown
  }

  /// After a pause or a relaunch: alert only for a rest still running (a rest that ran out meanwhile stays silent).
  private func rescheduleRestIfRunning() {
    if let s = session, RestAlertPlan.alertAfterResume(s, now: now) != nil { scheduleRest() } else { cancelRest() }
  }

  private func scheduleRest() {
    restTask?.cancel()
    guard let s = session, let end = RestAlertPlan.alertAt(s) else { cancelRest(); return }
    if !demo { RestAlert.schedule(endsAt: end, title: L.t("Descanso acabou")) }
    restTask = Task { [weak self] in
      try? await Task.sleep(nanoseconds: UInt64(max(0, end.timeIntervalSinceNow) * 1_000_000_000))
      guard !Task.isCancelled, let self, let s = self.session, RestAlertPlan.alertAt(s) == end,
            self.restAlerted != end else { return }
      self.restAlerted = end
      self.play(.restEnd)
      // With the audio background mode this tap also plays wrist down; the backup then stays for when the wrist
      // comes up (shown silently by willPresent, which sees restAlerted). On screen it is removed.
      if !self.demo, RestAlertPlan.removeBackupAfterTap(appActive: WKApplication.shared().applicationState == .active) {
        RestAlert.cancel()
      }
    }
  }

  private func cancelRest() {
    restTask?.cancel()
    restTask = nil
    if !demo { RestAlert.cancel() }
  }

  // MARK: inbound

  func receive(_ msg: Inbound) {
    var q = queue
    let ownerBefore = data.copy?.owner
    let effect = data.receive(msg, queue: &q, sessionRunning: session != nil)
    var wiped = false
    if let qs = queueStore {
      do { try qs.mutate { $0 = q } } catch { Log.error("queue.write.failed") }
      queue = qs.queue
    } else {
      queue = q
    }
    switch effect {
    case .ignored: Log.code("wc.copy.stale")
    case .copyApplied: persistCopy(); Log.code("wc.copy.applied")
    case .copyDeferred: persistCopy(); Log.code("wc.copy.deferred")
    case .acksApplied(let n): Log.count("wc.acks", n)
    case .wiped(let plan):
      Log.code("wc.wipe")
      // The old account's sets must not reach the next account: drop WatchConnectivity's pending transfers too.
      if plan.deleteQueue, !demo { wc.cancelOutstanding() }
      if plan.endSessionDiscarding, session != nil {
        if !demo { workout.endDiscarding() }
        cancelRest()
        session = nil
        files?.delete(File.session)
      }
      persistCopy()
      wiped = true
    }
    persistMeta()
    writeSnapshot()
    // A wipe removes the snapshot: reload so the face drops the old account's day names now (privacy over budget).
    // A copy of another account replaces the face's day names now (privacy over budget), like a wipe.
    if wiped || (effect == .copyApplied && ownerBefore != nil && data.copy?.owner != ownerBefore) { reloadComplications() }
  }

  /// After WCSession activation: re-transfer every queued event WatchConnectivity does not hold (events created
  /// before activation were only queued), then the 24 h resends.
  private func activated() {
    guard !demo else { return }
    wc.reportQueue(queue.entries.count)
    let outstanding = wc.outstandingEventJSON()
    let missing = queue.notOutstanding(outstanding)
    missing.forEach { wc.send($0.json) }
    if !missing.isEmpty { Log.count("queue.retransferred", missing.count) }
    resendDue(skipping: outstanding.union(missing.map(\.json)))
  }

  private func resendDue(skipping: Set<String>? = nil) {
    guard !demo, let qs = queueStore else { return }
    let skip = skipping ?? wc.outstandingEventJSON()
    let due = ((try? qs.dueForResend()) ?? []).filter { !skip.contains($0.json) }
    queue = qs.queue
    due.forEach { wc.send($0.json) }
    if !due.isEmpty { Log.count("queue.resent", due.count) }
  }

  // MARK: persistence

  private func mutate(_ body: (inout SessionState) -> Void) {
    guard var s = session else { return }
    body(&s)
    commit(s)
  }

  private func commit(_ s: SessionState) {
    session = s
    guard !demo else { return }
    do { try files?.save(s, to: File.session, protection: .untilFirstUnlock) } catch { Log.error("session.write.failed") }
  }

  /// Enqueue (persist) first, send always, then save the state (SessionEngine.record, host-tested).
  private func record(_ e: WatchEvent, _ s: SessionState) {
    if demo {
      _ = try? queue.enqueue(e, ownerName: data.copy?.ownerName, now: now)
      session = s
      return
    }
    let failures = SessionEngine.record(e, state: s, enqueue: { ev in
      guard let qs = self.queueStore else {
        _ = try? self.queue.enqueue(ev, ownerName: self.data.copy?.ownerName, now: self.now)
        throw CocoaError(.fileNoSuchFile)
      }
      defer { self.queue = qs.queue }
      return try qs.enqueue(ev, ownerName: self.data.copy?.ownerName).json
    }, send: { self.wc.send($0) }, save: { st in
      self.session = st
      guard let f = self.files else { throw CocoaError(.fileNoSuchFile) }
      try f.save(st, to: File.session, protection: .untilFirstUnlock)
    })
    for f in failures {
      switch f {
      case "queue.write.failed": Log.error("queue.write.failed")
      case "event.encode.failed": Log.error("event.encode.failed")
      default: Log.error("session.write.failed")
      }
    }
  }

  private func persistCopy() {
    guard !demo, let f = files else { return }
    do {
      if let c = data.copy { try f.save(c, to: File.copy, protection: .complete) } else { f.delete(File.copy) }
      if let p = data.pendingCopy { try f.save(p, to: File.pending, protection: .complete) } else { f.delete(File.pending) }
    } catch {
      Log.error("copy.write.failed")
    }
  }

  private func persistMeta() {
    guard !demo else { return }
    do { try files?.save(data.meta, to: File.meta, protection: .untilFirstUnlock) } catch { Log.error("meta.write.failed") }
  }

  /// Weight-free complication snapshot in the watch-only App Group (read by the stage-2 widget extension).
  func writeSnapshot() {
    guard !demo,
          let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: ComplicationSnapshot.appGroup),
          let store = try? FileStore(directory: url.appendingPathComponent("freya_watch", isDirectory: true)) else { return }
    guard let copy = data.copy else {
      // Only a wipe (no copy file) removes the snapshot; an unreadable (locked) copy leaves it in place.
      if !(files?.exists(File.copy) ?? false) { store.delete(ComplicationSnapshot.fileName) }
      return
    }
    let snap = ComplicationSnapshot.make(copy: copy, queue: queue, running: session, usualHour: data.meta.usualHour)
    do { try store.write(try snap.data(), to: ComplicationSnapshot.fileName, protection: .untilFirstUnlock) } catch {
      Log.error("snapshot.write.failed")
    }
  }

  /// Complication reloads: app foreground, session start and end only (plus a wipe); budgeted in the background.
  private func reloadComplications() {
    guard !demo else { return }
    WidgetCenter.shared.reloadTimelines(ofKind: ComplicationTimeline.kind)
  }

  #if DEBUG
  /// Used by previews and the DEBUG fixture launch: replace the in-memory state.
  func setDemo(data: WatchData, queue: EventQueue, session: SessionState?) {
    demo = true
    restTask?.cancel()
    self.data = data
    self.queue = queue
    self.session = session
  }
  #endif
}
