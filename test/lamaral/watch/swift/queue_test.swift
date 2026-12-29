// sources: test/lamaral/watch/swift/harness.swift tool/lamaral/watch/FreyaWatchCore/Protocol.swift tool/lamaral/watch/FreyaWatchCore/Localizer.swift tool/lamaral/watch/FreyaWatchCore/SetFormat.swift tool/lamaral/watch/FreyaWatchCore/Session.swift tool/lamaral/watch/FreyaWatchCore/Queue.swift tool/lamaral/watch/FreyaWatchCore/Home.swift tool/lamaral/watch/FreyaWatchCore/Complication.swift
// Freya watch: event queue (persistence, ack deletes, 24 h resend with an injected clock), wipe scopes,
// inbound handling and UUID v7 (plan §3.3 "Watch side", PROTOCOL §2–§4, §12).
import Foundation

final class FakeClock {
  var now: Date
  init(_ d: Date) { now = d }
  func callAsFunction() -> Date { now }
}

func makeEvents() -> (open: WatchEvent, log1: WatchEvent, log1b: WatchEvent, log2: WatchEvent, close: WatchEvent) {
  let ids = FakeIDs()
  let c = basicCopy()
  let t0 = iso("2026-12-17T12:00:00.000Z")
  var (s, open) = try! SessionEngine.start(copy: c, dayId: 11, now: t0, ids: ids.next)
  SessionEngine.select(&s, index: 1)
  let log1 = SessionEngine.log(&s, values: SetValues(reps: 8, weight: 60), now: t0 + 60, ids: ids.next)
  SessionEngine.skipRest(&s)
  let log2 = SessionEngine.log(&s, values: SetValues(reps: 8, weight: 60), now: t0 + 200, ids: ids.next)
  SessionEngine.select(&s, index: 1)
  let log1b = SessionEngine.log(&s, values: SetValues(reps: 9, weight: 60), now: t0 + 300, ids: ids.next)
  let close = SessionEngine.end(&s, now: t0 + 900)
  return (open, log1, log1b, log2, close)
}

@main
struct QueueTests {
  static func main() {
    let ev = makeEvents()
    let t0 = iso("2026-12-17T12:00:00.000Z")

    run("enqueue: one entry per id, a higher rev supersedes") {
      var q = EventQueue()
      try q.enqueue(ev.open, ownerName: "Ana", now: t0)
      try q.enqueue(ev.log1, ownerName: nil, now: t0)
      try q.enqueue(ev.log2, ownerName: nil, now: t0)
      check(q.entries.count == 3 && q.pendingLogs == 2, "3 entries, 2 sets")
      try q.enqueue(ev.log1b, ownerName: nil, now: t0)
      check(q.entries.count == 3 && q.entries.first { $0.id == ev.log1.id }?.rev == 2, "rev 2 replaced rev 1")
      try q.enqueue(ev.log1, ownerName: nil, now: t0)
      check(q.entries.first { $0.id == ev.log1.id }?.rev == 2, "a late lower rev does not replace")
      try q.enqueue(ev.close, ownerName: nil, now: t0)
      check(q.entries.count == 3 && q.unconfirmedClosedSessions == 1, "close supersedes open (same id)")
      check(q.owner == "7@3f2a9c1e" && q.ownerName == "Ana", "owner kept")
      let e = q.entries.first { $0.id == ev.log1.id }!
      check((try? JSONDecoder().decode(WatchEvent.self, from: Data(e.json.utf8))) == ev.log1b, "stored json is the event")
    }

    run("acks delete only entries with acked rev >= queued rev") {
      var q = EventQueue()
      try q.enqueue(ev.open, ownerName: "Ana", now: t0)
      try q.enqueue(ev.log1b, ownerName: nil, now: t0)
      try q.enqueue(ev.log2, ownerName: nil, now: t0)
      check(q.applyAcks([Ack(id: ev.log1.id, rev: 1)]) == 0, "rev 1 ack keeps rev 2")
      check(q.applyAcks([Ack(id: ev.log1.id, rev: 2), Ack(id: ev.log2.id, rev: 3)]) == 2, "both deleted")
      check(q.applyAcks([Ack(id: "0193f1a2-ffff-7fff-8fff-ffffffffffff", rev: 1)]) == 0, "unknown id ignored")
      check(q.entries.map(\.id) == [ev.open.id], "session_open left")
      try q.enqueue(ev.close, ownerName: nil, now: t0)
      check(q.applyAcks([Ack(id: ev.open.id, rev: 1)]) == 0, "open ack does not delete the close (rev 2)")
      check(q.applyAcks([Ack(id: ev.open.id, rev: 2)]) == 1 && q.isEmpty && q.owner == nil, "empty, owner cleared")
    }

    run("W-F1: store directories are excluded from backup") {
      let dir = temporaryDirectory().appendingPathComponent("freya_watch", isDirectory: true)
      _ = try FileStore(directory: dir)
      check(try dir.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true, "excluded")
    }

    run("QueueStore persists across launches (temp + rename, no stray files)") {
      let dir = temporaryDirectory()
      let clock = FakeClock(t0)
      let store = try FileStore(directory: dir)
      let a = QueueStore(store: store, clock: clock.callAsFunction)
      try a.enqueue(ev.open, ownerName: "Ana")
      try a.enqueue(ev.log1, ownerName: nil)
      let b = QueueStore(store: try FileStore(directory: dir), clock: clock.callAsFunction)
      check(b.queue == a.queue && b.queue.entries.count == 2, "reloaded")
      let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
      check(files == [QueueStore.fileName], "only queue.json", "\(files)")
      try b.applyAcks([Ack(id: ev.log1.id, rev: 1)])
      let c = QueueStore(store: try FileStore(directory: dir), clock: clock.callAsFunction)
      check(c.queue.entries.map(\.id) == [ev.open.id], "ack persisted")
      try c.applyAcks([Ack(id: ev.open.id, rev: 1)])
      check(!store.exists(QueueStore.fileName), "empty queue deletes the file")
    }

    run("24 h resend with an injected clock") {
      let clock = FakeClock(t0)
      let q = QueueStore(store: try FileStore(directory: temporaryDirectory()), clock: clock.callAsFunction)
      try q.enqueue(ev.open, ownerName: "Ana")
      clock.now = t0 + 3600
      try q.enqueue(ev.log1, ownerName: nil)
      clock.now = t0 + 24 * 3600 - 1
      check(try q.dueForResend().isEmpty, "nothing before 24 h")
      clock.now = t0 + 24 * 3600
      check(try q.dueForResend().map(\.id) == [ev.open.id], "open due at 24 h")
      check(try q.dueForResend().isEmpty, "not twice")
      clock.now = t0 + 25 * 3600
      check(try q.dueForResend().map(\.id) == [ev.log1.id], "log due 24 h after its send")
      clock.now = t0 + 48 * 3600
      check(try q.dueForResend().map(\.id) == [ev.open.id], "re-sent again after another 24 h")
    }

    run("wipe all deletes the queue; routine keeps it") {
      let q = QueueStore(store: try FileStore(directory: temporaryDirectory()))
      try q.enqueue(ev.log1, ownerName: "Ana")
      try q.wipe(.routine)
      check(q.queue.entries.count == 1, "routine keeps")
      try q.wipe(.all)
      check(q.queue.isEmpty, "all deletes")
      check(WipePlan(.routine) == WipePlan(.routine) && WipePlan(.routine).deleteCopy && WipePlan(.routine).deleteSnapshot
            && !WipePlan(.routine).deleteQueue && !WipePlan(.routine).endSessionDiscarding, "routine plan")
      check(WipePlan(.all).deleteCopy && WipePlan(.all).deleteSnapshot && WipePlan(.all).deleteQueue
            && WipePlan(.all).endSessionDiscarding, "all plan")
    }

    run("Desligar relógio: a full wipe keeps a queue larger than the count the phone showed") {
      func wiped(_ w: WipeCommand) throws -> (InboundEffect, Int) {
        var d = WatchData()
        var q = EventQueue()
        _ = try q.enqueue(ev.open, ownerName: "Ana", now: t0)
        _ = try q.enqueue(ev.log1, ownerName: "Ana", now: t0)
        let effect = d.receive(.wipe(w), queue: &q, sessionRunning: false)
        check(d.copy == nil && d.meta.wiped, "the copy goes either way")
        return (effect, q.entries.count)
      }
      var keep = WipePlan(.all); keep.deleteQueue = false; keep.endSessionDiscarding = false
      check(try wiped(WipeCommand(scope: .all, notOptedIn: true, unsent: 0)) == (.wiped(keep), 2),
            "2 waiting, the phone showed 0: kept, transfers not cancelled, a running workout goes on")
      check(try wiped(WipeCommand(scope: .all, notOptedIn: true, unsent: 2)) == (.wiped(WipePlan(.all)), 0),
            "the phone showed them all: deleted")
      check(try wiped(WipeCommand(scope: .all)) == (.wiped(WipePlan(.all)), 0), "no count (logout, older phone): deleted")
      check(try wiped(WipeCommand(scope: .routine, unsent: 0)) == (.wiped(WipePlan(.routine)), 2), "routine keeps anyway")
    }

    run("inbound: copy applies acks, defers mid-session, ignores stale copies") {
      var d = WatchData()
      var q = EventQueue()
      let c = basicCopy()
      var acked = EventQueue()
      try acked.enqueue(ev.log1, ownerName: "Ana", now: t0)
      q = acked
      check(d.receive(.copy(c), queue: &q, sessionRunning: false) == .copyApplied, "applied")
      check(d.copy == c && d.meta.lastAckAt == c.lastAckAt && !d.meta.wiped, "stored")
      var newer = c
      newer.updatedAt = c.updatedAt + 3600
      newer.acked = [Ack(id: ev.log1.id, rev: 1)]
      check(d.receive(.copy(newer), queue: &q, sessionRunning: true) == .copyDeferred, "deferred mid-session")
      check(d.copy == c && d.pendingCopy == newer && q.isEmpty, "frozen copy kept, acks applied now")
      check(d.receive(.copy(c), queue: &q, sessionRunning: false) == .ignored, "older copy ignored (stale guard)")
      check(d.applyPendingCopy() && d.copy == newer && d.pendingCopy == nil, "applied after Encerrar")
      var older = AckCommandFixture.make(lastAckAt: iso("2026-12-01T00:00:00.000Z"))
      older.review = 1
      _ = d.receive(.ack(older), queue: &q, sessionRunning: false)
      check(d.meta.lastAckAt == c.lastAckAt && d.meta.review == 1, "lastAckAt only moves forward; review taken")
    }

    run("inbound: wipe scopes") {
      var d = WatchData()
      var q = EventQueue()
      try q.enqueue(ev.log1, ownerName: "Ana", now: t0)
      _ = d.receive(.copy(basicCopy()), queue: &q, sessionRunning: false)
      check(d.receive(.wipe(WipeCommand(scope: .routine)), queue: &q, sessionRunning: false) == .wiped(WipePlan(.routine)), "routine")
      check(d.copy == nil && d.meta.wiped && q.entries.count == 1, "copy gone, queue kept")
      _ = d.receive(.copy(basicCopy()), queue: &q, sessionRunning: false)
      check(!d.meta.wiped, "a new copy clears the wiped state")
      _ = d.receive(.wipe(WipeCommand(scope: .all)), queue: &q, sessionRunning: true)
      check(d.copy == nil && d.pendingCopy == nil && q.isEmpty && d.meta.wiped, "all: queue gone too")
      _ = d.receive(.wipe(WipeCommand(scope: .routine, notOptedIn: true)), queue: &q, sessionRunning: false)
      check(d.meta.wiped && d.meta.notOptedIn, "routine wipe, not opted in")
      _ = d.receive(.wipe(WipeCommand(scope: .routine)), queue: &q, sessionRunning: false)
      check(d.meta.wiped && !d.meta.notOptedIn, "a plain wipe (logout) clears it")
      _ = d.receive(.wipe(WipeCommand(scope: .routine, notOptedIn: true)), queue: &q, sessionRunning: false)
      _ = d.receive(.copy(basicCopy()), queue: &q, sessionRunning: false)
      check(!d.meta.wiped && !d.meta.notOptedIn, "a copy clears both")
      _ = d.receive(.wipe(WipeCommand(scope: .all, notOptedIn: true)), queue: &q, sessionRunning: false)
      check(d.meta.wiped && d.meta.notOptedIn && q.isEmpty, "all, not opted in")
      let m = try JSONDecoder().decode(WatchMeta.self, from: try JSONEncoder().encode(d.meta))
      check(m.notOptedIn && m.wiped, "meta round trip keeps it")
      let old = try JSONDecoder().decode(WatchMeta.self, from: Data(#"{"wiped":true}"#.utf8))
      check(old.wiped && !old.notOptedIn, "an old meta file without the key")
    }

    run("re-transfer after activation: entries WatchConnectivity does not hold") {
      var q = EventQueue()
      try q.enqueue(ev.open, ownerName: "Ana", now: t0)
      try q.enqueue(ev.log1, ownerName: nil, now: t0)
      try q.enqueue(ev.log2, ownerName: nil, now: t0)
      let held: Set<String> = [q.entries[1].json]
      check(q.notOutstanding(held).map(\.id) == [ev.open.id, ev.log2.id], "missing ones")
      check(q.notOutstanding(Set(q.entries.map(\.json))).isEmpty, "all held → none")
    }

    run("UUID v7: format, version, variant, monotonic within and across ms") {
      let clock = FakeClock(t0)
      let g = UUIDv7Generator(clock: clock.callAsFunction)
      var last = ""
      var ok = true
      for i in 0..<5000 {
        if i % 1000 == 999 { clock.now = clock.now + 0.001 }
        if i == 2500 { clock.now = clock.now - 5 }  // clock steps back: still increasing
        let id = g.next()
        if !FreyaID.isValid(id) { check(false, "format", id); ok = false; break }
        if !(id > last) { check(false, "monotonic", "\(last) !< \(id)"); ok = false; break }
        last = id
      }
      check(ok, "5000 ids")
      let first = UUIDv7Generator(clock: { iso("2026-12-17T12:00:00.000Z") }).next()
      let ms = UInt64(first.replacingOccurrences(of: "-", with: "").prefix(12), radix: 16)!
      check(ms == UInt64(iso("2026-12-17T12:00:00.000Z").timeIntervalSince1970 * 1000), "48-bit ms timestamp")
      check(Set((0..<200).map { _ in UUIDv7Generator().next() }).count == 200, "unique across generators")
    }

    finish()
  }
}

enum AckCommandFixture {
  static func make(lastAckAt: Date) -> AckCommand {
    guard case .ack(var a)? = try? Inbound.parse(fixture("ack")) else { fatalError("ack fixture") }
    a.lastAckAt = lastAckAt
    return a
  }
}
