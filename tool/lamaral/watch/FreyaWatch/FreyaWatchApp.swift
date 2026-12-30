// Freya Apple Watch app, stage 1 (plan v5 §2.1, §3.4). Entry point, delegate and the root switch:
// a running session replaces Hoje (opening the app returns to it).
import HealthKit
import SwiftUI
import UserNotifications
import WatchKit

@main
struct FreyaWatchApp: App {
  @WKApplicationDelegateAdaptor(AppDelegate.self) private var delegate
  @StateObject private var model = AppModel.shared
  @Environment(\.scenePhase) private var scenePhase

  var body: some Scene {
    WindowGroup {
      #if DEBUG
      if let mode = UserDefaults.standard.string(forKey: "FreyaComplications") {
        ComplicationBoard(mode: mode)
      } else {
        RootView().environmentObject(model)
      }
      #else
      RootView().environmentObject(model)
      #endif
    }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active { Task { await model.becameActive() } }
    }
  }
}

final class AppDelegate: NSObject, WKApplicationDelegate, UNUserNotificationCenterDelegate {
  func applicationDidFinishLaunching() {
    UNUserNotificationCenter.current().delegate = self
    MainActor.assumeIsolated { AppModel.shared.launch() }
  }

  /// The system relaunched Freya with a workout still active (R2-19).
  func handleActiveWorkoutRecovery() {
    Task { @MainActor in await AppModel.shared.recoverWorkout(system: true) }
  }

  /// The iPhone's `startWatchApp(with:)` (stage-1 phone tile, stage-2 arrival automation) starts today's session.
  /// Gym mode's led start (follow mode, step 4) carries `locationType = .unknown`; the start tile keeps `.indoor`.
  /// A led start runs HealthKit at once and waits for the phone's `live`; it never starts a workout of its own.
  func handle(_ workoutConfiguration: HKWorkoutConfiguration) {
    let led = workoutConfiguration.locationType == .unknown
    Task { @MainActor in if led { AppModel.shared.ledStart() } else { AppModel.shared.startToday() } }
  }

  /// The rest-end backup (`Descanso acabou`). While the workout runs the app counts as frontmost, so it lands here.
  /// Wrist up: hidden (the in-app tap and the green screen already said it). Wrist down: one tap in all, whichever
  /// fires first: if the in-app tap already played, a silent banner; if not, the system's sound and tap, and the
  /// in-app tap then skips this rest end (`RestAlertPlan.backup`). When another app is in front this is not called and
  /// the system plays it, so that rare case can tap twice (accepted, see the PR).
  func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
    -> UNNotificationPresentationOptions {
    guard notification.request.identifier == RestAlert.id else { return [] }
    let endsAt = (notification.request.content.userInfo[RestAlert.endsAtKey] as? Double).map(Date.init(timeIntervalSinceReferenceDate:))
    let shown = await MainActor.run { AppModel.shared.presentRestBackup(endsAt: endsAt) }
    switch shown {
    case .hidden: return []
    case .silentBanner: return [.banner, .list]
    case .banner: return [.banner, .list, .sound]
    }
  }

}

struct RootView: View {
  @EnvironmentObject private var m: AppModel

  var body: some View {
    NavigationStack {
      Group {
        if m.followHealthDenied {
          HealthDeniedView()
        } else if m.followHealthFailed {
          HealthFailedView()
        } else if m.followWaitScreen != nil {
          FollowWaitView()
        } else if m.followPrompt {
          FollowPromptView()
        } else if let s = m.shown {
          switch s.phase {
          case .active: SessionView()
          case .endPrompt: EndConfirmView()
          case .ended: SummaryView()
          }
        } else {
          HomeView()
        }
      }
    }
    .id(m.homeRequest)
    .tint(Theme.crimson)
    .modifier(DebugDim(on: m.debugDim))
  }
}

/// DEBUG screenshots of the Always-On rendering (`-FreyaDim 1`); a no-op otherwise.
struct DebugDim: ViewModifier {
  let on: Bool
  func body(content: Content) -> some View {
    if on { content.environment(\.isLuminanceReduced, true) } else { content }
  }
}
