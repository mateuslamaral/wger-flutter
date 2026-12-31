// sources: test/lamaral/watch/swift/harness.swift tool/lamaral/watch/FreyaWatchCore/Protocol.swift tool/lamaral/watch/FreyaWatchCore/Link.swift tool/lamaral/watch/FreyaWatchCore/Localizer.swift tool/lamaral/watch/FreyaWatchCore/SetFormat.swift tool/lamaral/watch/FreyaWatchCore/Session.swift tool/lamaral/watch/FreyaWatchCore/Queue.swift tool/lamaral/watch/FreyaWatchCore/Home.swift tool/lamaral/watch/FreyaWatchCore/Complication.swift
// Freya watch: protocol v2, the live link (tool/lamaral/watch/PROTOCOL.md §8; health review §4.2, §4.7). The watch
// parses exactly the kinds it receives (live and end in Together, status and cmd in Watch-led) and encodes the
// ones it sends; the phone's Dart tests read the same fixtures (test/lamaral/watch/link_test.dart). Also the shared
// rest rule (fixtures/rest_rule.json). Prints PASS <name> per case; exit 1 on failure.
import Foundation

let sid = "0193f1a2-7b00-7c3d-8e4f-1a2b3c4d5e6f"
let owner = "7@3f2a9c1e"

/// Mutates a fixture's JSON and returns whether the watch's parser rejects it.
func linkRejects(_ name: String, _ mutate: (NSMutableDictionary) -> Void) -> Bool {
  let m = try! JSONSerialization.jsonObject(with: Data(fixture(name).utf8), options: [.mutableContainers]) as! NSMutableDictionary
  mutate(m)
  let s = String(decoding: try! JSONSerialization.data(withJSONObject: m), as: UTF8.self)
  return (try? LinkMessage.parse(s)) == nil
}

func encoded(_ m: LinkMessage) throws -> NSDictionary { jsonObject(try m.json()) }

@main
struct LinkTests {
  static func main() {
    run("watch parses the kinds it receives: live, end, status and the Watch-led commands") {
      guard case .live(let l) = try LinkMessage.parse(fixture("link_live_active")) else { return check(false, "live") }
      check(l.owner == "7@3f2a9c1e" && l.sessionId == sid && l.routineId == 3 && l.dayId == 11 && l.iteration == 2, "ids")
      check(l.setKey == "102:2" && l.draft == LinkValues(reps: 10, weight: 62.5, rir: 2, weightUnit: 1) && l.canLog, "set")
      check(l.draftEpoch == "9f3c2a1b7d4e6f80" && l.draftRev == 3 && l.watchEdit == 2, "the phone's version of the set")
      check(l.doneValues == ["101:1": LinkValues(reps: 10, weight: 60, rir: 2, weightUnit: 1),
                             "102:1": LinkValues(reps: 9, weight: 62.5, rir: 1.5, weightUnit: 1)], "done sets' values")
      guard case .live(let added) = try LinkMessage.parse(fixture("link_live_added")) else {
        return check(false, "an exercise added on the phone")
      }
      check(added.setKey == "x1:2" && added.done.contains("x1:1") && added.doneValues["x1:1"]?.weightUnit == 2,
            "x<id> keys of an added exercise")
      check(l.rest == LinkRest(endsAt: 1_797_509_250_123, total: 90) && !l.paused && l.phase == .active, "rest")
      check(l.done == ["101:1", "102:1"] && l.lastSeq == 4, "done/lastSeq")
      check(l.workoutStart == 1_797_508_800_000 && l.sentAt == 1_797_509_160_000 && l.exercise == "Supino reto",
            "start, send time, exercise")
      guard case .live(let e) = try LinkMessage.parse(fixture("link_live_ended")) else { return check(false, "ended") }
      check(e.phase == .ended && e.setKey == nil && e.draft == nil && e.rest == nil && !e.canLog, "ended")
      check(e.draftEpoch == nil && e.doneValues.isEmpty, "no version, no values")
      guard case .end(let end) = try LinkMessage.parse(fixture("link_end")) else { return check(false, "end") }
      check(end == LinkEnd(sessionId: sid, save: true, endedAt: iso("2026-12-17T12:48:00.000Z")), "end")
      check(try LinkMessage.parse(fixture("link_status")) == .status, "status")
      guard case .cmd(let c) = try LinkMessage.parse(fixture("link_cmd_log")) else { return check(false, "log") }
      check(c.op == .log && c.sessionId == sid && c.seq == 5 && c.setKey == "102:2", "log")
      check(c.values == LinkValues(reps: 10, weight: 62.5, rir: nil, weightUnit: 1) && c.rest == nil && c.paused == nil
              && c.base == nil, "log values with their unit")
      for (name, op) in [("link_cmd_skip_rest", LinkOp.skipRest), ("link_cmd_add_rest", .addRest),
                         ("link_cmd_pause", .pause), ("link_cmd_end", .end)] {
        guard case .cmd(let c) = try LinkMessage.parse(fixture(name)) else { check(false, name); continue }
        check(c.op == op, name)
      }
      guard case .cmd(let skip) = try LinkMessage.parse(fixture("link_cmd_skip_rest")) else { return }
      check(skip.rest == 1_797_509_250_123, "skipRest names its rest")
      guard case .cmd(let pause) = try LinkMessage.parse(fixture("link_cmd_pause")) else { return }
      check(pause.paused == true, "pause names its target")
      guard case .cmd(let endCmd) = try LinkMessage.parse(fixture("link_cmd_end")) else { return }
      check(endCmd.saveToHealth == true, "end carries the Health choice")
      guard case .cmd(let watchEnd) = try LinkMessage.parse(fixture("link_cmd_end_watch")) else {
        return check(false, "the watch's end (Together)")
      }
      check(watchEnd.at == 1_797_510_000_000 && watchEnd.saveToHealth == nil && watchEnd.seq == 11,
            "the watch's end carries the tap, no Health choice")
    }

    run("watch rejects the kinds it never receives: idle, and the Together-only select") {
      check((try? LinkMessage.parse(fixture("link_idle"))) == nil, "idle")
      check((try? LinkMessage.parse(fixture("link_cmd_select"))) == nil, "select")
      check((try? LinkMessage.parse(fixture("link_cmd_draft"))) == nil, "draft (the watch's edit, phone only)")
    }

    run("watch encodes what it sends equal to the shared fixtures") {
      let live = LinkLive(owner: "7@3f2a9c1e", sessionId: sid, routineId: 3, dayId: 11, iteration: 2, setKey: "102:2",
                          draft: LinkValues(reps: 10, weight: 62.5, rir: 2, weightUnit: 1), canLog: true,
                          rest: LinkRest(endsAt: 1_797_509_250_123, total: 90), paused: false, phase: .active,
                          done: ["101:1", "102:1"], lastSeq: 4, workoutStart: 1_797_508_800_000,
                          sentAt: 1_797_509_160_000, exercise: "Supino reto", draftEpoch: "9f3c2a1b7d4e6f80",
                          draftRev: 3, watchEdit: 2,
                          doneValues: ["101:1": LinkValues(reps: 10, weight: 60, rir: 2, weightUnit: 1),
                                       "102:1": LinkValues(reps: 9, weight: 62.5, rir: 1.5, weightUnit: 1)])
      check(try encoded(.live(live)) == jsonObject(fixture("link_live_active")), "live active")
      let ended = LinkLive(owner: "7@3f2a9c1e", sessionId: sid, routineId: 3, dayId: 11, iteration: 2, setKey: nil,
                           draft: nil, canLog: false, rest: nil, paused: false, phase: .ended,
                           done: ["101:1", "102:1", "102:2"], lastSeq: 5, workoutStart: 1_797_508_800_000,
                           sentAt: 1_797_509_160_000, exercise: nil)
      check(try encoded(.live(ended)) == jsonObject(fixture("link_live_ended")), "live ended")
      check(try encoded(.idle(unsent: 0)) == jsonObject(fixture("link_idle")), "idle")
      check(try encoded(.status) == jsonObject(fixture("link_status")), "status")
      let cmds: [(String, LinkCommand)] = [
        ("link_cmd_log", LinkCommand(op: .log, owner: owner, sessionId: sid, seq: 5, setKey: "102:2",
                                     values: LinkValues(reps: 10, weight: 62.5, rir: nil, weightUnit: 1),
                                     at: 1_797_509_190_000)),
        ("link_cmd_draft", LinkCommand(op: .draft, owner: owner, sessionId: sid, seq: nil, setKey: "102:2",
                                       values: LinkValues(reps: 11, weight: 65, rir: 2, weightUnit: 2),
                                       base: LinkDraftBase(epoch: "9f3c2a1b7d4e6f80", rev: 3, edit: 4))),
        ("link_cmd_skip_rest", LinkCommand(op: .skipRest, owner: owner, sessionId: sid, seq: 6, rest: 1_797_509_250_123)),
        ("link_cmd_add_rest", LinkCommand(op: .addRest, owner: owner, sessionId: sid, seq: 7, rest: 1_797_509_250_123)),
        ("link_cmd_select", LinkCommand(op: .select, owner: owner, sessionId: sid, seq: nil, setKey: "103:1")),
        ("link_cmd_pause", LinkCommand(op: .pause, owner: owner, sessionId: sid, seq: 9, paused: true)),
        ("link_cmd_end_watch", LinkCommand(op: .end, owner: owner, sessionId: sid, seq: 11, at: 1_797_510_000_000)),
      ]
      for (name, c) in cmds { check(try encoded(.cmd(c)) == jsonObject(fixture(name)), name) }
      check(try LinkMessage.live(live).message.keys.sorted() == ["freya"], "one string under the freya key")
    }

    run("watch rejects every malformed v2 message (W-F2: exact keys and types at every level)") {
      check(linkRejects("link_live_active") { $0["extra"] = 1 }, "extra key")
      check(linkRejects("link_live_active") { $0.removeObject(forKey: "lastSeq") }, "missing key")
      check(linkRejects("link_live_active") { $0.removeObject(forKey: "draft") }, "missing optional key (null must be sent)")
      check(linkRejects("link_live_active") { ($0["draft"] as! NSMutableDictionary)["sets"] = 1 }, "extra nested key")
      check(linkRejects("link_live_active") { ($0["rest"] as! NSMutableDictionary)["endsAt"] = 1.5 }, "endsAt not whole ms")
      check(linkRejects("link_live_active") { ($0["rest"] as! NSMutableDictionary)["endsAt"] = "1797509250123" }, "endsAt string")
      check(linkRejects("link_live_active") { ($0["rest"] as! NSMutableDictionary)["total"] = 4000 }, "rest over 1 h")
      check(linkRejects("link_live_active") { $0["v"] = 1 }, "v1")
      check(linkRejects("link_live_active") { $0["v"] = 3 }, "v3")
      check(linkRejects("link_live_active") { $0["kind"] = "copy" }, "a v1 kind")
      check(linkRejects("link_live_active") { $0["phase"] = "paused" }, "unknown phase")
      check(linkRejects("link_live_active") { $0["setKey"] = "log:102:2" }, "phone page key")
      check(linkRejects("link_live_active") { $0["done"] = ["101:1", "101:1"] }, "duplicate done")
      check(linkRejects("link_live_active") { $0["lastSeq"] = -1 }, "negative lastSeq")
      check(linkRejects("link_live_active") { $0["canLog"] = 1 }, "canLog not a bool")
      check(linkRejects("link_live_active") { $0["owner"] = "ana" }, "bad owner")
      check(linkRejects("link_live_active") { $0["sessionId"] = "not-a-uuid" }, "bad sessionId")
      check(linkRejects("link_live_active") { ($0["draft"] as! NSMutableDictionary)["reps"] = -1 }, "negative reps")
      check(linkRejects("link_cmd_log") { $0["seq"] = 0 }, "seq 0")
      check(linkRejects("link_cmd_log") { $0["op"] = "delete" }, "unknown op")
      check(linkRejects("link_cmd_log") { $0["values"] = NSNull() }, "log without values")
      check(linkRejects("link_cmd_log") { $0["setKey"] = NSNull() }, "log without setKey")
      check(linkRejects("link_cmd_log") { $0["rest"] = 1_797_509_250_123 }, "log with a rest")
      check(linkRejects("link_cmd_log") { $0["at"] = NSNull() }, "log without its time")
      check(linkRejects("link_cmd_log") { $0["at"] = 1000 }, "log time out of range")
      check(linkRejects("link_cmd_pause") { $0["at"] = 1_797_509_190_000 }, "pause with a time")
      check(linkRejects("link_cmd_pause") { $0.removeObject(forKey: "at") }, "cmd without the at key")
      check(linkRejects("link_live_active") { $0.removeObject(forKey: "unsent") }, "live without unsent")
      check(linkRejects("link_live_active") { $0.removeObject(forKey: "sentAt") }, "live without its send time")
      check(linkRejects("link_live_active") { $0["sentAt"] = 1000 }, "send time out of range")
      check(linkRejects("link_live_active") { $0["workoutStart"] = NSNull() }, "live without the workout start")
      check(linkRejects("link_live_active") { $0["exercise"] = "" }, "empty exercise name")
      check(linkRejects("link_live_active") { $0["exercise"] = String(repeating: "a", count: 121) }, "exercise over 120")
      check(linkRejects("link_live_active") { $0["exercise"] = "Supino\u{0}reto" }, "exercise with a control character")
      check(!linkRejects("link_live_active") { $0["exercise"] = String(repeating: "a", count: 120) }, "exercise at 120")
      check(linkRejects("link_cmd_log") { $0.removeObject(forKey: "owner") }, "cmd without its owner")
      check(linkRejects("link_cmd_log") { $0["owner"] = "ana" }, "cmd with a bad owner")
      check(linkRejects("link_cmd_log") { $0["seq"] = NSNull() }, "a sequenced op without a seq")
      check(linkRejects("link_live_active") { $0["unsent"] = -1 }, "negative unsent")
      check(linkRejects("link_cmd_skip_rest") { $0["rest"] = NSNull() }, "skipRest without its rest")
      check(linkRejects("link_cmd_skip_rest") { $0["setKey"] = "102:2" }, "skipRest with a setKey")
      check(linkRejects("link_cmd_pause") { $0["paused"] = NSNull() }, "pause without its target")
      check(linkRejects("link_cmd_end") { $0["saveToHealth"] = NSNull() }, "end without the Health choice")
      check(linkRejects("link_cmd_end") { $0["paused"] = false }, "end with a pause target")
      check(linkRejects("link_cmd_end_watch") { $0["saveToHealth"] = true }, "an end with both the tap and a Health choice")
      check(linkRejects("link_end") { $0["endedAt"] = "2026-12-17T12:48:00Z" }, "end date without ms")
      check(linkRejects("link_end") { $0.removeObject(forKey: "save") }, "end without save")
      check(linkRejects("link_status") { $0["sessionId"] = sid }, "status with a key")
      check(linkRejects("link_live_active") { $0.removeObject(forKey: "doneValues") }, "live without doneValues")
      check(linkRejects("link_live_active") {
        ($0["doneValues"] as! NSMutableDictionary)["103:1"] = ["reps": 1, "weight": NSNull(), "rir": NSNull(), "weightUnit": NSNull()]
      }, "values for a set not done")
      check(linkRejects("link_live_active") { $0["draftEpoch"] = "XYZ" }, "bad epoch")
      check(linkRejects("link_live_active") { $0["draftRev"] = -1 }, "negative draftRev")
      check(linkRejects("link_live_active") { ($0["draft"] as! NSMutableDictionary).removeObject(forKey: "weightUnit") },
            "values without their unit")
      check(linkRejects("link_live_active") { ($0["draft"] as! NSMutableDictionary)["weightUnit"] = 0 }, "unit 0")
      check(linkRejects("link_live_active") { $0["setKey"] = "y1:2" }, "a key of another form")
      check(linkRejects("link_cmd_log") { $0["base"] = ["epoch": "9f3c2a1b7d4e6f80", "rev": 3, "edit": 4] }, "log with a base")
      check(linkRejects("link_cmd_log") { $0.removeObject(forKey: "base") }, "cmd without the base key")
      check(!linkRejects("link_live_active") {
        let dv = $0["doneValues"] as! NSMutableDictionary
        let more = NSMutableArray(array: $0["done"] as! [String])
        for i in 0..<98 { more.add("5\(i):1"); dv["5\(i):1"] = dv["101:1"] }
        $0["done"] = more
      }, "100 values")
      check(linkRejects("link_live_active") {
        let dv = $0["doneValues"] as! NSMutableDictionary
        let more = NSMutableArray(array: $0["done"] as! [String])
        for i in 0..<99 { more.add("5\(i):1"); dv["5\(i):1"] = dv["101:1"] }
        $0["done"] = more
      }, "101 values")
      check((try? LinkMessage.parse("not json")) == nil, "not JSON")
      let big = fixture("link_status").trimmingCharacters(in: .whitespacesAndNewlines)
      let atCap = big + String(repeating: " ", count: LinkMessage.maxBytes - big.utf8.count)
      check((try? LinkMessage.parse(atCap)) != nil, "exactly 16 KiB accepted")
      check((try? LinkMessage.parse(atCap + " ")) == nil, "16 KiB + 1 byte rejected")
    }

    run("number forms: ids, seq and times are whole JSON integers on both sides (fixtures/link_number_forms.json)") {
      let cases = (try? JSONSerialization.jsonObject(with: Data(fixture("link_number_forms").utf8))) as? [[String: Any]] ?? []
      check(cases.count == 22, "all cases read")
      for c in cases {
        let from = c["from"] as! String, to = c["to"] as! String, accept = c["accept"] as! Bool
        let src = fixture(c["fixture"] as! String)
        check(src.contains(from), "fixture has \(from)")
        let ok = (try? LinkMessage.parse(src.replacingOccurrences(of: from, with: to))) != nil
        check(ok == accept, "\(to) \(accept ? "accepted" : "rejected")")
      }
    }

    run("watch reads a link message only as one string under the freya key") {
      let s = fixture("link_status")
      check((try? LinkMessage.parse(message: ["freya": s])) == .status, "freya key")
      check((try? LinkMessage.parse(message: ["freya": s, "x": 1])) == nil, "two keys")
      check((try? LinkMessage.parse(message: ["freya_live": s])) == nil, "other key")
      check((try? LinkMessage.parse(message: ["freya": 1])) == nil, "not a string")
    }

    run("rest ends are named in whole milliseconds, rounded to the nearest") {
      check(RestClock.millis(Date(timeIntervalSince1970: 1_797_509_250.1234)) == 1_797_509_250_123, "down")
      check(RestClock.millis(Date(timeIntervalSince1970: 1_797_509_250.1236)) == 1_797_509_250_124, "up")
      let d = Date(timeIntervalSince1970: 1_797_509_250.123)
      check(RestClock.millis(d) == 1_797_509_250_123, "exact")
      check(RestClock.matches(1_797_509_250_123, d), "a command names the rest it saw")
      check(!RestClock.matches(1_797_509_250_122, d), "1 ms off is another rest")
    }

    run("rest ends are Int64 end to end: past 2^31 on 32-bit watches (arm64_32), same JSON number on the wire") {
      // Typed bindings: if any of these went back to Int, this test would no longer compile.
      let ms: Int64 = RestClock.millis(Date(timeIntervalSince1970: 4_102_444_799.999))
      let ends: Int64 = LinkRest(endsAt: ms, total: 90).endsAt
      let named: Int64? = LinkCommand(op: .skipRest, owner: owner, sessionId: sid, seq: 1, rest: ms).rest
      check(ms == 4_102_444_799_999 && ends == ms && named == ms, "2099-12-31T23:59:59.999Z in ms")
      check(ms > Int64(Int32.max) * 1000, "well past 2^31")
      check(RestClock.matches(4_102_444_799_999, Date(timeIntervalSince1970: 4_102_444_799.999)), "matches past 2^31")
      // Range edges, both kinds that carry a rest end.
      for (v, ok) in [(Int64(1_600_000_000_000), true), (4_102_444_800_000, true), (1_599_999_999_999, false),
                      (4_102_444_800_001, false), (Int64(Int32.max), false)] {
        let live = !linkRejects("link_live_active") { ($0["rest"] as! NSMutableDictionary)["endsAt"] = NSNumber(value: v) }
        let cmd = !linkRejects("link_cmd_skip_rest") { $0["rest"] = NSNumber(value: v) }
        check(live == ok && cmd == ok, "endsAt \(v) accepted: \(ok)")
      }
      // Encoded as the same plain JSON integer the phone sends and expects.
      let c = LinkMessage.cmd(LinkCommand(op: .addRest, owner: owner, sessionId: sid, seq: 2, rest: 4_102_444_800_000))
      let text = try c.json()
      check(text.contains("\"rest\":4102444800000"), "rest is a plain integer on the wire")
      check((jsonObject(text)["rest"] as? NSNumber)?.int64Value == 4_102_444_800_000, "reads back exactly")
      guard case .cmd(let back) = try LinkMessage.parse(text) else { return check(false, "round trip") }
      check(back.rest == 4_102_444_800_000, "round trip keeps the value")
    }

    run("rest rule: the shared cases (fixtures/rest_rule.json)") {
      let cases = (jsonObject(fixture("rest_rule"))["cases"] as! [NSDictionary])
      check(cases.count == 8, "eight cases")
      for c in cases {
        let got = RestRule.seconds(planned: c["planned"] as? Int, defaultSeconds: c["defaultSeconds"] as? Int,
                                   insideSupersetRound: c["insideSupersetRound"] as! Bool)
        check(got == c["rest"] as? Int, c["name"] as! String, "got \(String(describing: got))")
      }
    }

    run("rest rule drives the engine: superset round, 0 and no rest set give no rest on the watch") {
      var c = basicCopy()
      var pages = c.days[0].pages
      // a superset round (same slot, same set number), then a 0 rest, then no rest set
      pages[1].isSuperset = true; pages[2].isSuperset = true; pages[2].slotIndex = pages[1].slotIndex
      pages[2].setNr = pages[1].setNr; pages[1].restSeconds = 90
      pages[3].restSeconds = 0; pages[4].restSeconds = nil
      c.days[0].pages = pages
      let ids = FakeIDs()
      var (s, _) = try SessionEngine.start(copy: c, dayId: 11, now: iso("2026-12-17T12:00:00.000Z"), ids: ids.next)
      let v = SetValues(reps: 8, weight: 60, rir: 2)
      SessionEngine.select(&s, index: 1)
      SessionEngine.log(&s, values: v, now: iso("2026-12-17T12:01:00.000Z"), ids: ids.next)
      check(s.rest == nil && s.index == 2, "no rest inside the round")
      SessionEngine.select(&s, index: 3)
      SessionEngine.log(&s, values: v, now: iso("2026-12-17T12:02:00.000Z"), ids: ids.next)
      check(s.rest == nil, "0 → no rest")
      SessionEngine.select(&s, index: 4)
      SessionEngine.log(&s, values: v, now: iso("2026-12-17T12:03:00.000Z"), ids: ids.next)
      check(s.rest == nil, "no rest set → no rest on the watch (the phone resolves its default into the copy)")
    }

    run("two entries in a slot that is not a superset keep their rest (the phone's rule too)") {
      var c = basicCopy()
      var pages = c.days[0].pages
      // e.g. the same exercise twice in one plain slot: same slot, same set number, but no superset
      pages[1].isSuperset = false; pages[2].isSuperset = false; pages[2].slotIndex = pages[1].slotIndex
      pages[2].setNr = pages[1].setNr; pages[1].restSeconds = 90
      c.days[0].pages = pages
      let ids = FakeIDs()
      var (s, _) = try SessionEngine.start(copy: c, dayId: 11, now: iso("2026-12-17T12:00:00.000Z"), ids: ids.next)
      SessionEngine.select(&s, index: 1)
      SessionEngine.log(&s, values: SetValues(reps: 8, weight: 60, rir: 2), now: iso("2026-12-17T12:01:00.000Z"),
                        ids: ids.next)
      check(s.rest?.total == 90 && s.index == 2, "rest kept between the two entries")
    }

    run("the phone's ack (switch review M5): strict, its own key, round trip") {
      let a = try LinkAck.parse(fixture("link_ack"))
      check(a == LinkAck(owner: owner, sessionId: "0193f1a2-7b00-7c3d-8e4f-1a2b3c4d5e6f", seqs: [3, 4, 11]), "parsed")
      check(jsonObject(try a.json()) == jsonObject(fixture("link_ack")), "round trip")
      check(LinkAck.key == "freya_ack", "its own userInfo key: an older watch ignores it")
      func rejects(_ mutate: (NSMutableDictionary) -> Void) -> Bool {
        let m = try! JSONSerialization.jsonObject(with: Data(fixture("link_ack").utf8), options: [.mutableContainers])
          as! NSMutableDictionary
        mutate(m)
        return (try? LinkAck.parse(String(decoding: try! JSONSerialization.data(withJSONObject: m), as: UTF8.self))) == nil
      }
      check(rejects { $0["v"] = 1 }, "v 1")
      check(rejects { $0["kind"] = "cmd" }, "another kind")
      check(rejects { $0["extra"] = 1 }, "an unknown key")
      check(rejects { $0.removeObject(forKey: "owner") }, "no owner")
      check(rejects { $0["owner"] = "nobody" }, "a bad owner")
      check(rejects { $0["sessionId"] = "x" }, "a bad session id")
      check(rejects { $0["seqs"] = [] as [Int] }, "no seq")
      check(rejects { $0["seqs"] = [0] }, "seq 0")
      check(rejects { $0["seqs"] = [1_000_001] }, "seq too large")
      check(rejects { $0["seqs"] = [3, 3] }, "a seq twice")
      check(rejects { $0["seqs"] = [3.5] }, "not a whole number")
      check((try? LinkAck.parse(fixture("link_ack").replacingOccurrences(of: "[3,4,11]", with: "[3.0,4,11]"))) == nil,
            "a whole number written as a decimal")
      check(rejects { $0["seqs"] = Array(1...501) }, "more than 500")
      check((try? LinkMessage.parse(fixture("link_ack"))) == nil, "never a link message")
    }

    finish()
  }
}
