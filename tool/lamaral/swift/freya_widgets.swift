/// Freya's widgets and Live Activities, listed after WgerRestWidget in the bundle (hook H4). Extension target only.
/// iOS 17+ members are gated here with `if #available(iOS 17.0, *) { … }`.
/// Allowed imports: SwiftUI, WidgetKit, ActivityKit, AppIntents.
enum FreyaWidgets {
  @MainActor @WidgetBundleBuilder
  static var all: some Widget {
    // Feature lines go here, one per line, each ending in `// @feature(<name>)`.
    FreyaWorkoutWidget() // @feature(live_activity)
    FreyaTodayWidgets.all // @feature(widget)
  }
}
