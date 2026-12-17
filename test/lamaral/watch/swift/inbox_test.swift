// sources: tool/lamaral/swift/watch/freya_watch_inbox.swift
import Foundation

@main
enum InboxTest {
  static var failures = 0
  static func check(_ c: Bool, _ name: String) { print((c ? "PASS " : "FAIL ") + name); if !c { failures += 1 } }

  static func main() {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("freya-inbox-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    var inbox = FreyaWatchInbox(root: root.appendingPathComponent("freya_watch"))
    inbox.now = { Date(timeIntervalSince1970: 1_766_000_000) }
    let ev = "{\"v\":1,\"kind\":\"log_upsert\"}"
    if case .written(let url)? = Optional(inbox.write(ev)) {
      check(url.lastPathComponent.hasPrefix("1766000000000-") && url.pathExtension == "json", "IN1 name")
      check((try? String(contentsOf: url, encoding: .utf8)) == ev, "IN2 bytes as received")
    } else { check(false, "IN1 written") }
    let excluded = (try? inbox.root.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup) ?? nil
    check(excluded == true, "IN3 excluded from backup (W-F1)")
    check(inbox.write(String(repeating: "x", count: FreyaWatchInbox.maxEventBytes + 1)) == .tooLarge, "IN4 16 KiB cap")
    let files = (try? FileManager.default.contentsOfDirectory(atPath: inbox.inbox.path)) ?? []
    check(files.filter { $0.hasPrefix(".") }.isEmpty, "IN5 no temp files left")
    for _ in 0..<(FreyaWatchInbox.maxFiles - 1) { _ = inbox.write(ev) }
    check(inbox.write(ev) == .full, "IN6 2000-file cap")
    for bad in ["{}", "[]", "{\"v\":\"1\",\"kind\":\"log_upsert\"}", "{\"v\":1.5,\"kind\":\"log_upsert\"}",
                "{\"v\":true,\"kind\":\"log_upsert\"}", "{\"v\":1,\"kind\":\"copy\"}", "not json"] {
      check(FreyaWatchInbox.looksLikeEvent(Data(bad.utf8)) == false, "IN7 rejects \(bad)")
    }
    print("inbox: \(failures) failures")
    exit(failures == 0 ? 0 : 1)
  }
}
