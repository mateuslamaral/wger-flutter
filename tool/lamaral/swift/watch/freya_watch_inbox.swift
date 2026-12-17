import Foundation

/// The phone half of the watch inbox (tool/lamaral/watch/PROTOCOL.md §6, security review W-F1/W-F2). Foundation
/// only: host-tested by test/lamaral/watch/swift/inbox_test.swift. Writes each received event string as one file with
/// temp file + atomic rename; never logs or parses the payload (W-F9).
struct FreyaWatchInbox {
  static let maxEventBytes = 16 * 1024
  static let maxFiles = 2000
  static let maxTotalBytes = 8 * 1024 * 1024

  enum Outcome: Equatable { case written(URL), tooLarge, notEvent, full, failed }

  static let eventKinds: Set<String> = ["session_open", "log_upsert", "session_close"]

  /// W-F2 shape gate before anything reaches the disk: a top-level JSON object with an integer `v` and an event
  /// `kind`. The full strict parse stays in Dart.
  static func looksLikeEvent(_ data: Data) -> Bool {
    guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let v = obj["v"] as? NSNumber, CFNumberIsFloatType(v) == false, CFGetTypeID(v) != CFBooleanGetTypeID(),
          let kind = obj["kind"] as? String else { return false }
    return eventKinds.contains(kind)
  }

  /// `<Application Support>/freya_watch`
  let root: URL
  var inbox: URL { root.appendingPathComponent("inbox", isDirectory: true) }
  var now: () -> Date = Date.init

  init(root: URL) { self.root = root }

  static func standard() -> FreyaWatchInbox? {
    guard let support = try? FileManager.default.url(
      for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    else { return nil }
    return FreyaWatchInbox(root: support.appendingPathComponent("freya_watch", isDirectory: true))
  }

  /// Creates `freya_watch/` and `inbox/`, excluded from backup (W-F1) before anything is written in them.
  func prepare() throws {
    let fm = FileManager.default
    for dir in [root, inbox] {
      if !fm.fileExists(atPath: dir.path) {
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: Self.protection)
      }
    }
    // Leftover temp files of an interrupted write (never renamed) are swept so the caps count every byte.
    for f in (try? fm.contentsOfDirectory(atPath: inbox.path)) ?? [] where f.hasPrefix(".") && f.hasSuffix(".tmp") {
      try? fm.removeItem(at: inbox.appendingPathComponent(f))
    }
    var r = root
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try r.setResourceValues(values)
  }

  static var protection: [FileAttributeKey: Any] {
    #if os(iOS)
      return [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
    #else
      return [:]
    #endif
  }

  func write(_ event: String) -> Outcome {
    let data = Data(event.utf8)
    guard data.count <= Self.maxEventBytes else { return .tooLarge }
    guard Self.looksLikeEvent(data) else { return .notEvent }
    do {
      try prepare()
      let fm = FileManager.default
      let files = try fm.contentsOfDirectory(
        at: inbox, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles])
      let total = files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
      guard files.count < Self.maxFiles, total + data.count <= Self.maxTotalBytes else { return .full }
      let millis = Int64((now().timeIntervalSince1970 * 1000).rounded())
      let name = "\(millis)-\(UUID().uuidString.lowercased()).json"
      let tmp = inbox.appendingPathComponent(".\(name).tmp")
      let dest = inbox.appendingPathComponent(name)
      guard fm.createFile(atPath: tmp.path, contents: data, attributes: Self.protection) else { return .failed }
      try fm.moveItem(at: tmp, to: dest)
      return .written(dest)
    } catch {
      return .failed
    }
  }
}
