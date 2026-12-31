// sources: test/lamaral/watch/swift/harness.swift tool/lamaral/watch/FreyaWatchCore/Protocol.swift tool/lamaral/watch/FreyaWatchCore/Localizer.swift tool/lamaral/watch/FreyaWatchCore/SetFormat.swift tool/lamaral/watch/FreyaWatchCore/Session.swift tool/lamaral/watch/FreyaWatchCore/Queue.swift tool/lamaral/watch/FreyaWatchCore/Home.swift tool/lamaral/watch/FreyaWatchCore/Complication.swift
// Freya watch: strict protocol parse (copy, wipe, ack) and event encoding against the golden files
// (tool/lamaral/watch/PROTOCOL.md, plan §12). Prints PASS <name> per case; exit 1 on failure.
import Foundation

/// Mutates the fixture JSON and returns whether Inbound.parse rejects it.
func rejects(_ name: String, _ mutate: (NSMutableDictionary) -> Void) -> Bool {
  let d = jsonObject(fixture(name)).mutableCopy() as! NSMutableDictionary
  // deep mutable copy
  let data = try! JSONSerialization.data(withJSONObject: d)
  let m = try! JSONSerialization.jsonObject(with: data, options: [.mutableContainers]) as! NSMutableDictionary
  mutate(m)
  let s = String(decoding: try! JSONSerialization.data(withJSONObject: m), as: UTF8.self)
  return (try? Inbound.parse(s)) == nil
}

func firstPage(_ m: NSMutableDictionary) -> NSMutableDictionary {
  ((m["days"] as! NSMutableArray)[0] as! NSMutableDictionary)["pages"].map { ($0 as! NSMutableArray)[0] as! NSMutableDictionary }!
}

@main
struct ProtocolTests {
  static func main() {
    run("copy_basic parses with every field") {
      let c = basicCopy()
      check(c.owner == "7@3f2a9c1e" && c.ownerName == "Ana", "owner")
      check(c.updatedAt == iso("2026-12-17T10:00:00.000Z"), "updatedAt")
      check(c.routine == RoutineRef(id: 3, name: "Hipertrofia"), "routine")
      check(c.days.count == 2 && c.days[0].pages.count == 12 && c.days[1].isRest, "days")
      check(c.today?.dayId == 11 && c.todayDay?.name == "Treino A", "today")
      check(c.week == Week(done: 2, target: 4) && c.days7.count == 7 && c.days7[1].dayName == nil, "week/days7")
      check(c.plateStep == 2.5 && c.units.reps.count == 8 && c.units.weight.count == 6, "units")
      check(c.acked == [Ack(id: "0193f0aa-1111-7222-8333-444455556666", rev: 1)], "acked")
      check(c.lastAckAt == iso("2026-12-16T21:02:00.000Z") && c.review == 0, "lastAckAt/review")
      let p = c.days[0].pages[1]
      check(p.key == "102:1" && p.reps == 8 && p.repsMax == 10 && p.weight == 60 && p.rir == 2 && p.restSeconds == 90, "page")
      check(c.days[0].pages[0].isWarmup, "warmup page")
    }

    run("copy re-encodes to the golden shape") {
      let c = basicCopy()
      let enc = JSONEncoder()
      let again = String(decoding: try enc.encode(c), as: UTF8.self)
      check(jsonObject(again) == jsonObject(fixture("copy_basic")), "round trip differs")
    }

    run("wipe all / routine parse") {
      check(try Inbound.parse(fixture("wipe_all")) == .wipe(WipeCommand(scope: .all)), "all")
      check(try Inbound.parse(fixture("wipe_routine")) == .wipe(WipeCommand(scope: .routine)), "routine")
      check((try? Inbound.parse(#"{"v":1,"kind":"wipe","reason":"logout"}"#)) == nil, "old `reason` shape rejected")
      check(try Inbound.parse(fixture("wipe_routine_optin")) == .wipe(WipeCommand(scope: .routine, notOptedIn: true)),
            "routine, not opted in (device check 2026122802)")
      check((try? Inbound.parse(#"{"v":1,"kind":"wipe","scope":"routine","optIn":true}"#)) == nil, "optIn:true is not a wipe")
      check(try Inbound.parse(fixture("wipe_all_optin"))
            == .wipe(WipeCommand(scope: .all, notOptedIn: true)), "all, not opted in (Desligar relógio)")
      check((try? Inbound.parse(#"{"v":1,"kind":"wipe","scope":"routine","optIn":null}"#)) == nil, "optIn null refused")
      check((try? Inbound.parse(#"{"v":1,"kind":"wipe","scope":"routine","optIn":0}"#)) == nil, "optIn 0 refused")
      let w = WipeCommand(scope: .routine, notOptedIn: true)
      check(try Inbound.parse(String(decoding: try JSONEncoder().encode(w), as: UTF8.self)) == .wipe(w), "round trip")
      check((try? Inbound.parse(#"{"v":1,"kind":"wipe","scope":"everything"}"#)) == nil, "unknown scope rejected")
      check(try Inbound.parse(fixture("wipe_all_optin_unsent"))
            == .wipe(WipeCommand(scope: .all, notOptedIn: true, unsent: 0)), "Desligar relógio to a reporting watch")
      check((try? Inbound.parse(#"{"v":1,"kind":"wipe","scope":"all","unsent":-1}"#)) == nil, "negative unsent refused")
      check((try? Inbound.parse(#"{"v":1,"kind":"wipe","scope":"all","unsent":null}"#)) == nil, "null unsent refused")
      check((try? Inbound.parse(#"{"v":1,"kind":"wipe","scope":"all","unsent":"0"}"#)) == nil, "string unsent refused")
      let u = WipeCommand(scope: .all, notOptedIn: true, unsent: 0)
      check(try jsonObject(String(decoding: JSONEncoder().encode(u), as: UTF8.self)) == jsonObject(fixture("wipe_all_optin_unsent")),
            "encodes as the fixture")
      let report = try JSONEncoder().encode(QueueReport(count: 2))
      check(jsonObject(String(decoding: report, as: UTF8.self)) == jsonObject(fixture("queue_report")), "queue report encodes")
      check(try JSONDecoder().decode(QueueReport.self, from: Data(fixture("queue_report").utf8)) == QueueReport(count: 2),
            "queue report parses")
      check((try? JSONDecoder().decode(QueueReport.self, from: Data(#"{"v":1,"kind":"queue","count":-1}"#.utf8))) == nil,
            "negative count refused")
    }

    run("ack parses") {
      guard case .ack(let a) = try Inbound.parse(fixture("ack")) else { check(false, "kind"); return }
      check(a.acked == [Ack(id: "0193f1a2-7b40-7a11-9b22-0c0d0e0f1011", rev: 1)], "acked")
      check(a.lastAckAt == iso("2026-12-17T13:00:00.000Z") && a.review == 0, "fields")
    }

    run("WC dictionary wrapper") {
      check((try? Inbound.parse(message: ["freya": fixture("ack")])) != nil, "freya key")
      check((try? Inbound.parse(message: ["freya": fixture("ack"), "x": 1])) == nil, "extra WC key rejected")
      check((try? Inbound.parse(message: ["other": fixture("ack")])) == nil, "wrong WC key rejected")
    }

    run("strict: extra keys rejected at every level") {
      check(rejects("copy_basic") { $0["extra"] = 1 }, "top level")
      check(rejects("copy_basic") { ($0["routine"] as! NSMutableDictionary)["x"] = 1 }, "routine")
      check(rejects("copy_basic") { firstPage($0)["note"] = "x" }, "page")
      check(rejects("copy_basic") { (($0["days"] as! NSMutableArray)[0] as! NSMutableDictionary)["x"] = 1 }, "day")
      check(rejects("copy_basic") { ($0["week"] as! NSMutableDictionary)["x"] = 1 }, "week")
      check(rejects("copy_basic") { (($0["days7"] as! NSMutableArray)[0] as! NSMutableDictionary)["x"] = 1 }, "days7")
      check(rejects("copy_basic") {
        ((($0["units"] as! NSMutableDictionary)["reps"] as! NSMutableArray)[0] as! NSMutableDictionary)["x"] = 1
      }, "unit")
      check(rejects("copy_basic") { ($0["units"] as! NSMutableDictionary)["x"] = [] }, "units")
      check(rejects("copy_basic") { (($0["acked"] as! NSMutableArray)[0] as! NSMutableDictionary)["x"] = 1 }, "acked")
      check(rejects("ack") { $0["x"] = 1 }, "ack top")
      check(rejects("wipe_all") { $0["x"] = 1 }, "wipe top")
    }

    run("strict: types, bounds and required keys") {
      check(rejects("copy_basic") { $0.removeObject(forKey: "week") }, "missing week")
      check(rejects("copy_basic") { firstPage($0).removeObject(forKey: "exerciseName") }, "missing exerciseName")
      check(rejects("copy_basic") { $0["v"] = 2 }, "v 2")
      check(rejects("copy_basic") { $0["review"] = "0" }, "string for int")
      check(rejects("copy_basic") { firstPage($0)["reps"] = "12" }, "string for number")
      check(rejects("copy_basic") { firstPage($0)["isSuperset"] = 0 }, "int for bool")
      check(rejects("copy_basic") { $0["ownerName"] = String(repeating: "a", count: 65) }, "ownerName > 64")
      check(!rejects("copy_basic") { $0["ownerName"] = String(repeating: "a", count: 64) }, "ownerName 64 ok")
      check(rejects("copy_basic") { firstPage($0)["exerciseName"] = String(repeating: "x", count: 121) }, "name > 120")
      check(rejects("copy_basic") { $0["updatedAt"] = "2026-12-17T10:00:00Z" }, "date without ms")
      check(rejects("copy_basic") { (($0["acked"] as! NSMutableArray)[0] as! NSMutableDictionary)["id"] = "abc" },
            "bad uuid")
      check(rejects("copy_basic") { $0["owner"] = "ana" }, "bad owner")
      check(rejects("copy_basic") { $0["kind"] = "wipe" }, "kind mismatch")
      check(!rejects("copy_basic") { $0["routine"] = NSNull(); $0["today"] = NSNull() }, "nullable objects")
      check(!rejects("copy_basic") { $0.removeObject(forKey: "lastAckAt") }, "optional key absent")
      let huge = fixture("copy_basic").replacingOccurrences(of: "\"plateStep\": 2.5", with: "\"plateStep\": 1e999")
      check((try? Inbound.parse(huge)) == nil, "non-finite number rejected")
      check((try? Inbound.parse("not json")) == nil, "garbage")
    }

    run("review fixes: set type, duplicate keys/days, ack lastAckAt, 64 KiB cap") {
      check(rejects("copy_basic") { firstPage($0)["type"] = "superslow" }, "unknown set type")
      check(!rejects("copy_basic") { firstPage($0)["type"] = "dropset" }, "known set type")
      check(rejects("copy_basic") {
        let pages = (($0["days"] as! NSMutableArray)[0] as! NSMutableDictionary)["pages"] as! NSMutableArray
        (pages[1] as! NSMutableDictionary)["key"] = (pages[0] as! NSDictionary)["key"]
      }, "duplicate page key")
      check(rejects("copy_basic") {
        let days = $0["days"] as! NSMutableArray
        (days[1] as! NSMutableDictionary)["dayId"] = (days[0] as! NSDictionary)["dayId"]
      }, "duplicate dayId")
      check(rejects("ack") { $0.removeObject(forKey: "lastAckAt") }, "ack without lastAckAt")
      check(!rejects("ack") { $0["lastAckAt"] = NSNull() }, "ack with null lastAckAt accepted (no uploaded row yet)")
      let nullAck = jsonObject(fixture("ack")).mutableCopy() as! NSMutableDictionary
      nullAck["lastAckAt"] = NSNull()
      let nullAckJSON = String(decoding: try JSONSerialization.data(withJSONObject: nullAck), as: UTF8.self)
      if case .ack(let a)? = try? Inbound.parse(nullAckJSON) {
        check(a.lastAckAt == nil, "null lastAckAt decodes to nil")
        var data = WatchData(); var q = EventQueue()
        data.meta.lastAckAt = iso("2026-12-16T10:00:00.000Z")
        _ = data.receive(.ack(a), queue: &q, sessionRunning: false)
        check(data.meta.lastAckAt == iso("2026-12-16T10:00:00.000Z"), "a null ack never clears lastAckAt")
        check(String(decoding: try JSONEncoder().encode(a), as: UTF8.self).contains("\"lastAckAt\":null"), "re-encodes as null")
      } else { check(false, "null-lastAckAt ack parses") }
      check(!rejects("copy_basic") { firstPage($0)["restSeconds"] = 5000 }, "rest > 1 h does not drop the copy")
      let longRest = jsonObject(fixture("copy_basic"))
      let lr = try JSONSerialization.jsonObject(with: JSONSerialization.data(withJSONObject: longRest), options: .mutableContainers) as! NSMutableDictionary
      firstPage(lr)["restSeconds"] = 5000
      if case .copy(let c)? = try? Inbound.parse(String(decoding: try JSONSerialization.data(withJSONObject: lr), as: UTF8.self)) {
        check(c.days[0].pages[0].restSeconds == nil, "out-of-range rest → null")
      } else { check(false, "copy with a long rest parses") }
      let base = fixture("copy_basic")
      let n = base.utf8.count
      let atCap = base + String(repeating: " ", count: Inbound.maxBytes - n)
      check(atCap.utf8.count == 65536 && (try? Inbound.parse(atCap)) != nil, "exactly 64 KiB accepted")
      check((try? Inbound.parse(atCap + " ")) == nil, "64 KiB + 1 byte rejected")
    }

    run("events: fixtures parse and re-encode identically") {
      for name in ["event_session_open", "event_log_upsert", "event_session_close"] {
        let e = try JSONDecoder().decode(WatchEvent.self, from: Data(fixture(name).utf8))
        check(jsonObject(try e.json()) == jsonObject(fixture(name)), name)
      }
    }

    run("events: built from values equal the golden files") {
      let sid = "0193f1a2-7b00-7c3d-8e4f-1a2b3c4d5e6f", lid = "0193f1a2-7b40-7a11-9b22-0c0d0e0f1011"
      var session = SessionRecord(id: sid, routineId: 3, dayId: 11, iteration: 2, start: iso("2026-12-17T12:00:00.000Z"), rev: 1)
      let open = WatchEvent(kind: .sessionOpen, owner: "7@3f2a9c1e", id: sid, sentAt: iso("2026-12-17T12:00:01.000Z"),
                            session: session, log: nil)
      check(jsonObject(try open.json()) == jsonObject(fixture("event_session_open")), "open")
      let log = LogRecord(id: lid, sessionId: sid, pageKey: "102:1", slotEntryId: 102, exerciseId: 45, routineId: 3,
                          iteration: 2, repetitions: 10, repetitionsTarget: 8, repetitionsUnitId: 1, weight: 62.5,
                          weightTarget: 60, weightUnitId: 1, rir: 2, rirTarget: 2, date: iso("2026-12-17T12:05:00.000Z"), rev: 1)
      let up = WatchEvent(kind: .logUpsert, owner: "7@3f2a9c1e", id: lid, sentAt: iso("2026-12-17T12:05:01.000Z"),
                          session: session, log: log)
      check(jsonObject(try up.json()) == jsonObject(fixture("event_log_upsert")), "log_upsert")
      check(up.rev == 1, "log rev")
      session.end = iso("2026-12-17T12:48:00.000Z"); session.rev = 2
      let close = WatchEvent(kind: .sessionClose, owner: "7@3f2a9c1e", id: sid, sentAt: iso("2026-12-17T12:48:01.000Z"),
                             session: session, log: nil)
      check(jsonObject(try close.json()) == jsonObject(fixture("event_session_close")), "close")
      check(close.rev == 2, "close rev")
      check(close.userInfo.keys.sorted() == ["freya_event"], "userInfo key")
    }

    run("events: the state machine emits the golden shapes") {
      let ids = FakeIDs()
      let c = basicCopy()
      var (s, open) = try SessionEngine.start(copy: c, dayId: 11, now: iso("2026-12-17T12:00:00.000Z"), ids: ids.next)
      check(allKeys(jsonObject(try open.json())) == allKeys(jsonObject(fixture("event_session_open"))), "open keys")
      SessionEngine.select(&s, index: 1)
      let up = SessionEngine.log(&s, values: SetValues(reps: 10, weight: 62.5, rir: 2), now: iso("2026-12-17T12:05:00.000Z"),
                                 ids: ids.next)
      let mine = jsonObject(try up.json()), gold = jsonObject(fixture("event_log_upsert"))
      check(allKeys(mine) == allKeys(gold), "log keys")
      let ml = mine["log"] as! NSDictionary, gl = gold["log"] as! NSDictionary
      for k in ["pageKey", "slotEntryId", "exerciseId", "routineId", "iteration", "repetitions", "repetitionsTarget",
                "repetitionsUnitId", "weight", "weightTarget", "weightUnitId", "rir", "rirTarget", "date", "rev"] {
        check(ml[k] as? NSObject == gl[k] as? NSObject, "log.\(k)", "\(String(describing: ml[k])) vs \(String(describing: gl[k]))")
      }
      check((mine["session"] as! NSDictionary)["start"] as? String == "2026-12-17T12:00:00.000Z", "session start")
      let close = SessionEngine.end(&s, now: iso("2026-12-17T12:48:00.000Z"))
      check(allKeys(jsonObject(try close.json())) == allKeys(jsonObject(fixture("event_session_close"))), "close keys")
      check(close.session.rev == 2 && close.log == nil, "close rev 2")
      // strict decode of what we emit
      check((try? JSONDecoder().decode(WatchEvent.self, from: Data(try up.json().utf8))) == up, "own output parses")
    }

    run("the watch's whole context: its queue report, freya_follow and freya_led (an older app lacks them)") {
      let c = try WatchContextReport.context(count: 3)
      check(Set(c.keys) == ["freya_queue", "freya_follow", "freya_led"], "the three keys, nothing else")
      check(c["freya_follow"] as? String == "1", "the value the phone checks, never changed (step 5 plan)")
      check(c["freya_led"] as? String == "1", "step 5: this watch applies the phone's commands to its own workout")
      let q = try JSONDecoder().decode(QueueReport.self, from: Data((c["freya_queue"] as! String).utf8))
      check(q == QueueReport(count: 3), "the queue report as before")
    }

    finish()
  }
}
