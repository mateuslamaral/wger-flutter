import Flutter
import HealthKit
import WatchConnectivity

/// Owns WCSession.default on the phone (PROTOCOL.md §6). Activated by FreyaEarlyLaunch (hook H8) before the Flutter
/// engine starts, so userInfo delivered on a background, scene-less launch still reaches the inbox on disk. Handled:
/// the `freya_event` and `freya_cmd` userInfo, the `nudge` message and the v2 link message under `freya` (§8);
/// everything else is ignored (W-F2). No payload logging.
final class FreyaWatchBridge: NSObject, WCSessionDelegate {
  static let shared = FreyaWatchBridge()
  private let queue = DispatchQueue(label: "org.lamaral.freya.watch")
  private var channel: FlutterMethodChannel?
  private(set) var dropped = 0

  func activate() {
    // W-F1: freya_watch/ exists and is excluded from backup before Dart creates the ledger in it.
    queue.sync { _ = try? FreyaWatchInbox.standard()?.prepare() }
    guard WCSession.isSupported() else { return }
    let s = WCSession.default
    if s.delegate == nil { s.delegate = self }
    if s.activationState != .activated { s.activate() }
  }

  func attach(_ channel: FlutterMethodChannel) {
    DispatchQueue.main.async { self.channel = channel }
  }

  // MARK: WCSessionDelegate
  private var activationWaiters: [() -> Void] = []

  func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
    DispatchQueue.main.async {
      let waiters = self.activationWaiters
      self.activationWaiters = []
      waiters.forEach { $0() }
    }
  }

  /// Runs `then` on main once WCSession is activated (isPaired / isWatchAppInstalled are only valid after that),
  /// or after `timeout` (C4 review 1: a cold launch by the intent would otherwise read them as false).
  func whenActivated(timeout: TimeInterval, _ then: @escaping () -> Void) {
    DispatchQueue.main.async {
      guard WCSession.isSupported() else { return then() }
      if WCSession.default.activationState == .activated { return then() }
      var done = false
      let once = { if !done { done = true; then() } }
      self.activationWaiters.append(once)
      self.activate()
      DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: once)
    }
  }
  func sessionDidBecomeInactive(_ session: WCSession) {}
  func sessionDidDeactivate(_ session: WCSession) { WCSession.default.activate() }

  func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
    guard userInfo.count == 1 else { return }
    if let event = userInfo["freya_event"] as? String {
      store(event, .events, notify: "inboxChanged")
    } else if let cmd = userInfo["freya_cmd"] as? String {
      // PROTOCOL §8: a queued Together command, for gym mode (never the importer).
      store(cmd, .commands, notify: "commandsChanged")
    }
  }

  private func store(_ payload: String, _ kind: FreyaWatchInbox.Kind, notify: String) {
    // sync: WC counts the transfer as delivered when this returns, and a background launch may be suspended
    // right after, so the file must be on disk first (C1 review 3). WC calls us on a background queue.
    let outcome = queue.sync { FreyaWatchInbox.standard(kind)?.write(payload) }
    if case .written? = outcome {
      DispatchQueue.main.async { self.channel?.invokeMethod(notify, arguments: nil) }
    } else {
      queue.sync { dropped += 1 }
    }
  }

  func session(_ session: WCSession, didReceiveMessage message: [String: Any],
               replyHandler: @escaping ([String: Any]) -> Void) {
    // The watch's nudge only needs Freya running so queued userInfo is delivered (plan §3.3).
    if message.count == 1, message["nudge"] != nil { return replyHandler(["ok": 1]) }
    // PROTOCOL §8: one v2 string under `freya`; Dart parses it and answers with one under `freya`. Without an engine
    // (or a Dart handler) there is no answer, and the watch counts it as not delivered.
    guard message.count == 1, let json = message["freya"] as? String,
          json.utf8.count <= FreyaWatchInbox.maxEventBytes else { return replyHandler([:]) }
    DispatchQueue.main.async {
      guard let channel = self.channel else { return replyHandler([:]) }
      channel.invokeMethod("linkMessage", arguments: json) { r in
        if let reply = r as? String { replyHandler(["freya": reply]) } else { replyHandler([:]) }
      }
    }
  }

  // MARK: Dart calls
  func status() -> [String: Any] {
    let n = queue.sync { dropped }
    guard WCSession.isSupported() else {
      return ["supported": false, "paired": false, "installed": false, "reachable": false, "activated": false,
              "dropped": n]
    }
    let s = WCSession.default
    return ["supported": true, "paired": s.isPaired, "installed": s.isWatchAppInstalled,
            "reachable": s.isReachable, "activated": s.activationState == .activated, "dropped": n]
  }

  /// The watch's last queue report (its application context under `freya_queue`, kept by WatchConnectivity across
  /// launches), or nil: no watch app that reports it, or WCSession not activated within 1 s. Dart parses it.
  func watchQueue(_ done: @escaping (String?) -> Void) {
    whenActivated(timeout: 1) {
      guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return done(nil) }
      done(WCSession.default.receivedApplicationContext["freya_queue"] as? String)
    }
  }

  /// True when the watch app said it follows a workout the phone leads (`freya_follow` in its application context,
  /// PROTOCOL §8); false for an older watch app, no report yet, or WCSession not activated within 1 s.
  func watchFollows(_ done: @escaping (Bool) -> Void) {
    whenActivated(timeout: 1) {
      guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return done(false) }
      done(WCSession.default.receivedApplicationContext["freya_follow"] as? String == "1")
    }
  }

  /// True when the watch app said it applies the phone's commands to its own workout (`freya_led`, step 5); false
  /// for an older watch app, no report yet, or WCSession not activated within 1 s.
  func watchLed(_ done: @escaping (Bool) -> Void) {
    whenActivated(timeout: 1) {
      guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return done(false) }
      done(WCSession.default.receivedApplicationContext["freya_led"] as? String == "1")
    }
  }

  /// The copy or a wipe under `freya`; a Together `live`/`end` already in the context stays (PROTOCOL §8).
  func updateContext(_ json: String) throws {
    try WCSession.default.updateApplicationContext(
      FreyaWatchContext.with(WCSession.default.applicationContext, "freya", json))
  }

  /// PROTOCOL §8 context backup (Together): the latest `live` and `end` next to the copy (nil removes one).
  func updateLinkContext(live: String?, end: String?) throws {
    let base = WCSession.default.applicationContext
    let next = FreyaWatchContext.with(FreyaWatchContext.with(base, "freya_live", live), "freya_end", end)
    if FreyaWatchContext.same(base, next) { return }
    try WCSession.default.updateApplicationContext(next)
  }

  /// PROTOCOL §8: the phone's `end`, queued too (delivered when the watch next runs).
  func transferEnd(_ json: String) {
    WCSession.default.transferUserInfo(["freya_end": json])
  }

  /// Queued commands handled here (switch review M5), under their own key: an older watch ignores it.
  func transferLinkAck(_ json: String) {
    WCSession.default.transferUserInfo(["freya_ack": json])
  }

  func transferAck(_ json: String) {
    WCSession.default.transferUserInfo(["freya": json])
  }

  /// PROTOCOL §8: one v2 message to the watch, with its reply (`done(reply, nil)`), or a fixed error code after at
  /// most `timeout` (`UNREACHABLE`, `TIMEOUT`, `WC_ERROR`, `BAD_REPLY`). The caller resends; nothing is queued here.
  func sendLink(_ json: String, timeout: TimeInterval = 3, _ done: @escaping (String?, String?) -> Void) {
    whenActivated(timeout: 1) {
      guard WCSession.isSupported(), WCSession.default.activationState == .activated, WCSession.default.isReachable
      else { return done(nil, "UNREACHABLE") }
      var finished = false
      let finish: (String?, String?) -> Void = { reply, code in
        DispatchQueue.main.async {
          guard !finished else { return }
          finished = true
          done(reply, code)
        }
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { finish(nil, "TIMEOUT") }
      WCSession.default.sendMessage(["freya": json], replyHandler: { reply in
        if reply.count == 1, let s = reply["freya"] as? String { finish(s, nil) } else { finish(nil, "BAD_REPLY") }
      }, errorHandler: { _ in finish(nil, "WC_ERROR") })
    }
  }

  private let healthStore = HKHealthStore()

  /// Opens the watch app with a strength workout configuration. Not led (the settings tile): its handle(_:) starts
  /// today's session. Led (gym mode, PROTOCOL §8): `locationType` `.unknown` marks it, and the watch follows the
  /// phone instead. The watch builds its own configuration, so the marker never reaches Health.
  func startWatchApp(led: Bool = false, _ done: @escaping (String) -> Void) {
    whenActivated(timeout: 2.5) { self.startActivated(led: led, done) }
  }

  /// The workout configuration `startWatchApp` sends.
  static func startConfiguration(led: Bool) -> HKWorkoutConfiguration {
    let config = HKWorkoutConfiguration()
    config.activityType = .traditionalStrengthTraining
    config.locationType = led ? .unknown : .indoor
    return config
  }

  private func startActivated(led: Bool, _ done: @escaping (String) -> Void) {
    guard WCSession.isSupported(), WCSession.default.isPaired else { return done("unavailable") }
    guard WCSession.default.isWatchAppInstalled else { return done("notInstalled") }
    let config = FreyaWatchBridge.startConfiguration(led: led)
    var finished = false
    let finish: (String) -> Void = { r in
      DispatchQueue.main.async {
        guard !finished else { return }
        finished = true
        done(r)
      }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 6) { finish("unavailable") }
    healthStore.startWatchApp(with: config) { ok, error in
      // §4: HealthKit error 550 = the watch app is not installed
      let notInstalled = (error as NSError?).map { $0.domain == HKErrorDomain && $0.code == 550 } ?? false
      finish(ok ? "started" : (notInstalled ? "notInstalled" : "unavailable"))
    }
  }
}

/// `org.lamaral.freya/watch` (PROTOCOL.md §6).
final class FreyaWatchPlugin: NSObject, FlutterPlugin {
  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: "org.lamaral.freya/watch", binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(FreyaWatchPlugin(), channel: channel)
    FreyaWatchBridge.shared.activate()
    FreyaWatchBridge.shared.attach(channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let bridge = FreyaWatchBridge.shared
    switch call.method {
    case "status":
      result(bridge.status())
    case "watchQueue":
      bridge.watchQueue { result($0) }
    case "watchFollows":
      bridge.watchFollows { result($0) }
    case "watchLed":
      bridge.watchLed { result($0) }
    case "updateContext":
      guard let json = call.arguments as? String else {
        return result(FlutterError(code: "BAD_ARGS", message: "json string expected", details: nil))
      }
      do { try bridge.updateContext(json); result(nil) } catch {
        result(FlutterError(code: "WC_ERROR", message: (error as NSError).localizedDescription, details: nil))
      }
    case "transferAck":
      guard let json = call.arguments as? String else {
        return result(FlutterError(code: "BAD_ARGS", message: "json string expected", details: nil))
      }
      bridge.transferAck(json)
      result(nil)
    case "updateLinkContext":
      guard let args = call.arguments as? [String: Any] else {
        return result(FlutterError(code: "BAD_ARGS", message: "map expected", details: nil))
      }
      // After activation (at launch the session may not be active yet, and the context can't be read or set).
      bridge.whenActivated(timeout: 1) {
        do { try bridge.updateLinkContext(live: args["live"] as? String, end: args["end"] as? String); result(nil) } catch {
          result(FlutterError(code: "WC_ERROR", message: (error as NSError).localizedDescription, details: nil))
        }
      }
    case "transferEnd":
      guard let json = call.arguments as? String else {
        return result(FlutterError(code: "BAD_ARGS", message: "json string expected", details: nil))
      }
      bridge.transferEnd(json)
      result(nil)
    case "transferLinkAck":
      guard let json = call.arguments as? String else {
        return result(FlutterError(code: "BAD_ARGS", message: "json string expected", details: nil))
      }
      bridge.transferLinkAck(json)
      result(nil)
    case "startWatchApp":
      // `{"led": true}` from gym mode; no arguments (the settings tile, older callers) is not led.
      let led = (call.arguments as? [String: Any])?["led"] as? Bool ?? false
      bridge.startWatchApp(led: led) { result($0) }
    case "sendLink":
      guard let json = call.arguments as? String else {
        return result(FlutterError(code: "BAD_ARGS", message: "json string expected", details: nil))
      }
      bridge.sendLink(json) { reply, code in
        if let reply { result(reply) } else { result(FlutterError(code: code ?? "WC_ERROR", message: nil, details: nil)) }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}
