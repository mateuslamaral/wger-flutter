// WatchConnectivity (plan §3.2/§3.3, PROTOCOL): activate at launch; the phone's `freya` string arrives as the
// application context (copy/wipe) or userInfo (ack); events leave as `transferUserInfo(["freya_event": json])`.
import Foundation
import UserNotifications
import WatchConnectivity
import WatchKit

final class Connectivity: NSObject, WCSessionDelegate {
  /// Called on the main queue with each strictly parsed message.
  var onInbound: ((Inbound) -> Void)?
  /// Called on the main queue once activated (flush unsent events, resend due ones).
  var onActivated: (() -> Void)?
  private var unsent: [String] = []

  func activate() {
    guard WCSession.isSupported() else { return }
    let s = WCSession.default
    s.delegate = self
    s.activate()
  }

  private var activated: Bool { WCSession.isSupported() && WCSession.default.activationState == .activated }

  /// Queues one event string; WatchConnectivity keeps it across launches and delivers in order.
  func send(_ json: String) {
    guard activated else { unsent.append(json); return }
    WCSession.default.transferUserInfo(["freya_event": json])
  }

  /// At Encerrar: wakes Freya on the iPhone so queued userInfo is drained now (R2-23). Failure is ignored.
  func nudge() {
    guard activated, WCSession.default.isReachable else { return }
    WCSession.default.sendMessage(["nudge": 1], replyHandler: { _ in }, errorHandler: { _ in Log.code("wc.nudge.failed") })
  }

  private func handle(_ dict: [String: Any], source: StaticString) {
    guard !dict.isEmpty else { return }
    do {
      let msg = try Inbound.parse(message: dict)
      DispatchQueue.main.async { self.onInbound?(msg) }
    } catch {
      Log.error("wc.parse.rejected")
    }
  }

  func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
    guard state == .activated else { Log.error("wc.activation.failed"); return }
    let context = session.receivedApplicationContext
    DispatchQueue.main.async {
      let pending = self.unsent
      self.unsent = []
      pending.forEach { session.transferUserInfo(["freya_event": $0]) }
      self.onActivated?()
    }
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
