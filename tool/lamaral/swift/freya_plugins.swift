/// Registers Freya's method channels on the main engine (AppDelegate, hook H3). Runner target only.
/// Background engines never call this. Each plugin gates its own availability.
/// Allowed imports: Flutter, ActivityKit, UIKit, WidgetKit.
enum FreyaPlugins {
  static func register(with registry: FlutterPluginRegistry) {
    // Feature lines go here, one per line, each ending in `// @feature(<name>)`.
    if #available(iOS 16.2, *), let r = registry.registrar(forPlugin: "FreyaWorkoutActivityPlugin") { FreyaWorkoutActivityPlugin.register(with: r) } // @feature(live_activity)
    if #available(iOS 16.2, *), let r = registry.registrar(forPlugin: "FreyaWidgetPlugin") { FreyaWidgetPlugin.register(with: r) } // @feature(widget)
    if let r = registry.registrar(forPlugin: "FreyaPasskeyPlugin") { FreyaPasskeyPlugin.register(with: r) } // @feature(passkeys)
    if let r = registry.registrar(forPlugin: "FreyaAppLockPlugin") { FreyaAppLockPlugin.register(with: r) } // @feature(app_lock)
    if let r = registry.registrar(forPlugin: "FreyaWatchPlugin") { FreyaWatchPlugin.register(with: r) } // @feature(watch)
  }
}
