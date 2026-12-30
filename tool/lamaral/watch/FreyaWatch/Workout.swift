// HKWorkoutSession + HKLiveWorkoutBuilder (plan §3.4). Scopes come from FreyaWatchCore.HealthScopes (§7.1, host-tested).
// No metadata is added to the saved workout and nothing queries Health history (W-F: only the live session's samples).
import Foundation
import HealthKit

@MainActor
final class WorkoutManager: NSObject, ObservableObject {
  let store = HKHealthStore()
  @Published private(set) var heartRate: Double?
  @Published private(set) var averageHeartRate: Double?
  @Published private(set) var isRunning = false
  /// True once the live builder delivered at least one heart-rate sample in this session.
  @Published private(set) var sawHeartRate = false

  private var session: HKWorkoutSession?
  private var builder: HKLiveWorkoutBuilder?
  /// The builder collects (its start is set). A led start runs the session first and sets the start later.
  private var collecting = false

  static var available: Bool { HKHealthStore.isHealthDataAvailable() }

  static func objectType(_ identifier: String) -> HKObjectType? {
    if identifier == HKObjectType.workoutType().identifier { return HKObjectType.workoutType() }
    return HKQuantityType.quantityType(forIdentifier: HKQuantityTypeIdentifier(rawValue: identifier))
  }
  static var shareTypes: Set<HKSampleType> {
    Set(HealthScopes.share.compactMap { objectType($0) as? HKSampleType })
  }
  static var readTypes: Set<HKObjectType> { Set(HealthScopes.read.compactMap { objectType($0) }) }

  static var configuration: HKWorkoutConfiguration {
    let c = HKWorkoutConfiguration()
    c.activityType = .traditionalStrengthTraining
    c.locationType = .indoor
    return c
  }

  /// Asked on every `scenePhase == .active`: a background launch (startWatchApp) suppresses the prompt (v4 inputs).
  func requestAuthorization() async {
    guard Self.available else { return }
    do {
      try await store.requestAuthorization(toShare: Self.shareTypes, read: Self.readTypes)
    } catch {
      Log.error("hk.auth.failed")
    }
  }

  /// Workout sharing explicitly denied (read denial is not observable; see `sawHeartRate`).
  var sharingDenied: Bool {
    Self.available && store.authorizationStatus(for: HKObjectType.workoutType()) == .sharingDenied
  }

  func start(at date: Date) {
    guard Self.available else { return }
    if session != nil {
      // A led start's session already runs ("Treinar só no relógio", or the phone's first `live`): start collecting.
      beginCollection(at: date)
      return
    }
    do {
      let s = try HKWorkoutSession(healthStore: store, configuration: Self.configuration)
      attach(s, configuration: Self.configuration)
      s.startActivity(with: date)
      beginCollection(at: date)
      isRunning = true
      sawHeartRate = false
      heartRate = nil
      averageHeartRate = nil
      Log.code("hk.started")
    } catch {
      Log.error("hk.start.failed")
    }
  }

  /// A led start (follow mode): the session runs at once, so the app stays alive with the wrist down; the builder's
  /// start is set when the phone's first `live` says where the workout started.
  func startWaiting(at date: Date) {
    guard Self.available, session == nil else { return }
    do {
      let s = try HKWorkoutSession(healthStore: store, configuration: Self.configuration)
      attach(s, configuration: Self.configuration)
      s.startActivity(with: date)
      isRunning = true
      sawHeartRate = false
      heartRate = nil
      averageHeartRate = nil
      Log.code("hk.waiting")
    } catch {
      Log.error("hk.start.failed")
    }
  }

  /// Sets the workout's start (backdated to the phone's start, or where an earlier saved part ended). Once.
  func beginCollection(at date: Date) {
    guard let b = builder, !collecting else { return }
    collecting = true
    b.beginCollection(withStart: date) { ok, _ in
      if !ok { Log.error("hk.begin.failed") }
    }
  }

  /// Builds (or rebuilds after recovery, R2-19) builder, data source and both delegates for a session.
  private func attach(_ s: HKWorkoutSession, configuration: HKWorkoutConfiguration) {
    let b = s.associatedWorkoutBuilder()
    b.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: configuration)
    s.delegate = self
    b.delegate = self
    session = s
    builder = b
  }

  /// At every launch and from `handleActiveWorkoutRecovery()`. Returns true when a session was recovered.
  /// HealthKit returns a NEW session object; the Freya session id stays in Freya's own persisted state.
  func recover() async -> Bool {
    guard Self.available, session == nil else { return session != nil }
    return await withCheckedContinuation { cont in
      store.recoverActiveWorkoutSession { s, error in
        Task { @MainActor in
          guard let s, error == nil else { cont.resume(returning: false); return }
          self.attach(s, configuration: s.workoutConfiguration)
          // A recovered builder keeps its start when it had one; a led start recovered before it got one gets it
          // from the follow state.
          self.collecting = self.builder?.startDate != nil
          self.isRunning = s.state == .running || s.state == .paused
          Log.code("hk.recovered")
          cont.resume(returning: true)
        }
      }
    }
  }

  func pause() { session?.pause() }
  func resume() { session?.resume() }

  var hasSession: Bool { session != nil }
  /// The running builder's start (a switch keeps it for a held old part).
  var startDate: Date? { builder?.startDate }
  private var endTask: Task<Void, Never>?

  /// Encerrar: stops the session and the collection; the summary then saves or discards.
  func end(at date: Date) {
    guard let s = session, let b = builder, endTask == nil else { return }
    if s.state == .running || s.state == .paused { s.end() }
    endTask = Task {
      do { try await b.endCollection(at: date) } catch { Log.error("hk.endcollection.failed") }
    }
    isRunning = false
  }

  /// Salvar no Saúde → finishWorkout (no metadata added); Não salvar → discardWorkout (W-D12: sets stay).
  /// The collection end is awaited first (also for a session recovered after Encerrar).
  /// Watch alone: a failed save still clears the session, so the next workout gets a HealthKit session of its own.
  func finish(save: Bool, end date: Date) async {
    if await !finishReporting(save: save, end: date) { endDiscarding() }
  }

  /// As `finish`, returning whether it succeeded. A failed save keeps the session and the builder, so follow mode's
  /// `ending` can try again; nothing is cleared on a failure.
  func finishReporting(save: Bool, end date: Date) async -> Bool {
    guard let b = builder else { reset(); return !save }
    if !collecting && save {
      // A led start that never got its start: nothing was recorded.
      endDiscarding()
      return true
    }
    if endTask == nil { end(at: date) }
    await endTask?.value
    if save {
      do { _ = try await b.finishWorkout(); Log.code("hk.saved") } catch { Log.error("hk.save.failed"); return false }
    } else {
      b.discardWorkout()
      Log.code("hk.discarded")
    }
    reset()
    return true
  }

  /// Follow mode, a pending save with no session left to recover (the app was gone too long): a workout from the
  /// recorded start to the end, without heart rate. No metadata, as always.
  func saveWithoutSession(start: Date, end: Date) async -> Bool {
    guard Self.available, end > start else { return true }
    let b = HKWorkoutBuilder(healthStore: store, configuration: Self.configuration, device: .local())
    do {
      try await b.beginCollection(at: start)
      try await b.endCollection(at: end)
      _ = try await b.finishWorkout()
      Log.code("hk.saved.nosession")
      return true
    } catch {
      Log.error("hk.save.failed")
      return false
    }
  }

  /// Ends an orphan/wiped session without saving anything to Health.
  func endDiscarding() {
    session?.end()
    builder?.discardWorkout()
    reset()
  }

  private func reset() {
    collecting = false
    endTask = nil
    session = nil
    builder = nil
    isRunning = false
  }

  private func updateStatistics(_ b: HKLiveWorkoutBuilder) {
    guard let hr = HKQuantityType.quantityType(forIdentifier: .heartRate), let stats = b.statistics(for: hr) else { return }
    let unit = HKUnit.count().unitDivided(by: .minute())
    if let q = stats.mostRecentQuantity() { heartRate = q.doubleValue(for: unit); sawHeartRate = true }
    if let a = stats.averageQuantity() { averageHeartRate = a.doubleValue(for: unit) }
  }
}

extension WorkoutManager: HKWorkoutSessionDelegate {
  nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                                  from fromState: HKWorkoutSessionState, date: Date) {
    Task { @MainActor in self.isRunning = toState == .running || toState == .paused }
  }
  nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
    Log.error("hk.session.failed")
  }
}

extension WorkoutManager: HKLiveWorkoutBuilderDelegate {
  nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}
  nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
    Task { @MainActor in self.updateStatistics(workoutBuilder) }
  }
}
