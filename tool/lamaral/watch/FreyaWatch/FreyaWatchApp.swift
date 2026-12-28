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
  func handle(_ workoutConfiguration: HKWorkoutConfiguration) {
    Task { @MainActor in AppModel.shared.startToday() }
  }

  /// The rest-end backup (`Descanso acabou`). During a workout the app counts as frontmost, so it lands here instead of
  /// being shown. Wrist up: hidden (the in-app tap and the green screen already said it). Wrist down: shown in the
  /// list and as a banner but silent, so the in-app tap stays the only one. A suspended app never gets here: the
  /// system shows it with its own sound and tap, and no in-app tap runs.
  func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
    -> UNNotificationPresentationOptions {
    guard notification.request.identifier == RestAlert.id else { return [] }
    let active = await MainActor.run { WKApplication.shared().applicationState == .active }
    switch RestAlertPlan.backup(appActive: active) {
    case .hidden: return []
    case .silentBanner: return [.banner, .list]
    }
  }
}

struct RootView: View {
  @EnvironmentObject private var m: AppModel

  var body: some View {
    NavigationStack {
      Group {
        if let s = m.session {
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
