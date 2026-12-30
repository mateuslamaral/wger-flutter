import Foundation

/// The phone half of the watch inbox (tool/lamaral/watch/PROTOCOL.md §6, §8; security review W-F1/W-F2). Foundation
/// only: host-tested by test/lamaral/watch/swift/inbox_test.swift. Writes each received event string as one file with
/// temp file + atomic rename; never logs or parses the payload (W-F9). Two folders: `inbox/` for the importer's
/// events, `cmd_inbox/` for the watch's queued Together commands (gym mode's, never the importer's).
struct FreyaWatchInbox {
  static let maxEventBytes = 16 * 1024
  static let maxFiles = 2000
  static let maxTotalBytes = 8 * 1024 * 1024

  enum Outcome: Equatable { case written(URL), tooLarge, notEvent, full, failed }

  /// v1 events (the importer's) or v2 `cmd` (PROTOCOL §8).
  enum Kind { case events, commands }

  static let eventKinds: Set<String> = ["session_open", "log_upsert", "session_close"]

  /// W-F2 shape gate before anything reaches the disk: a top-level JSON object with an integer `v` and an event
  /// `kind`. The full strict parse stays in Dart.
  static func looksLikeEvent(_ data: Data) -> Bool { looksLike(data, .events) }

  /// The same gate for a folder: events are `v` 1 with an event kind, commands `v` 2 with kind `cmd`.
  static func looksLike(_ data: Data, _ kind: Kind) -> Bool {
    guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let v = obj["v"] as? NSNumber, CFNumberIsFloatType(v) == false, CFGetTypeID(v) != CFBooleanGetTypeID(),
          let k = obj["kind"] as? String else { return false }
    switch kind {
    case .events: return eventKinds.contains(k)
    case .commands: return v.intValue == 2 && k == "cmd"
    }
  }

  /// `<Application Support>/freya_watch`
  let root: URL
  let kind: Kind
  /// The folder this writer fills: `inbox/` or `cmd_inbox/`.
  var inbox: URL { root.appendingPathComponent(kind == .events ? "inbox" : "cmd_inbox", isDirectory: true) }
  var now: () -> Date = Date.init

  init(root: URL, kind: Kind = .events) { self.root = root; self.kind = kind }

  static func standard(_ kind: Kind = .events) -> FreyaWatchInbox? {
    guard let support = try? FileManager.default.url(
      for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    else { return nil }
    return FreyaWatchInbox(root: support.appendingPathComponent("freya_watch", isDirectory: true), kind: kind)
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
    guard Self.looksLike(data, kind) else { return .notEvent }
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

/// PROTOCOL §8: the application context holds the copy (`freya`) and, in Together, the latest `live` and `end`
/// (`freya_live`, `freya_end`). Each update replaces the whole dictionary, so every one sends them all: this sets one
/// key (nil removes it) and keeps the others. Nothing but these three string keys is kept.
enum FreyaWatchContext {
  static let keys: Set<String> = ["freya", "freya_live", "freya_end"]

  static func with(_ base: [String: Any], _ key: String, _ value: String?) -> [String: Any] {
    var out = base.filter { keys.contains($0.key) && $0.value is String }
    out[key] = value
    return out
  }

  /// Whether [next] holds the same Freya keys and strings as [base] (then no update is sent: an unchanged context still
  /// wakes the watch, and the switch-off cleanup runs at every launch).
  static func same(_ base: [String: Any], _ next: [String: Any]) -> Bool {
    let a = base.filter { keys.contains($0.key) && $0.value is String }
    return a.count == next.count && next.allSatisfy { (a[$0.key] as? String) == ($0.value as? String) }
  }
}
