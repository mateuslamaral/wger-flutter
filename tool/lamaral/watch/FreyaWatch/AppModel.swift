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
    didSet { if !demo, queue.entries.count != oldValue.entries.count { reportUnsent() } }
  }
  @Published private(set) var session: SessionState?
  /// Follow mode (step 4): the phone's workout this watch follows, its waiting commands and what outlives them.
  @Published private(set) var follow = FollowData()
  /// The phone's `live` from the application context (Hoje's Acompanhar, a led start's first `live`).
  @Published private(set) var contextLive: LinkLive?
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
  /// One follow save or discard at a time (with `FollowPhase.ending`: never a second save).
  private var followSaving = false
  /// The watch's own workout is being saved to Health (one save at a time).
  private var ownSaving = false
  private var followTimer: Task<Void, Never>?

  /// DEBUG fixture mode (`-FreyaFixture`): no HealthKit, no WatchConnectivity, no notifications, nothing persisted.
  var demo = false
  var demoHeartRate: Double?
  var demoAverageHeartRate: Double?
  var demoHRDenied = false
  var demoNow: Date?

  enum File {
    static let copy = "copy.json", pending = "pending_copy.json", meta = "meta.json", session = "session.json"
    static let follow = FollowData.fileName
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
    follow = f.load(FollowData.self, from: File.follow) ?? FollowData()
    follow.upgradeStopped()  // an earlier build's summary question: saved at the tap (persisted at the next change)
  }

  var now: Date { demoNow ?? Date() }

  // MARK: launch / foreground

  func launch() {
    #if DEBUG
    if applyDebugLaunchArguments() { return }
    #endif
    wc.onInbound = { [weak self] in self?.receive($0) }
    wc.onActivated = { [weak self] in self?.activated() }
    wc.onLink = { [weak self] in self?.receiveLink($0) }
    wc.onCommandTransferred = { [weak self] json, ok in self?.commandTransferred(json, ok: ok) }
    wc.onLinkAck = { [weak self] a in self?.linkAcked(a) }
    wc.onReachability = { [weak self] r in self?.reachabilityChanged(r) }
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
    followTick()
    writeSnapshot()
    reloadComplications()
  }

  /// At every launch (`system: false`) and from `handleActiveWorkoutRecovery()` (`system: true`) (R2-19).
  /// Decisions in FreyaWatchCore `Recovery.decide` (host-tested); this only drives HealthKit.
  func recoverWorkout(system: Bool = false) async {
    guard !demo else { return }
    if session == nil, follow.current != nil || follow.waitingSince != nil {
      await recoverFollow(system: system)
      return
    }
    // An own workout found ended (the app stopped before its save finished) is saved now, or asks: never a summary
    // waiting for an answer it no longer offers.
    defer { saveOwn() }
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
    guard session == nil, !follow.isFollowing, let copy = data.copy,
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
    switch StartRequest.decide(session: session, home: homeState, following: follow.isFollowing) {
    case .bringForward: Log.code("start.request.running")
    case .start(let dayId): start(dayId: dayId)
    case .openHoje:
      homeRequest += 1
      Log.code("start.today.none")
    }
  }

  func log(_ values: SetValues) {
    if isFollowShown { return followLog(values) }
    guard var s = session else { return }
    let e = SessionEngine.log(&s, values: values, now: now, ids: ids.next)
    record(e, s)
    scheduleRest()
    play(RestAlertPlan.afterLog(s))
  }

  func skipRest() {
    if isFollowShown { return followRest(.skipRest) }
    mutate { SessionEngine.skipRest(&$0) }; cancelRest()
  }
  func addRest() {
    if isFollowShown { return followRest(.addRest) }
    mutate { SessionEngine.addRest(&$0, now: now) }; scheduleRest()
  }
  func select(_ i: Int) {
    if isFollowShown { return followSelect(i) }
    guard session?.index != i else { return }; mutate { SessionEngine.select(&$0, index: i) }
  }
  func skipExercise() {
    if isFollowShown {
      guard var v = follow.current?.view else { return }
      SessionEngine.skipExercise(&v, now: now)
      return followSelect(v.index, force: true)
    }
    mutate { SessionEngine.skipExercise(&$0, now: now) }; cancelRest()
  }
  func startHold() {
    if isFollowShown { return mutateFollowView { SessionEngine.startHold(&$0, now: self.now) } }
    mutate { SessionEngine.startHold(&$0, now: now) }
  }

  /// Logs the running hold on its own page (Core finds it by key, even after a swipe away).
  func finishHold(at date: Date? = nil) {
    if isFollowShown {
      // The held time, computed as a watch-alone hold would; then logged as a command.
      guard var v = follow.current?.view, let e = SessionEngine.finishHold(&v, now: date ?? now, ids: ids.next),
            let l = e.log else { return }
      followSelect(v.pages.firstIndex { $0.key == l.pageKey } ?? v.index)
      return followLog(SetValues(reps: l.repetitions, weight: l.weight, rir: l.rir))
    }
    guard var s = session, let e = SessionEngine.finishHold(&s, now: date ?? now, ids: ids.next) else { return }
    record(e, s)
    scheduleRest()
    play(RestAlertPlan.afterLog(s))
  }

  func togglePause() {
    if isFollowShown {
      // Pause stays on the watch: HealthKit only, no command (gym mode has no pause).
      guard let v = follow.current?.view else { return }
      if v.isPaused {
        mutateFollowView { SessionEngine.unpause(&$0, now: self.now) }
        if !demo { workout.resume() }
      } else {
        mutateFollowView { SessionEngine.pause(&$0, now: self.now) }
        if !demo { workout.pause() }
      }
      return
    }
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
  func askEnd() {
    if isFollowShown {
      // "Encerrar o treino?" only while sets are left; with none left Encerrar ends at once.
      guard follow.encerrarAsks else { return followEncerrar() }
      return mutateFollowView { SessionEngine.askEnd(&$0) }
    }
    mutate { SessionEngine.askEnd(&$0) }
  }
  func backToWorkout() {
    if isFollowShown { return mutateFollowView { SessionEngine.resume(&$0) } }
    mutate { SessionEngine.resume(&$0) }
  }

  /// `Encerrar` in `Encerrar o treino?`.
  func endWorkout() {
    if isFollowShown { return followEncerrar() }
    guard var s = session, s.phase != .ended else { return }
    let e = SessionEngine.end(&s, now: now)
    endOwn(e, s)
  }

  /// The watch's own workout ended (its Encerrar, or the phone's in step 5): recorded, then saved to Health at once,
  /// ending at the tap (Mateus, Dec 31: Encerrar ends the workout, no question after it). The summary shows "Salvando
  /// no Saúde…" until it is saved.
  private func endOwn(_ e: WatchEvent, _ s: SessionState) {
    record(e, s)
    cancelRest()
    if !demo {
      workout.end(at: s.session.end ?? now)
      wc.nudge()
    }
    writeSnapshot()
    reloadComplications()
    saveOwn()
  }

  /// Saves the ended own workout once. A failed save keeps it and asks ("O Saúde não salvou o treino"); without
  /// Health permission it is discarded and said once ("Sem permissão do Saúde"). Sets are kept either way (W-D12).
  /// As follow mode's end: the save's start is on disk before HealthKit is asked, and the route (`OwnHealth.route`)
  /// decides: the session is finished; without one (the app stopped after Encerrar) it saves from the recorded start,
  /// or only closes when a save had started, never saving twice.
  private func saveOwn() {
    // Never while recovery still waits for HealthKit's session: it runs this once it has decided.
    guard !demo, !ownSaving, !recovering, let s = session, s.phase == .ended, s.healthSaveFailed != true else {
      return
    }
    let route = OwnHealth.route(s, hasSession: workout.hasSession, recovering: recovering)
    if route == .wait { return }
    if route == .clear { return closeOwn() }
    ownSaving = true
    mutate { $0.healthSaveStarted = true }
    let end = s.session.end ?? now
    Task {
      data.meta.hrMissing = !workout.sawHeartRate
      let ok: Bool
      if route == .healthKit {
        ok = await workout.finishReporting(save: true, end: end)
      } else {
        ok = await workout.saveWithoutSession(start: s.session.start, end: end)
      }
      ownSaving = false
      if ok { return closeOwn() }
      if workout.sharingDenied {
        workout.endDiscarding()
        follow.healthDeniedNotice = true
        persistFollow()
        return closeOwn()
      }
      mutate {
        $0.healthSaveFailed = true
        $0.healthSaveStarted = nil  // not saved: Tentar de novo saves again
      }
      tapIfHealthQuestion()
    }
  }

  /// "O Saúde não salvou o treino" of the watch's own workout: Tentar de novo saves again, Não salvar discards.
  private func answerOwnHealthFailed(retry: Bool) {
    guard !ownSaving, session?.healthSaveFailed == true else { return }
    if retry {
      mutate { $0.healthSaveFailed = nil }
      return saveOwn()
    }
    Task { await finish(saveToHealth: false) }
  }

  /// Ends the own workout's Health session ([saveToHealth] false: discarded) and closes it (sets kept, W-D12).
  private func finish(saveToHealth: Bool) async {
    if isFollowShown { return }
    guard session?.phase == .ended else { return }
    if !demo {
      data.meta.hrMissing = !workout.sawHeartRate
      await workout.finish(save: saveToHealth, end: session?.session.end ?? now)
    }
    closeOwn()
  }

  /// The ended own workout leaves: Hoje again.
  private func closeOwn() {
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

  /// "O Saúde não salvou o treino" just appeared: a tap on the wrist, so it isn't missed.
  private func tapIfHealthQuestion() {
    guard !demo, followHealthFailed || ownHealthFailed else { return }
    WKInterfaceDevice.current().play(.failure)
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
    let effect = data.receive(msg, queue: &q, sessionRunning: session != nil, waitingCommands: follow.unsentCount)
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
      if plan.deleteQueue, !demo { wc.cancelOutstanding(); wc.cancelOutstandingCommands() }
      // Follow mode: a full wipe discards the followed workout and its waiting commands; one that isn't full (an
      // expired login) stops following, keeps them and saves the workout if a set was logged in it.
      runFollowEnd(follow.wipe(plan, now: now))
      contextLive = nil
      persistFollow()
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
    reportUnsent()
    resendFollowDue()
    if let l = contextLiveFromStore() { contextLive = l }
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

  // MARK: follow mode (step 4, tool/lamaral/watch/FOLLOW-PLAN.md revision 4)
  // Decisions live in FreyaWatchCore `FollowData` (host-tested); this drives HealthKit, WatchConnectivity, taps and
  // the rest alert. `follow.json` is written before every send. Nothing here builds a WatchEvent or touches the queue.

  /// The phone's workout is on screen (no workout of the watch's own runs).
  var isFollowShown: Bool { session == nil && follow.current != nil }

  /// What the session screens show: the watch's own workout, else the followed one (its summary after Encerrar).
  var shown: SessionState? {
    if let s = session { return s }
    guard let f = follow.current else { return nil }
    var v = f.view
    switch f.phase {
    case .stopped(let at), .ending(_, let at):
      v.phase = .ended
      v.session.end = at
    case .following, .dropped:
      break
    }
    return v
  }


  /// Registrar shows: always for the watch's own workout; in follow mode only while the phone shows a set.
  var canLog: Bool { session != nil || follow.canLog }

  var followWaitScreen: FollowWaitScreen? { session == nil ? follow.waitScreen(now: now) : nil }

  /// Hoje's "Treino no iPhone · Acompanhar".
  var acompanharOffer: Bool {
    follow.acompanharOffer(contextLive, copyOwner: data.copy?.owner, now: now, sessionRunning: session != nil)
  }

  /// Queued events plus follow mode's waiting commands, for `Desligar relógio`.
  func reportUnsent() { wc.reportQueue(queue.entries.count + follow.unsentCount) }

  private func persistFollow() {
    guard !demo else { return }
    do { try files?.save(follow, to: File.follow, protection: .untilFirstUnlock) } catch { Log.error("follow.write.failed") }
    reportUnsent()
  }

  private func contextLiveFromStore() -> LinkLive? {
    guard !demo, let s = wc.receivedContext["freya_live"] as? String,
          case .live(let l)? = try? LinkMessage.parse(s) else { return nil }
    return l
  }

  private static let statusJSON = (try? LinkMessage.status.json()) ?? ""

  /// `handle(_ workoutConfiguration:)` with the led marker (gym mode's start, `locationType = .unknown`).
  func ledStart(waited: Bool = false) {
    guard !demo else { return }
    if session != nil { Log.code("start.led.own"); return }  // the watch's own workout stays
    switch follow.ledStart(now: now, waited: waited) {
    case .startHealthKit(let askStatus):
      workout.startWaiting(at: now)
      RestAlert.requestAuthorization()
      persistFollow()
      if let l = contextLiveFromStore() ?? contextLive { _ = receiveLink(.live(l)) }
      if askStatus {
        // It waited behind a save or the summary: the phone's `live`s may be too old to start from.
        wc.sendLink(Self.statusJSON) { [weak self] reply in
          guard let self, let r = reply, let m = try? LinkMessage.parse(r) else { return }
          _ = self.receiveLink(m)
        }
      }
      followTick()
    case .bringForward:
      Log.code("start.led.following")
    case .waitTurn:
      persistFollow()
      Log.code("start.led.wait")
    }
  }

  /// "Só no relógio" (only by a tap): the running HealthKit session becomes today's Watch-alone workout.
  func trainAlone() {
    follow.stopWaiting()
    persistFollow()
    startToday()
    if session == nil {
      // No training today: nothing to start.
      workout.endDiscarding()
      homeRequest += 1
    }
  }

  /// "Voltar" on the waiting screen, or its 3 min limit: the session ends unsaved (nothing was recorded).
  func stopWaitingForPhone() {
    follow.stopWaiting()
    persistFollow()
    workout.endDiscarding()
    followTimer?.cancel()
    homeRequest += 1
  }

  /// Hoje's Acompanhar: asks the phone first, so it follows a fresh `live`, else the context's.
  func acompanhar() {
    guard let fallback = contextLive else { return }
    wc.sendLink(Self.statusJSON) { [weak self] reply in
      guard let self else { return }
      var l = fallback
      if let r = reply, case .live(let fresh)? = try? LinkMessage.parse(r), fresh.sentAt > fallback.sentAt { l = fresh }
      let e = self.follow.acompanhar(l, copy: self.data.copy, now: self.now)
      self.persistFollow()
      self.applyLiveEffect(e)
    }
  }

  /// A v2 message from the phone (message, reply, context or userInfo). Returns the reply for a message.
  func receiveLink(_ m: LinkMessage) -> String? {
    guard !demo else { return nil }
    switch m {
    case .live(let l):
      if l.owner == data.copy?.owner, l.sentAt > (contextLive?.sentAt ?? 0) { contextLive = l }
      // The watch's own workout runs: answer with it, the phone stops ("Treino em andamento no relógio").
      if let own = session { return ownLive(own) }
      // A switch that waits behind an unsaved old part: `idle`, so the phone doesn't count the watch busy and stop.
      let waits = follow.switchWaits(l)
      let e = follow.receive(l, copy: data.copy, now: now)
      persistFollow()
      applyLiveEffect(e)
      if waits { return try? LinkMessage.idle(unsent: min(100_000, queue.entries.count + follow.unsentCount)).json() }
      return followReply()
    case .end(let e):
      if session != nil { return nil }  // never touches the watch's own workout
      runFollowEnd(follow.end(e, now: now))
      persistFollow()
      return nil
    case .status:
      if let own = session { return ownLive(own) }
      return followReply()
    case .cmd(let c):
      // Step 5: the phone follows the watch's own workout. Without one, nothing to apply: the usual answer.
      guard let own = session else { return followReply() }
      applyLed(c, own)
      return session.flatMap(ownLive)
    case .idle:
      return nil
    }
  }

  /// A phone command on the watch's own workout (Core `LedCommands`, host-tested), then what the watch's own button
  /// does after it: the event recorded, the rest alert, HealthKit's pause, the save at once.
  private func applyLed(_ c: LinkCommand, _ own: SessionState) {
    var s = own
    switch LedCommands.apply(c, to: &s, now: now, ids: ids.next) {
    case .logged(let e):
      record(e, s)
      scheduleRest()
      play(RestAlertPlan.afterLog(s))
    case .rest:
      commit(s)
      if s.rest == nil { cancelRest() } else { scheduleRest() }
    case .paused(let p):
      commit(s)
      if p {
        workout.pause()
        cancelRest()
      } else {
        workout.resume()
        rescheduleRestIfRunning()
      }
    case .ended(let e):
      endOwn(e, s)
    case .answered:
      if s != own { commit(s) }  // the seq of a command that changed nothing (already paused, already ended)
    }
  }

  private func applyLiveEffect(_ e: LiveEffect) {
    switch e {
    case .began(let start):
      workout.start(at: start)  // the running led-start session gets its start; Acompanhar starts one
      scheduleFollowRest()
      followTick()
    case .switched(let saveOld, let oldStart, let oldEnd, let start):
      cancelRest()
      persistFollow()  // the part being saved is on disk before HealthKit finishes it
      followSaving = true  // one save at a time: no end runs while the old part is saved
      Task {
        let ok = await workout.finishReporting(save: saveOld, end: oldEnd)
        followSaving = false
        if ok {
          follow.partSaved()
          persistFollow()
          workout.start(at: start)
          scheduleFollowRest()
        } else {
          // Kept and asked, like a failed end; discarded alone only without Health permission.
          let e = follow.partSaveFailed(start: oldStart, endedAt: oldEnd, nextStart: start,
                                        denied: workout.sharingDenied)
          persistFollow()
          tapIfHealthQuestion()
          await runPart(e)
        }
      }
    case .accepted(let tap, _):
      if let tap { play(tap) }
      scheduleFollowRest()
      // The phone now takes an edit of the set an edit waited for: it goes.
      if let key = follow.current?.setKey, let json = (try? follow.sendWaiting(now: now)) ?? nil {
        persistFollow()
        sendDraft(json, key: key)
      }
    case .behind(let resend):
      resend.forEach { p in wc.sendLink(p.json) { [weak self] in self?.followReplied($0) } }
    case .stale, .ignored:
      break
    }
  }

  /// The answer to the phone: this follow's `live` (the phone shows "Relógio acompanhando"), else `idle`.
  private func followReply() -> String? {
    guard let f = follow.current, f.isActive else {
      return try? LinkMessage.idle(unsent: min(100_000, queue.entries.count + follow.unsentCount)).json()
    }
    let v = f.view
    let rest = v.rest.map { LinkRest(endsAt: RestClock.millis($0.endsAt), total: min(3600, max(0, $0.total))) }
    let l = LinkLive(owner: f.owner, sessionId: f.sessionId, routineId: f.routineId, dayId: f.dayId,
                     iteration: f.iteration, setKey: f.setKey, draft: nil, canLog: follow.canLog, rest: rest,
                     paused: v.isPaused, phase: .active, done: Array(v.logs.keys.sorted().prefix(500)),
                     lastSeq: min(1_000_000, f.highestSent), unsent: min(100_000, follow.unsentCount),
                     workoutStart: RestClock.millis(f.workoutStart), sentAt: RestClock.millis(now), exercise: nil)
    return try? LinkMessage.live(l).json()
  }

  /// The watch's own workout as a `live`: an older phone stops sending its own, step 5's follows it.
  private func ownLive(_ s: SessionState) -> String? {
    try? LinkMessage.live(LedCommands.live(s, unsent: queue.entries.count + follow.unsentCount, now: now)).json()
  }

  /// This session's seqs WatchConnectivity still holds (a seq in flight is never used again).
  private func outstandingSeqs() -> [Int] {
    guard let sid = follow.current?.sessionId else { return [] }
    return wc.outstandingCommandJSON().compactMap { j in
      guard case .cmd(let c)? = try? LinkMessage.parse(j), c.sessionId == sid else { return nil }
      return c.seq
    }
  }

  private func followLog(_ values: SetValues) {
    guard let (json, tap) = (try? follow.log(values, now: now, outstanding: outstandingSeqs())) ?? nil else { return }
    persistFollow()  // before the send
    sendFollowCommand(json)
    play(tap)
    scheduleFollowRest()
  }

  private func followRest(_ op: LinkOp) {
    guard let json = (try? follow.restCommand(op, now: now, outstanding: outstandingSeqs())) ?? nil else { return }
    persistFollow()
    sendFollowCommand(json)
    scheduleFollowRest()
  }

  /// A swipe: shown at once; sent by message only while reachable, never queued and without a seq.
  private func followSelect(_ i: Int, force: Bool = false) {
    guard force || follow.current?.view.index != i else { return }
    let json = (try? follow.select(index: i, now: now, reachable: wc.reachable)) ?? nil
    persistFollow()
    if let json {
      wc.sendLink(json) { [weak self] reply in
        guard let self else { return }
        if reply == nil { self.follow.sendFailed(); self.persistFollow() }  // asked again with `status`
        self.followReplied(reply)
      }
    }
  }

  // MARK: same set, same values (part 2)

  /// The newest edit waiting for the throttle, and when the last one went.
  private var editWaiting: SetValues?
  private var lastEditSent: Date?
  /// At most a few edits a second while the Crown turns; the last one always goes.
  private static let editInterval: TimeInterval = 0.3

  /// The phone's version of the shown set (Ajustar reloads its values when it changes: a phone change wins).
  var followPhoneVersion: String? {
    guard let d = follow.current?.draft else { return nil }
    return "\(d.epoch ?? "")/\(d.key ?? "")/\(d.rev)/\(d.open)"
  }

  /// Ajustar opened while following: when the phone takes no edit of that set (an overview, a rest, another set),
  /// it is asked to go there (`select`, even when the watch already shows the set), so an edit made here reaches it.
  func followAdjustOpened(_ i: Int) {
    guard isFollowShown, follow.phoneTakesNoEdit(index: i) else { return }
    followSelect(i, force: true)
  }

  /// An Ajustar edit while following: shown at once, sent to the phone throttled.
  func followEdit(_ values: SetValues) {
    guard isFollowShown else { return }
    editWaiting = values
    let wait = lastEditSent.map { Self.editInterval - now.timeIntervalSince($0) } ?? 0
    if wait <= 0 { return sendEdit() }
    DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.sendEdit() }
  }

  private func sendEdit() {
    guard let v = editWaiting else { return }
    editWaiting = nil
    lastEditSent = now
    guard let key = follow.current?.setKey else { return }
    let json = (try? follow.edit(v, now: now)) ?? nil
    persistFollow()  // a waiting edit too (no draft for the set): kept here until the phone takes one
    if let json { sendDraft(json, key: key) }
  }

  private func sendDraft(_ json: String, key: String) {
    wc.sendLink(json) { [weak self] reply in
      guard let self else { return }
      guard let r = reply, let m = try? LinkMessage.parse(r) else {
        self.follow.editUnanswered(key: key)
        self.persistFollow()
        return
      }
      _ = self.receiveLink(m)
    }
  }

  /// Reachable again, or something didn't reach the phone: ask `status`; then an unanswered edit goes once more.
  private func askStatusIfOwed() {
    guard follow.reachableAgain() else { return }
    persistFollow()
    wc.sendLink(Self.statusJSON) { [weak self] reply in
      guard let self, let r = reply, let m = try? LinkMessage.parse(r) else { return }
      _ = self.receiveLink(m)
      if let again = (try? self.follow.resendEdit()) ?? nil {
        self.persistFollow()
        self.wc.sendLink(again) { [weak self] in self?.followReplied($0) }
      }
    }
  }

  private func mutateFollowView(_ body: (inout SessionState) -> Void) {
    guard var c = follow.current else { return }
    body(&c.view)
    follow.current = c
    follow.use(now: now)
    persistFollow()
  }

  /// Both channels: the queued copy (it survives the link being down) and the message (now, when reachable).
  private func sendFollowCommand(_ json: String) {
    wc.transferCommand(json)
    wc.sendLink(json) { [weak self] in self?.followReplied($0) }
  }

  /// The phone's answer to a command or a resend: its `live` (or `end`); nothing back means the link is down.
  private func followReplied(_ reply: String?) {
    guard let r = reply, let m = try? LinkMessage.parse(r) else {
      follow.dropped()
      persistFollow()
      return
    }
    _ = receiveLink(m)
  }

  /// Encerrar while following: one plan (`FollowData.encerrar`). It ends the workout on both: the watch saves its
  /// Health workout at once, ending at the tap (no choice after it); the phone gets `end` after every waiting set.
  private func followEncerrar() {
    guard let plan = (try? follow.encerrar(now: now, outstanding: outstandingSeqs())) ?? nil else { return }
    cancelRest()
    persistFollow()  // before the send and the save
    if let json = plan.json { sendFollowCommand(json) }
    if plan.stopWatch { runFollowEnd(.finish(save: true, endedAt: plan.endedAt)) }
  }

  /// "O Saúde não salvou o treino": the end's question, or a switch's old part.
  var followHealthFailed: Bool { session == nil && (follow.heldPart != nil || follow.current?.saveFailed == true) }
  /// The same question for the watch's own workout.
  var ownHealthFailed: Bool { session?.healthSaveFailed == true }
  var followHealthDenied: Bool { session == nil && follow.healthDeniedNotice }

  /// Tentar de novo (`retry`) or Não salvar on "O Saúde não salvou o treino".
  func answerHealthFailed(retry: Bool) {
    if ownHealthFailed { return answerOwnHealthFailed(retry: retry) }
    guard !followSaving else { return }
    if follow.heldPart != nil {
      guard let e = follow.answerPart(retry: retry) else { return }
      persistFollow()
      Task { await runPart(e) }
      return
    }
    runFollowEnd(retry ? follow.retrySave() : follow.endStopped(save: false))
    persistFollow()
  }

  func dismissHealthDenied() {
    follow.healthDeniedNotice = false
    persistFollow()
  }

  /// A switch's old part: saved again, or discarded, then the new part's Health workout starts.
  private func runPart(_ e: FollowPartEffect) async {
    switch e {
    case .hold:
      break
    case .retry(let end, let next):
      followSaving = true
      var ok: Bool
      if workout.hasSession {
        ok = await workout.finishReporting(save: true, end: end)
      } else if let p = follow.heldPart {
        ok = await workout.saveWithoutSession(start: p.start, end: end)
      } else {
        ok = true
      }
      followSaving = false
      if ok {
        follow.partSaved()
        persistFollow()
        workout.start(at: next)
        scheduleFollowRest()
      } else if workout.sharingDenied, let p = follow.heldPart {
        _ = follow.answerPart(retry: false)
        follow.healthDeniedNotice = true
        persistFollow()
        await runPart(.discardThenStart(nextStart: p.nextStart))
      }
    case .discardThenStart(let next):
      followSaving = true
      if workout.hasSession { _ = await workout.finishReporting(save: false, end: next) }
      followSaving = false
      follow.partSaved()
      persistFollow()
      workout.start(at: next)
      scheduleFollowRest()
    }
  }

  private func runFollowEnd(_ e: FollowEndEffect) {
    switch e {
    case .finish(let save, let at):
      performFollowEnd(save: save, endedAt: at)
    case .stopWaiting:
      // A wipe while "Aguardando o iPhone": the led start's HealthKit session ends unsaved.
      workout.endDiscarding()
      followTimer?.cancel()
    case .ignored:
      break
    }
  }

  /// Saves or discards the followed Health workout once; `ending` stays until it succeeded. A failed save keeps it
  /// and asks (`FollowData.saveFailed`). The route (`FollowData.endRoute`) decides the rest: recovery still running
  /// waits; with no HealthKit session it saves from the recorded start, never once a save had started.
  /// `recovering`: recovery itself passes false once it has decided.
  private func performFollowEnd(save: Bool, endedAt: Date, recovering: Bool? = nil) {
    guard !demo, !followSaving else { return }
    cancelRest()
    let route = follow.endRoute(hasSession: workout.hasSession, recovering: recovering ?? self.recovering)
    if route == .wait { return }
    if route == .clear { return followDone(ok: true) }
    followSaving = true
    follow.saving()
    persistFollow()  // the save's start is on disk before HealthKit finishes it
    Task {
      let ok: Bool
      if route == .healthKit {
        ok = await workout.finishReporting(save: save, end: endedAt)
      } else if let start = follow.current?.healthStart {
        ok = await workout.saveWithoutSession(start: start, end: endedAt)
      } else {
        ok = true
      }
      followDone(ok: ok)
    }
  }

  private func followDone(ok: Bool) {
    followSaving = false
    guard ok else {
      let e = follow.saveFailed(denied: workout.sharingDenied)
      persistFollow()
      runFollowEnd(e)
      tapIfHealthQuestion()
      return
    }
    let startNext = follow.finished(ok: true)
    persistFollow()
    if startNext { ledStart(waited: true) }
  }

  /// At launch and from `handleActiveWorkoutRecovery()` while following (or waiting).
  private func recoverFollow(system: Bool) async {
    // Recovering from the very first `recover()`: no end runs without a session meanwhile (it could save twice).
    guard !recovering else { return }
    recovering = true
    var action = FollowRecovery.decide(follow, hkRecovered: await workout.recover(), system: system, afterGrace: false)
    if action == .waitGrace {
      try? await Task.sleep(nanoseconds: UInt64(Recovery.grace * 1_000_000_000))
      action = FollowRecovery.decide(follow, hkRecovered: await workout.recover(), system: false, afterGrace: true)
    }
    recovering = false
    if action == .resume {
      follow.recoverPart(hkRecovered: true)
    } else if action != .waitGrace, !system {
      follow.recoverPart(hkRecovered: false)
    }
    persistFollow()
    switch action {
    case .resume:
      if follow.heldPart != nil {
        break  // the recovered session is the held old part: it waits for the question's answer
      } else if let p = follow.autoEnd {
        performFollowEnd(save: p.save, endedAt: p.endedAt, recovering: false)
      } else if let s = follow.current, s.isActive {
        workout.beginCollection(at: s.healthStart)  // a no-op when the builder already had its start
        scheduleFollowRest()
      }
    case .restart(let at):
      workout.start(at: at)
      scheduleFollowRest()
    case .endWithoutSession(let save, let at):
      if follow.autoEnd != nil { performFollowEnd(save: save, endedAt: at, recovering: false) }
    case .clearEnded:
      followDone(ok: true)
    case .waitGrace, .nothing:
      if follow.current == nil, follow.waitingSince != nil, !workout.hasSession {
        follow.stopWaiting()  // the led start's session is gone: nothing was recorded
        persistFollow()
      }
    }
    followTick()
  }

  /// The follow timers (every 15 s while following or waiting): the wait's limit, a pending end, 20 and 60 min.
  func followTick() {
    guard !demo else { return }
    followTimer?.cancel()
    guard follow.isFollowing else { return }
    followTimer = Task { [weak self] in
      while !Task.isCancelled {
        guard let self, self.follow.isFollowing else { return }
        self.followCheck()
        try? await Task.sleep(nanoseconds: 15_000_000_000)
      }
    }
  }

  private func followCheck() {
    if session == nil, follow.waitScreen(now: now) == .giveUp { return stopWaitingForPhone() }
    if let p = follow.autoEnd, !followSaving { performFollowEnd(save: p.save, endedAt: p.endedAt) }
    switch follow.timeout(now: now, reachable: wc.reachable) {
    case .askStatus:
      follow.askedStatus(now: now)
      persistFollow()
      let sid = follow.current?.sessionId
      wc.sendLink(Self.statusJSON) { [weak self] reply in
        guard let self else { return }
        if let r = reply, let m = try? LinkMessage.parse(r) {
          switch m {
          case .live(let l) where l.sessionId == sid: _ = self.receiveLink(m); return
          case .end(let e) where e.sessionId == sid: _ = self.receiveLink(m); return
          default: break
          }
        }
        // No answer: nothing is asked here. The phone's queued `end` ends it when it arrives, else the 60 min save.
      }
    case .autoSave(let at):
      runFollowEnd(follow.endHere(save: true, endedAt: at))
      persistFollow()
    case .none:
      break
    }
  }

  private func commandTransferred(_ json: String, ok: Bool) {
    follow.transferFinished(json: json, ok: ok)
    persistFollow()
  }

  /// The phone stored and handled these queued commands (M5): only now do they leave the outbox.
  private func linkAcked(_ a: LinkAck) {
    guard !demo, follow.confirm(a) > 0 else { return }
    Log.count("wc.acked", a.seqs.count)
    persistFollow()
    reportUnsent()
  }

  /// The link came back: the uncovered commands go again by message. It dropped: count rest here.
  private func reachabilityChanged(_ reachable: Bool) {
    guard !demo else { return }
    if reachable {
      follow.uncovered.forEach { p in wc.sendLink(p.json) { [weak self] in self?.followReplied($0) } }
      askStatusIfOwed()
    } else {
      follow.dropped()
      persistFollow()
    }
  }

  /// Waiting commands WatchConnectivity no longer holds, queued again after 24 h.
  private func resendFollowDue() {
    let due = follow.dueForResend(now: now, outstanding: wc.outstandingCommandJSON())
    guard !due.isEmpty else { return }
    persistFollow()
    due.forEach { wc.transferCommand($0) }
  }

  /// The rest alert for the followed workout's rest (the phone's, or the watch's own while the link is down).
  private func scheduleFollowRest() {
    restTask?.cancel()
    guard let v = follow.current?.view, let r = v.rest, !v.isPaused,
          r.endsAt.timeIntervalSince(now) > FollowData.restLead else { cancelRest(); return }
    let end = r.endsAt
    if !demo { RestAlert.schedule(endsAt: end, title: L.t("Descanso acabou")) }
    restTask = Task { [weak self] in
      try? await Task.sleep(nanoseconds: UInt64(max(0, end.timeIntervalSinceNow) * 1_000_000_000))
      guard !Task.isCancelled, let self, self.follow.current?.view.rest?.endsAt == end,
            self.restAlerted != end else { return }
      self.restAlerted = end
      self.play(.restEnd)
      if !self.demo, RestAlertPlan.removeBackupAfterTap(appActive: WKApplication.shared().applicationState == .active) {
        RestAlert.cancel()
      }
    }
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

  func setDemoFollow(_ f: FollowData, contextLive: LinkLive?) {
    follow = f
    self.contextLive = contextLive
  }
  #endif
}
