/// Freya whole-workout Live Activity channel (plan §7, §9). Runner only; registered by the tagged line in
/// freya_plugins.swift. The rules live in FreyaLaRules (RestAttributes.swift); this class only talks to
/// ActivityKit, UserDefaults and Flutter. `result` is called only after every await (handleAction's flush).
@available(iOS 16.2, *)
final class FreyaWorkoutActivityPlugin: NSObject, FlutterPlugin {
  static let pluginKey = "FreyaWorkoutActivityPlugin"
  static let channelName = "org.lamaral.freya/workout_activity"
  static let startedDefaultsKey = "org.lamaral.freya.la.started"  // {key: String, boot: Double, at: Double}
  static let dismissedDefaultsKey = "org.lamaral.freya.la.dismissed"  // {key: String, at: Double}
  static let dismissTtl: TimeInterval = 5 * 3600  // == DEFAULT_DURATION (checked)
  static let maxEncodedBytes = FreyaLaCodec.maxEncodedBytes
  /// Freya's activity leads the Dynamic Island / Lock Screen over other apps' lower-scored activities.
  static let relevanceScore: Double = 100

  /// Ids of activities the app itself ends with `.immediate` (they may go straight to `.dismissed`).
  private var endingByApp = Set<String>()
  /// Ids with a running state observer.
  private var observed = Set<String>()

  static func laState(_ s: ActivityState) -> FreyaLaActivityState {
    switch s {
    case .active: return .active
    case .stale: return .stale
    case .ended: return .ended
    case .dismissed: return .dismissed
    default: return .pending  // iOS 26 .pending, and any future state: never the person's dismissal
    }
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: registrar.messenger())
    let instance = FreyaWorkoutActivityPlugin()
    registrar.addMethodCallDelegate(instance, channel: channel)
    Task { @MainActor in
      for activity in Activity<FreyaWorkoutAttributes>.activities { instance.observe(activity) }
    }
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "sync" || call.method == "end" else {
      result(FlutterMethodNotImplemented)
      return
    }
    let args = call.arguments as? [String: Any] ?? [:]
    Task { @MainActor in
      if call.method == "sync" {
        result(await self.sync(args))
      } else {
        result(await self.end(args))
      }
    }
  }

  private static func badArgs(_ message: String) -> FlutterError {
    FlutterError(code: "BAD_ARGS", message: message, details: nil)
  }

  private static var defaults: UserDefaults { UserDefaults.standard }

  private static func storedDismissed() -> FreyaLaRules.Dismissed? {
    guard let d = defaults.dictionary(forKey: dismissedDefaultsKey), let key = d["key"] as? String,
      let at = d["at"] as? Double
    else { return nil }
    return FreyaLaRules.Dismissed(key: key, at: at)
  }

  private static func persistDismissed(_ key: String) {
    defaults.set(["key": key, "at": Date().timeIntervalSince1970], forKey: dismissedDefaultsKey)
  }

  private static func storedStarted() -> FreyaLaRules.Started? {
    guard let d = defaults.dictionary(forKey: startedDefaultsKey), let key = d["key"] as? String,
      let boot = d["boot"] as? Double, let at = d["at"] as? Double
    else { return nil }
    return FreyaLaRules.Started(key: key, bootTime: boot, startedAt: at)
  }

  private static func persistStarted(_ key: String) {
    defaults.set(
      ["key": key, "boot": bootTime(), "at": Date().timeIntervalSince1970], forKey: startedDefaultsKey)
  }

  /// sysctl kern.boottime in epoch seconds (0 if unreadable: then a reboot is simply not detected).
  static func bootTime() -> TimeInterval {
    var tv = timeval()
    var size = MemoryLayout<timeval>.size
    var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
    guard sysctl(&mib, 2, &tv, &size, nil, 0) == 0 else { return 0 }
    return TimeInterval(tv.tv_sec) + TimeInterval(tv.tv_usec) / 1_000_000
  }

  static func requestError(_ e: ActivityAuthorizationError) -> FreyaLaRequestError {
    switch e {
    case .attributesTooLarge: return .attributesTooLarge
    case .malformedActivityIdentifier: return .malformedActivityIdentifier
    case .denied: return .denied
    case .unsupported: return .unsupported
    case .unsupportedTarget: return .unsupportedTarget
    case .unentitled: return .unentitled
    case .visibility: return .visibility
    case .globalMaximumExceeded: return .globalMaximumExceeded
    case .targetMaximumExceeded: return .targetMaximumExceeded
    case .persistenceFailure: return .persistenceFailure
    default: return .other
    }
  }

  @MainActor private func isAppActive() -> Bool { UIApplication.shared.applicationState == .active }

  @MainActor private func sync(_ args: [String: Any]) async -> Any {
    let fixed: FreyaWorkoutStatic
    let state: FreyaWorkoutContentState
    do {
      fixed = try FreyaLaCodec.decodeStatic(args["attributes"])
      state = try FreyaLaCodec.decodeState(args["state"])
      try FreyaLaCodec.checkSize(fixed, state)
    } catch FreyaLaCodecError.badArgs(let m) {
      return Self.badArgs(m)
    } catch {
      return Self.badArgs("\(error)")
    }
    guard let foreground = args["foreground"] as? Bool else { return Self.badArgs("foreground") }
    let staleDate = (args["staleDate"] as? Double).map { Date(timeIntervalSince1970: $0) }

    let all = Activity<FreyaWorkoutAttributes>.activities
    let infos = all.compactMap { a -> FreyaLaRules.Live? in
      switch a.activityState {
      case .active, .stale: return FreyaLaRules.Live(id: a.id, key: a.attributes.sessionKey, ended: false)
      case .ended: return FreyaLaRules.Live(id: a.id, key: a.attributes.sessionKey, ended: true)
      default: return nil
      }
    }
    let plan = FreyaLaRules.sync(
      key: fixed.sessionKey, enabled: ActivityAuthorizationInfo().areActivitiesEnabled,
      dismissed: Self.storedDismissed(), now: Date().timeIntervalSince1970, activities: infos,
      started: Self.storedStarted(), bootTime: Self.bootTime(), foreground: foreground,
      appActive: isAppActive())

    if plan.clearDismissed { Self.defaults.removeObject(forKey: Self.dismissedDefaultsKey) }
    if plan.persistDismissed { Self.persistDismissed(fixed.sessionKey) }
    if plan.clearStarted { Self.defaults.removeObject(forKey: Self.startedDefaultsKey) }
    for activity in all where plan.endIds.contains(activity.id) {
      endingByApp.insert(activity.id)
      await activity.end(nil, dismissalPolicy: .immediate)
    }
    let content = ActivityContent(state: state, staleDate: staleDate, relevanceScore: Self.relevanceScore)
    if let id = plan.updateId, let current = all.first(where: { $0.id == id }) {
      await current.update(content)
      observe(current)
      return ["status": "updated"]
    }
    guard plan.request else { return ["status": plan.status] }
    do {
      let activity = try Activity.request(
        attributes: FreyaWorkoutAttributes(fixed), content: content, pushType: nil)
      Self.persistStarted(fixed.sessionKey)
      observe(activity)
      return ["status": "started"]
    } catch let e as ActivityAuthorizationError {
      switch FreyaLaRequestOutcome.of(Self.requestError(e)) {
      case .badArgs: return Self.badArgs("request refused: \(e)")
      case .status(let status): return ["status": status]
      }
    } catch {
      return FlutterError(code: "START_FAILED", message: "request failed", details: error.localizedDescription)
    }
  }

  @MainActor private func end(_ args: [String: Any]) async -> Any? {
    guard let policyName = args["policy"] as? String, policyName == "immediate" || policyName == "after"
    else { return Self.badArgs("policy") }
    guard FreyaLaRules.validReason(args["reason"] as? String), let reason = args["reason"] as? String else {
      return Self.badArgs("reason")
    }
    var final: FreyaWorkoutContentState? = nil
    if let raw = args["state"], !(raw is NSNull) {
      do {
        final = try FreyaLaCodec.decodeState(raw)
        try FreyaLaCodec.checkSize(nil, final)
      } catch FreyaLaCodecError.badArgs(let m) {
        return Self.badArgs(m)
      } catch {
        return Self.badArgs("\(error)")
      }
    }
    let policy: ActivityUIDismissalPolicy
    if policyName == "after" {
      guard let after = args["afterSeconds"] as? Double else { return Self.badArgs("afterSeconds") }
      policy = .after(Date().addingTimeInterval(after))
    } else {
      policy = .immediate
    }
    Self.defaults.removeObject(forKey: Self.startedDefaultsKey)
    if FreyaLaRules.endClearsDismissed(reason: reason) {
      Self.defaults.removeObject(forKey: Self.dismissedDefaultsKey)
    }
    for activity in Activity<FreyaWorkoutAttributes>.activities
    where activity.activityState == .active || activity.activityState == .stale {
      if policyName == "immediate" { endingByApp.insert(activity.id) }
      await activity.end(
        final.map { ActivityContent(state: $0, staleDate: nil, relevanceScore: Self.relevanceScore) },
        dismissalPolicy: policy)
    }
    return nil
  }

  /// Fast path of the dismissal tracking (the primary one is absence, FreyaLaRules.sync step 5). The tracker
  /// starts from the state seen now (FreyaLaDismissalTracker), so only `.active`/`.stale` → `.dismissed` counts.
  @MainActor private func observe(_ activity: Activity<FreyaWorkoutAttributes>) {
    guard observed.insert(activity.id).inserted else { return }
    let initial = Self.laState(activity.activityState)
    Task { @MainActor in
      var tracker = FreyaLaDismissalTracker(initial: initial)
      for await update in activity.activityStateUpdates {
        let s = Self.laState(update)
        if tracker.see(s, endingByApp: self.endingByApp.contains(activity.id)) {
          Self.persistDismissed(activity.attributes.sessionKey)
          Self.defaults.removeObject(forKey: Self.startedDefaultsKey)
        }
        if FreyaLaDismissalTracker.isFinal(s) { break }
      }
      self.endingByApp.remove(activity.id)
      self.observed.remove(activity.id)
    }
  }
}
