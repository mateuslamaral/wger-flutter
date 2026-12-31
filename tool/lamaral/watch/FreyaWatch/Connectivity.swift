// WatchConnectivity (plan §3.2/§3.3, PROTOCOL): activate at launch; the phone's `freya` string arrives as the
// application context (copy/wipe) or userInfo (ack); events leave as `transferUserInfo(["freya_event": json])`.
import Foundation
import UserNotifications
import WatchConnectivity
import WatchKit

final class Connectivity: NSObject, WCSessionDelegate {
  /// Called on the main queue with each strictly parsed message.
  var onInbound: ((Inbound) -> Void)?
  /// Follow mode (PROTOCOL §8): a v2 `live`, `end` or `status` from the phone (message, context or userInfo). For a
  /// message the returned string is the reply (under `freya`); nil replies nothing that counts (`[:]`).
  var onLink: ((LinkMessage) -> String?)?
  /// A queued `freya_cmd` transfer finished (`ok`: without an error).
  var onCommandTransferred: ((String, Bool) -> Void)?
  /// The phone's ack of queued commands (`freya_ack` by userInfo, switch review M5).
  var onLinkAck: ((LinkAck) -> Void)?
  /// Reachability changed (the link came back or dropped).
  var onReachability: ((Bool) -> Void)?
  /// Called on the main queue once activated (flush unsent events, resend due ones).
  var onActivated: (() -> Void)?

  func activate() {
    guard WCSession.isSupported() else { return }
    let s = WCSession.default
    s.delegate = self
    s.activate()
  }

  private var activated: Bool { WCSession.isSupported() && WCSession.default.activationState == .activated }

  /// Queues one event string; WatchConnectivity keeps it across launches and delivers in order. Before activation
  /// nothing is buffered here: the persisted queue is re-transferred on activation (AppModel.activated).
  func send(_ json: String) {
    guard activated else { Log.code("wc.send.deferred"); return }
    WCSession.default.transferUserInfo(["freya_event": json])
  }

  var reachable: Bool { activated && WCSession.default.isReachable }

  /// Follow mode: one command or `status` by message. `done` gets the reply's string, or nil (not delivered, no
  /// reply that counts). Not reachable: nil at once.
  func sendLink(_ json: String, _ done: @escaping (String?) -> Void) {
    guard reachable else { return done(nil) }
    WCSession.default.sendMessage(["freya": json], replyHandler: { r in
      let s = r["freya"] as? String
      DispatchQueue.main.async { done(s) }
    }, errorHandler: { _ in
      Log.code("wc.link.failed")
      DispatchQueue.main.async { done(nil) }
    })
  }

  /// Follow mode: a command queued for the phone (`freya_cmd`, gym mode's handler, never the importer).
  func transferCommand(_ json: String) {
    guard activated else { Log.code("wc.cmd.deferred"); return }
    WCSession.default.transferUserInfo(["freya_cmd": json])
  }

  /// Command strings WatchConnectivity still holds for delivery.
  func outstandingCommandJSON() -> Set<String> {
    guard activated else { return [] }
    return Set(WCSession.default.outstandingUserInfoTransfers.compactMap { $0.userInfo["freya_cmd"] as? String })
  }

  /// A full wipe: the waiting commands' transfers go too.
  func cancelOutstandingCommands() {
    guard activated else { return }
    WCSession.default.outstandingUserInfoTransfers.filter { $0.userInfo["freya_cmd"] != nil }.forEach { $0.cancel() }
  }

  /// The application context the phone set last (the copy and the follow keys), for a led start and Acompanhar.
  var receivedContext: [String: Any] { activated ? WCSession.default.receivedApplicationContext : [:] }

  /// Event strings WatchConnectivity still holds for delivery.
  func outstandingEventJSON() -> Set<String> {
    guard activated else { return [] }
    return Set(WCSession.default.outstandingUserInfoTransfers.compactMap { $0.userInfo["freya_event"] as? String })
  }

  /// Wipe `all`: cancel every pending event transfer.
  func cancelOutstanding() {
    guard activated else { return }
    let pending = WCSession.default.outstandingUserInfoTransfers.filter { $0.userInfo["freya_event"] != nil }
    pending.forEach { $0.cancel() }
    Log.count("wc.transfers.cancelled", pending.count)
  }

  private var reported: Int?

  /// The queue's size for the phone's `Desligar relógio` (`QueueReport`), as the application context; only when it
  /// changed. Before activation nothing is sent: AppModel.activated reports again.
  func reportQueue(_ count: Int) {
    guard activated, count != reported, let context = try? WatchContextReport.context(count: count) else { return }
    do {
      try WCSession.default.updateApplicationContext(context)
      reported = count
    } catch {
      Log.code("wc.queue.report.failed")
    }
  }

  /// At Encerrar: wakes Freya on the iPhone so queued userInfo is drained now (R2-23). Failure is ignored.
  func nudge() {
    guard activated, WCSession.default.isReachable else { return }
    WCSession.default.sendMessage(["nudge": 1], replyHandler: { _ in }, errorHandler: { _ in Log.code("wc.nudge.failed") })
  }

  /// The phone's context holds up to three keys (`freya`: copy or wipe, `freya_live`, `freya_end`), its userInfo one
  /// (`freya`: copy or ack, `freya_end`, or `freya_ack`: queued commands handled). Each key is parsed on its own: a bad
  /// `live` never costs the copy.
  private func handle(_ dict: [String: Any], source: StaticString) {
    guard !dict.isEmpty else { return }
    if let s = dict["freya"] as? String {
      do {
        let msg = try Inbound.parse(s)
        DispatchQueue.main.async { self.onInbound?(msg) }
      } catch {
        Log.error("wc.parse.rejected")
      }
    }
    for key in ["freya_live", "freya_end"] {
      guard let s = dict[key] as? String else { continue }
      do {
        let m = try LinkMessage.parse(s)
        DispatchQueue.main.async { _ = self.onLink?(m) }
      } catch {
        Log.error("wc.link.rejected")
      }
    }
    if let s = dict[LinkAck.key] as? String {
      do {
        let a = try LinkAck.parse(s)
        DispatchQueue.main.async { self.onLinkAck?(a) }
      } catch {
        Log.error("wc.ack.rejected")
      }
    }
  }

  /// Follow mode: the phone's `live`, `end` or `status` by message, answered at once.
  func session(_ session: WCSession, didReceiveMessage message: [String: Any],
               replyHandler: @escaping ([String: Any]) -> Void) {
    guard let m = try? LinkMessage.parse(message: message) else {
      Log.error("wc.link.rejected")
      return replyHandler([:])
    }
    DispatchQueue.main.async {
      if let reply = self.onLink?(m) { replyHandler(["freya": reply]) } else { replyHandler([:]) }
    }
  }

  func session(_ session: WCSession, didFinish userInfoTransfer: WCSessionUserInfoTransfer, error: Error?) {
    guard let json = userInfoTransfer.userInfo["freya_cmd"] as? String else { return }
    let ok = error == nil
    DispatchQueue.main.async { self.onCommandTransferred?(json, ok) }
  }

  func sessionReachabilityDidChange(_ session: WCSession) {
    let r = session.isReachable
    DispatchQueue.main.async { self.onReachability?(r) }
  }

  func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
    guard state == .activated else { Log.error("wc.activation.failed"); return }
    let context = session.receivedApplicationContext
    DispatchQueue.main.async { self.onActivated?() }
    handle(context, source: "context.stored")
  }

  func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
    handle(applicationContext, source: "context")
  }

  func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
    handle(userInfo, source: "userInfo")
  }
}

/// Rest end alert (plan §3.4, D5): haptic at zero while the workout runs, plus a backup local notification
/// scheduled at rest start with the fixed text `Descanso acabou` (no exercise, no weight); cancelled on Pular/next.
enum RestAlert {
  static let id = "freya.rest"
  static let endsAtKey = "endsAt"

  static func requestAuthorization() {
    UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
  }

  static func schedule(endsAt: Date, title: String) {
    cancel()
    let interval = endsAt.timeIntervalSinceNow
    guard interval > 1 else { return }
    let content = UNMutableNotificationContent()
    content.title = title
    content.sound = .default
    // Reference-date seconds round-trip exactly (1970 seconds lose the last bit, and the claim compares with ==).
    content.userInfo = [endsAtKey: endsAt.timeIntervalSinceReferenceDate]
    let req = UNNotificationRequest(identifier: id, content: content,
                                    trigger: UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false))
    UNUserNotificationCenter.current().add(req) { e in if e != nil { Log.error("rest.notification.failed") } }
  }

  static func cancel() {
    let c = UNUserNotificationCenter.current()
    c.removePendingNotificationRequests(withIdentifiers: [id])
    c.removeDeliveredNotifications(withIdentifiers: [id])
  }

  static func haptic() { WKInterfaceDevice.current().play(.notification) }
}
