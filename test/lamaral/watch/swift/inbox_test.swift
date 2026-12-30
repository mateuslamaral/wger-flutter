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
    // PROTOCOL §8: the watch's queued Together commands (`freya_cmd`) go to their own folder, never the importer's.
    var cmds = FreyaWatchInbox(root: root.appendingPathComponent("freya_watch"), kind: .commands)
    cmds.now = { Date(timeIntervalSince1970: 1_766_000_001) }
    let cmd = "{\"v\":2,\"kind\":\"cmd\"}"
    if case .written(let url)? = Optional(cmds.write(cmd)) {
      check(url.deletingLastPathComponent().lastPathComponent == "cmd_inbox", "IN8 commands in cmd_inbox")
      check(url.lastPathComponent.hasPrefix("1766000001000-"), "IN8 name")
    } else { check(false, "IN8 command written") }
    check(cmds.write(ev) == .notEvent, "IN9 an event is not a command")
    check(inbox.write(cmd) == .notEvent, "IN9 a command is not an event")
    check(cmds.write(String(repeating: "x", count: FreyaWatchInbox.maxEventBytes + 1)) == .tooLarge, "IN10 16 KiB cap")
    for bad in ["{\"v\":1,\"kind\":\"cmd\"}", "{\"v\":2.5,\"kind\":\"cmd\"}", "{\"v\":2,\"kind\":\"live\"}"] {
      check(FreyaWatchInbox.looksLike(Data(bad.utf8), .commands) == false, "IN11 rejects \(bad)")
    }
    let excludedRoot = (try? cmds.root.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup) ?? nil
    check(excludedRoot == true, "IN12 same excluded root (W-F1)")
    let copy = FreyaWatchContext.with([:], "freya", "{copy}")
    let live = FreyaWatchContext.with(copy, "freya_live", "{live}")
    check(live.count == 2 && live["freya"] as? String == "{copy}" && live["freya_live"] as? String == "{live}",
          "IN13 a live joins the copy in one context")
    let recopy = FreyaWatchContext.with(FreyaWatchContext.with(live, "freya_end", "{end}"), "freya", "{copy2}")
    check(recopy.count == 3 && recopy["freya"] as? String == "{copy2}" && recopy["freya_end"] as? String == "{end}",
          "IN14 a new copy keeps the live and the end")
    let cleared = FreyaWatchContext.with(FreyaWatchContext.with(recopy, "freya_live", nil), "freya_end", nil)
    check(cleared.count == 1 && cleared["freya"] as? String == "{copy2}", "IN15 nil removes a key")
    check(FreyaWatchContext.with(["freya_queue": "x", "freya": 1], "freya_live", "{l}").count == 1,
          "IN16 only the three string keys are kept")
    check(FreyaWatchContext.same(copy, FreyaWatchContext.with(FreyaWatchContext.with(copy, "freya_live", nil), "freya_end", nil)),
          "IN17 removing link keys that aren't there changes nothing")
    check(!FreyaWatchContext.same(live, FreyaWatchContext.with(live, "freya_live", nil)), "IN18 removing a live is a change")
    check(!FreyaWatchContext.same(live, FreyaWatchContext.with(live, "freya_live", "{live2}")), "IN19 a new live is a change")
    print("inbox: \(failures) failures")
    exit(failures == 0 ? 0 : 1)
  }
}
