// sources: test/lamaral/watch/swift/harness.swift tool/lamaral/watch/FreyaWatchCore/Protocol.swift tool/lamaral/watch/FreyaWatchCore/Link.swift tool/lamaral/watch/FreyaWatchCore/Localizer.swift tool/lamaral/watch/FreyaWatchCore/SetFormat.swift tool/lamaral/watch/FreyaWatchCore/Session.swift tool/lamaral/watch/FreyaWatchCore/Queue.swift tool/lamaral/watch/FreyaWatchCore/Home.swift tool/lamaral/watch/FreyaWatchCore/Complication.swift tool/lamaral/watch/FreyaWatchCore/Led.swift
// Freya watch: Watch-led (step 5, tool/lamaral/watch/STEP5-PLAN.md §2.9, §3): the phone's commands on the watch's
// own workout, and the `live` it answers with. copy_basic day 11: 101:1 (60 s rest) · 102:1–3 (90 s) · …
import Foundation

let t0 = iso("2026-12-30T10:00:00.000Z")
func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }
func ms(_ d: Date) -> Int64 { RestClock.millis(d) }

let copy = basicCopy()

func started() -> SessionState {
  let ids = FakeIDs()
  return try! SessionEngine.start(copy: copy, dayId: 11, now: t0, ids: ids.next).0
}

func cmd(_ op: LinkOp, _ s: SessionState, seq: Int, setKey: String? = nil, values: LinkValues? = nil,
         rest: Int64? = nil, paused: Bool? = nil, saveToHealth: Bool? = nil, at a: Date? = nil,
         owner o: String? = nil, session sid: String? = nil) -> LinkCommand {
  LinkCommand(op: op, owner: o ?? s.owner, sessionId: sid ?? s.session.id, seq: seq, setKey: setKey, values: values,
              rest: rest, paused: paused, saveToHealth: saveToHealth, at: a.map(ms))
}

func logCmd(_ s: SessionState, seq: Int, key: String? = nil, unit: Int? = nil, at a: Date = at(30)) -> LinkCommand {
  cmd(.log, s, seq: seq, setKey: key ?? s.page.key, values: LinkValues(reps: 9, weight: 62.5, rir: 2, weightUnit: unit),
      at: a)
}

@main
struct LedTests {
  static func main() {
    let ids = FakeIDs()

    run("only the watch's own workout, of its account: anything else is answered and changes nothing") {
      var s = started()
      let before = s
      check(LedCommands.apply(logCmd(s, seq: 1).with(owner: "9@aaaaaaaa"), to: &s, now: at(30), ids: ids.next)
              == .answered, "another account")
      check(LedCommands.apply(logCmd(s, seq: 1).with(session: "0193f1a2-7b00-7c3d-8e4f-00000000000b"), to: &s,
                              now: at(30), ids: ids.next) == .answered, "another workout")
      check(s == before && s.phoneSeq == nil, "unchanged, no seq taken")
    }

    run("log: the phone's RiR as sent, half or cleared (gym mode's chips on the phone), never the watch's own") {
      for (sent, name) in [(Double?.some(2.5), "half"), (nil, "cleared")] {
        var s = started()
        let key = s.page.key
        let c = cmd(.log, s, seq: 1, setKey: key,
                    values: LinkValues(reps: 9, weight: 62.5, rir: sent, weightUnit: s.page.weightUnitId), at: at(30))
        guard let parsed = try? LinkMessage.parse(try LinkMessage.cmd(c).json()), case .cmd(let back) = parsed else {
          return check(false, "\(name): round trip")
        }
        guard case .logged(let e) = LedCommands.apply(back, to: &s, now: at(31), ids: ids.next) else {
          return check(false, "\(name): logged")
        }
        check(e.log?.rir == sent && s.logs[key]?.rir == sent, "\(name): \(String(describing: sent))",
              "\(String(describing: e.log?.rir))")
      }
    }

    run("log: the current set, not logged, active, no hold; the phone's numbers, the watch's time; once per seq") {
      var s = started()
      let key = s.page.key
      guard case .logged(let e) = LedCommands.apply(logCmd(s, seq: 1, unit: s.page.weightUnitId), to: &s,
                                                     now: at(31), ids: ids.next) else {
        return check(false, "logged")
      }
      check(e.log?.pageKey == key && e.log?.repetitions == 9 && e.log?.weight == 62.5 && e.log?.rir == 2,
            "the phone's values", "\(String(describing: e.log))")
      check(s.logs[key]?.date == at(31), "dated when the watch applied it")
      check(s.phoneSeq == 1, "seq taken")
      check(s.rest != nil, "its rest started, as the watch's own Registrar")
      let after = s
      check(LedCommands.apply(logCmd(after, seq: 1, key: key), to: &s, now: at(32), ids: ids.next) == .answered
              && s == after, "the same seq again (a retry): answered only")
      check(LedCommands.apply(logCmd(after, seq: 2, key: key), to: &s, now: at(32), ids: ids.next) == .answered
              && s == after, "a set already logged: refused, seq not taken")
    }

    run("log refused: another page, a hold running, Encerrar agora?, a different weight unit") {
      var s = started()
      let key = s.page.key
      check(LedCommands.apply(logCmd(s, seq: 1, key: "102:1"), to: &s, now: at(30), ids: ids.next) == .answered
              && s.logs.isEmpty && s.phoneSeq == nil, "not the current page")
      check(LedCommands.apply(logCmd(s, seq: 1, unit: s.page.weightUnitId + 1), to: &s, now: at(30), ids: ids.next)
              == .answered && s.logs.isEmpty, "another weight unit")
      var h = s
      h.hold = HoldState(key: key, start: at(10))
      check(LedCommands.apply(logCmd(h, seq: 1), to: &h, now: at(30), ids: ids.next) == .answered && h.logs.isEmpty,
            "a hold runs")
      var p = s
      SessionEngine.askEnd(&p)
      check(LedCommands.apply(logCmd(p, seq: 1), to: &p, now: at(30), ids: ids.next) == .answered && p.logs.isEmpty,
            "Encerrar agora?")
      check(LedCommands.apply(logCmd(s, seq: 1, unit: nil), to: &s, now: at(30), ids: ids.next) != .answered,
            "no unit: the page's")
    }

    run("skipRest / addRest: only the rest the phone saw") {
      var s = started()
      _ = LedCommands.apply(logCmd(s, seq: 1), to: &s, now: at(30), ids: ids.next)
      let r = s.rest!
      check(LedCommands.apply(cmd(.addRest, s, seq: 2, rest: ms(r.endsAt) + 1), to: &s, now: at(31), ids: ids.next)
              == .answered && s.rest == r && s.phoneSeq == 1, "another rest: refused")
      check(LedCommands.apply(cmd(.addRest, s, seq: 2, rest: ms(r.endsAt)), to: &s, now: at(31), ids: ids.next)
              == .rest && s.rest?.endsAt == r.endsAt.addingTimeInterval(30) && s.phoneSeq == 2, "+30 s")
      check(LedCommands.apply(cmd(.skipRest, s, seq: 3, rest: ms(r.endsAt)), to: &s, now: at(32), ids: ids.next)
              == .answered && s.rest != nil, "the rest it named moved on: refused")
      check(LedCommands.apply(cmd(.skipRest, s, seq: 3, rest: ms(s.rest!.endsAt)), to: &s, now: at(32), ids: ids.next)
              == .rest && s.rest == nil && s.index == r.nextIndex, "Pular")
    }

    run("pause names the target; already there: applied without a change") {
      var s = started()
      check(LedCommands.apply(cmd(.pause, s, seq: 1, paused: true), to: &s, now: at(40), ids: ids.next)
              == .paused(true) && s.pausedAt == at(40), "paused")
      check(LedCommands.apply(cmd(.pause, s, seq: 2, paused: true), to: &s, now: at(50), ids: ids.next) == .answered
              && s.pausedAt == at(40) && s.phoneSeq == 2, "already paused: seq taken, nothing else")
      check(LedCommands.apply(cmd(.pause, s, seq: 2, paused: false), to: &s, now: at(55), ids: ids.next) == .answered
              && s.pausedAt == at(40), "a seq already taken (a late copy): answered, not applied")
      check(LedCommands.apply(cmd(.pause, s, seq: 3, paused: false), to: &s, now: at(60), ids: ids.next)
              == .paused(false) && s.pausedAt == nil, "resumed")
    }

    run("end: at the phone's tap, clamped between the last set and the watch's clock; once") {
      var s = started()
      _ = LedCommands.apply(logCmd(s, seq: 1), to: &s, now: at(100), ids: ids.next)
      var a = s
      guard case .ended(let e) = LedCommands.apply(cmd(.end, a, seq: 2, at: at(150)), to: &a, now: at(200),
                                                    ids: ids.next) else { return check(false, "ended") }
      check(e.kind == .sessionClose && a.session.end == at(150) && a.phase == .ended, "at the tap")
      check(LedCommands.apply(cmd(.end, a, seq: 3, at: at(160)), to: &a, now: at(210), ids: ids.next) == .answered
              && a.session.end == at(150) && a.phoneSeq == 3, "a second end: answered, the first stays")
      var b = s
      _ = LedCommands.apply(cmd(.end, b, seq: 2, at: at(50)), to: &b, now: at(200), ids: ids.next)
      check(b.session.end == at(100), "before the last set (a slow phone clock): the last set")
      var c = s
      _ = LedCommands.apply(cmd(.end, c, seq: 2, at: at(900)), to: &c, now: at(200), ids: ids.next)
      check(c.session.end == at(200), "after the watch's clock: now")
      var d = started()
      _ = LedCommands.apply(cmd(.end, d, seq: 1, at: t0.addingTimeInterval(-60)), to: &d, now: at(20), ids: ids.next)
      check(d.session.end == t0, "no set: not before the start")
      var o = s
      check(LedCommands.apply(cmd(.end, o, seq: 2, saveToHealth: true), to: &o, now: at(200), ids: ids.next)
              == .answered && o.phase == .active, "Together's form (no tap time): refused")
    }

    run("the live: the shown set, its draft and exercise, canLog, the last phone seq, done values") {
      var s = started()
      var l = LedCommands.live(s, unsent: 3, now: at(5))
      check(l.setKey == s.page.key && l.canLog && l.lastSeq == 0 && l.unsent == 3, "a fresh set")
      let d = SessionEngine.draft(s, at: s.index)
      check(l.draft == LinkValues(reps: d.reps, weight: d.weight, rir: d.rir, weightUnit: s.page.weightUnitId), "draft")
      check(l.exercise == s.page.exerciseName && l.phase == .active && l.sentAt == ms(at(5)), "exercise, phase")
      let key = s.page.key
      _ = LedCommands.apply(logCmd(s, seq: 4), to: &s, now: at(30), ids: ids.next)
      s.index = s.pages.firstIndex { $0.key == key }!
      l = LedCommands.live(s, unsent: 0, now: at(31))
      check(!l.canLog && l.lastSeq == 4 && l.done == [key], "a logged set: no log")
      check(l.doneValues[key] == LinkValues(reps: 9, weight: 62.5, rir: 2, weightUnit: s.page.weightUnitId),
            "done values")
      var h = started()
      h.hold = HoldState(key: h.page.key, start: at(1))
      check(!LedCommands.live(h, unsent: 0, now: at(2)).canLog, "a hold runs")
      SessionEngine.askEnd(&s)
      l = LedCommands.live(s, unsent: 0, now: at(40))
      check(l.phase == .endPrompt && l.setKey == nil && !l.canLog && l.draft == nil && l.exercise == nil,
            "Encerrar agora?: no set")
    }

    run("a session saved by an older build restores (no phoneSeq), and phoneSeq survives a save") {
      var s = started()
      s.phoneSeq = 7
      let data = try JSONEncoder().encode(s)
      check(try JSONDecoder().decode(SessionState.self, from: data).phoneSeq == 7, "kept")
      let old = try JSONSerialization.jsonObject(with: data, options: [.mutableContainers]) as! NSMutableDictionary
      old.removeObject(forKey: "phoneSeq")
      let back = try JSONDecoder().decode(SessionState.self, from: JSONSerialization.data(withJSONObject: old))
      check(back.phoneSeq == nil, "older file")
    }

    finish()
  }
}

extension LinkCommand {
  func with(owner o: String? = nil, session sid: String? = nil) -> LinkCommand {
    var c = self
    if let o { c.owner = o }
    if let sid { c.sessionId = sid }
    return c
  }
}
