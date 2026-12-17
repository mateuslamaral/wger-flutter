/// Work that must run in application(_:didFinishLaunchingWithOptions:) before the Flutter engine starts (hook H8),
/// e.g. activating WCSession so watch transfers that arrive on a background, scene-less launch reach the disk.
/// Runner target only. Must be fast and must not touch Flutter.
enum FreyaEarlyLaunch {
  static func run() {
    // Feature lines go here, one per line, each ending in `// @feature(<name>)`.
    FreyaWatchBridge.shared.activate() // @feature(watch)
  }
}
