// App state: routine copy, event queue, the running session, HealthKit and WatchConnectivity glue.
// All decisions live in FreyaWatchCore (host-tested); this file persists, sends and plays haptics.
import Combine
import Foundation
import WatchKit

@MainActor
final class AppModel: ObservableObject {
  static let shared = AppModel()

  @Published private(set) var data = WatchData()
  @Published private(set) var queue = EventQueue()
  @Published private(set) var session: SessionState?
  /// Set page whose Ajustar screen is pushed (W-D13).
  @Published var adjustingIndex: Int?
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
    wc.onActivated = { [weak self] in self?.resendDue() }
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
  }

  /// At every launch and from `handleActiveWorkoutRecovery()` (R2-19).
  func recoverWorkout() async {
    guard !demo, !recovering else { return }
    if workout.isRunning { return }
    recovering = true
    defer { recovering = false }
    let recovered = await workout.recover()
    guard var s = session, s.phase != .ended else {
      if recovered { workout.endDiscarding(); Log.code("hk.orphan.ended") }
      return
    }
    if !recovered { workout.start(at: now) }
    s.recovered = true
    commit(s)
    scheduleRest()
  }

  // MARK: Hoje

  var homeState: HomeState { Home.state(data, queue: queue) }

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
    commit(s)
    emit(e)
    if !demo {
      workout.start(at: s.session.start)
      RestAlert.requestAuthorization()
    }
    writeSnapshot()
  }

  /// `handle(_ workoutConfiguration:)` (phone `startWatchApp`) and the Hoje button.
  func startToday() {
    guard session == nil, case .training(let d) = homeState else { return }
    start(dayId: d.dayId)
  }

  func log(_ values: SetValues) {
    guard var s = session else { return }
    let e = SessionEngine.log(&s, values: values, now: now, ids: ids.next)
    commit(s)
    emit(e)
    if !demo { WKInterfaceDevice.current().play(.success) }
    scheduleRest()
  }

  func skipRest() { mutate { SessionEngine.skipRest(&$0) }; cancelRest() }
  func addRest() { mutate { SessionEngine.addRest(&$0, now: now) }; scheduleRest() }
  func select(_ i: Int) { guard session?.index != i else { return }; mutate { SessionEngine.select(&$0, index: i) } }
  func skipExercise() { mutate { SessionEngine.skipExercise(&$0, now: now) }; cancelRest() }
  func startHold() { mutate { SessionEngine.startHold(&$0, now: now) } }

  func finishHold(at date: Date? = nil) {
    guard var s = session, let e = SessionEngine.finishHold(&s, now: date ?? now, ids: ids.next) else { return }
    commit(s)
    emit(e)
    if !demo { WKInterfaceDevice.current().play(.success) }
    scheduleRest()
  }

  func togglePause() {
    guard let s = session else { return }
    if s.isPaused {
      mutate { SessionEngine.unpause(&$0, now: now) }
      if !demo { workout.resume() }
    } else {
      mutate { SessionEngine.pause(&$0, now: now) }
      if !demo { workout.pause() }
    }
  }

  func lock() { if !demo { WKInterfaceDevice.current().enableWaterLock() } }
  func askEnd() { mutate { SessionEngine.askEnd(&$0) } }
  func backToWorkout() { mutate { SessionEngine.resume(&$0) } }

  /// `Encerrar` in `Encerrar agora?`.
  func endWorkout() {
    guard var s = session, s.phase != .ended else { return }
    let e = SessionEngine.end(&s, now: now)
    commit(s)
    emit(e)
    cancelRest()
    if !demo {
      workout.end(at: s.session.end ?? now)
      wc.nudge()
    }
    writeSnapshot()
  }

  /// Summary: `Salvar no Saúde` / `Não salvar` (sets are kept either way, W-D12).
  func finish(saveToHealth: Bool) async {
    guard session?.phase == .ended else { return }
    if !demo {
      data.meta.hrMissing = !workout.sawHeartRate
      await workout.finish(save: saveToHealth)
    }
    session = nil
    if !demo { files?.delete(File.session) }
    if data.applyPendingCopy() { persistCopy() }
    persistMeta()
    writeSnapshot()
  }

  // MARK: rest alert

  private func scheduleRest() {
    restTask?.cancel()
    guard let r = session?.rest else { cancelRest(); return }
    if !demo { RestAlert.schedule(endsAt: r.endsAt, title: L.t("Descanso acabou")) }
    let end = r.endsAt
    restTask = Task { [weak self] in
      try? await Task.sleep(nanoseconds: UInt64(max(0, end.timeIntervalSinceNow) * 1_000_000_000))
      guard !Task.isCancelled, let self, self.session?.rest?.endsAt == end else { return }
      if !self.demo { RestAlert.haptic() }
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
    let effect = data.receive(msg, queue: &q, sessionRunning: session != nil)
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
      if plan.endSessionDiscarding, session != nil {
        if !demo { workout.endDiscarding() }
        cancelRest()
        session = nil
        files?.delete(File.session)
      }
      persistCopy()
    }
    persistMeta()
    writeSnapshot()
  }

  private func resendDue() {
    guard !demo, let qs = queueStore else { return }
    let due = (try? qs.dueForResend()) ?? []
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

  private func emit(_ e: WatchEvent) {
    guard let qs = queueStore, !demo else {
      if demo { _ = try? queue.enqueue(e, ownerName: data.copy?.ownerName, now: now) }
      return
    }
    do {
      let entry = try qs.enqueue(e, ownerName: data.copy?.ownerName)
      queue = qs.queue
      wc.send(entry.json)
    } catch {
      Log.error("queue.write.failed")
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
    let snap = ComplicationSnapshot.make(copy: copy, queue: queue, running: session)
    do { try store.write(try snap.data(), to: ComplicationSnapshot.fileName, protection: .untilFirstUnlock) } catch {
      Log.error("snapshot.write.failed")
    }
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
