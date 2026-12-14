/// Registers Freya's method channels on the main engine (AppDelegate, hook H3). Runner target only.
/// Background engines never call this. Each plugin gates its own availability.
/// Allowed imports: Flutter, ActivityKit, UIKit, WidgetKit.
enum FreyaPlugins {
  static func register(with registry: FlutterPluginRegistry) {
    // Feature lines go here, one per line, each ending in `// @feature(<name>)`.
  }
}
