// sources: test/lamaral/watch/swift/harness.swift tool/lamaral/watch/FreyaWatchCore/Protocol.swift tool/lamaral/watch/FreyaWatchCore/Link.swift tool/lamaral/watch/FreyaWatchCore/Localizer.swift tool/lamaral/watch/FreyaWatchCore/SetFormat.swift tool/lamaral/watch/FreyaWatchCore/Session.swift tool/lamaral/watch/FreyaWatchCore/Queue.swift tool/lamaral/watch/FreyaWatchCore/Home.swift tool/lamaral/watch/FreyaWatchCore/Complication.swift tool/lamaral/watch/FreyaWatchCore/Follow.swift
// Freya watch: follow mode (step 4, tool/lamaral/watch/FOLLOW-PLAN.md revision 4) on the copy_basic day 11.
// Pages: 101:1 (60 s) · 102:1–3 (90 s) · 103/104 superset · 105:1 · 106:1 · 107:1 · 108:1.
import Foundation

let owner = "7@3f2a9c1e"
let sidA = "0193f1a2-7b00-7c3d-8e4f-00000000000a"
let sidB = "0193f1a2-7b00-7c3d-8e4f-00000000000b"
let t0 = iso("2026-12-30T10:00:00.000Z")
func ms(_ d: Date) -> Int64 { RestClock.millis(d) }
func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

func live(_ sid: String = sidA, sentAt: Date = t0, setKey: String? = "101:1", done: [String] = [], lastSeq: Int = 0,
          rest: LinkRest? = nil, dayId: Int = 11, owner o: String = owner, phase: LinkPhase = .active,
          exercise: String? = "Supino reto", start: Date = at(-600), draft: LinkValues? = nil,
          epoch: String? = nil, rev: Int = 0, watchEdit: Int = 0, doneValues: [String: LinkValues] = [:]) -> LinkLive {
  LinkLive(owner: o, sessionId: sid, routineId: 3, dayId: dayId, iteration: 1, setKey: setKey, draft: draft, canLog: true,
           rest: rest, paused: false, phase: phase, done: done, lastSeq: lastSeq, workoutStart: ms(start),
           sentAt: ms(sentAt), exercise: exercise, draftEpoch: epoch, draftRev: rev, watchEdit: watchEdit,
           doneValues: doneValues)
}

let ep1 = "aaaaaaaa", ep2 = "bbbbbbbb"
func vals(_ r: Double, _ w: Double, _ rir: Double? = nil, unit: Int? = 1) -> LinkValues {
  LinkValues(reps: r, weight: w, rir: rir, weightUnit: unit)
}
func draftOf(_ f: FollowData) -> SetValues {
  let v = f.current!.view
  return SessionEngine.draft(v, at: v.index)
}
func cmd(_ json: String?) -> NSDictionary { json.map(jsonObject) ?? [:] }

let copy = basicCopy()

/// A follow that began from a led start with `l`.
func following(_ l: LinkLive = live(), now: Date = t0) -> FollowData {
  var f = FollowData()
  _ = f.ledStart(now: now)
  let e = f.receive(l, copy: copy, now: now)
  check(e == .began(healthStart: Date(timeIntervalSince1970: TimeInterval(l.workoutStart) / 1000)), "began", "\(e)")
  return f
}

func decodedCommand(_ json: String) -> NSDictionary { jsonObject(json) }

@main
struct FollowTests {
  static func main() {
    run("a led start starts HealthKit and waits; a second start brings it forward; the wait has a limit") {
      var f = FollowData()
      check(f.ledStart(now: t0) == .startHealthKit(askStatus: false), "first led start")
      check(f.isFollowing, "counts as following for start requests")
      check(f.ledStart(now: at(5)) == .bringForward, "a repeated start")
      check(f.waitScreen(now: at(10)) == .waiting, "waiting")
      check(f.waitScreen(now: at(30)) == .offerAlone, "Só no relógio offered from 30 s")
      check(f.waitScreen(now: at(179)) == .offerAlone, "still offered")
      check(f.waitScreen(now: at(180)) == .giveUp, "3 min: give up")
      f.stopWaiting()
      check(f.waitScreen(now: at(10)) == nil && !f.isFollowing, "stopped waiting")
    }

    run("the Action button, Hoje and a repeated start bring a followed workout forward") {
      let f = following()
      check(StartRequest.decide(session: nil, home: .firstUse, following: f.isFollowing) == .bringForward, "following")
      check(StartRequest.decide(session: nil, home: .firstUse, following: false) == .openHoje, "not following: as today")
    }

    run("a live's age is judged by sentAt, never by arrival: 2 min for a led start, 20 min for Acompanhar") {
      var f = FollowData()
      _ = f.ledStart(now: t0)
      check(f.receive(live(sentAt: at(-121)), copy: copy, now: t0) == .ignored, "a led start skips a 2 min old live")
      check(f.current == nil, "nothing followed")
      check(f.receive(live(sentAt: at(-119)), copy: copy, now: t0) != .ignored, "a fresh one starts it")
      let g = FollowData()
      check(g.acompanharOffer(live(sentAt: at(-19 * 60)), copyOwner: owner, now: t0, sessionRunning: false), "19 min")
      check(!g.acompanharOffer(live(sentAt: at(-21 * 60)), copyOwner: owner, now: t0, sessionRunning: false), "21 min")
      check(!g.acompanharOffer(live(sentAt: t0), copyOwner: owner, now: t0, sessionRunning: true), "a workout runs here")
      check(!g.acompanharOffer(live(sentAt: t0, owner: "8@3f2a9c1e"), copyOwner: owner, now: t0, sessionRunning: false),
            "another account")
      check(!g.acompanharOffer(live(sentAt: t0, phase: .ended), copyOwner: owner, now: t0, sessionRunning: false), "ended")
    }

    run("a led start while a workout is ending waits its turn and never saves twice") {
      var f = following(live(done: ["101:1"]))
      check(f.end(LinkEnd(sessionId: sidA, save: true, endedAt: at(60)), now: at(61)) == .finish(save: true, endedAt: at(60)),
            "the end")
      check(f.ledStart(now: at(62)) == .waitTurn, "the next start waits")
      check(f.end(LinkEnd(sessionId: sidA, save: true, endedAt: at(60)), now: at(63)) == .ignored, "a second end")
      check(f.endHere(save: true, endedAt: at(64)) == .ignored, "a timeout while ending")
      var w = f
      check(w.wipe(WipePlan(.routine), now: at(65)) == .ignored && w.pendingEnd?.save == true, "a wipe while ending")
      check(!w.ledStartPending, "a wipe drops the waiting start (the account signed out)")
      check(!f.finished(ok: false), "a failed save: no start yet")
      check(f.pendingEnd?.save == true, "still ending after a failure")
      check(f.finished(ok: true), "saved: the waiting start runs now")
      check(f.current == nil && !f.ledStartPending, "cleared")
    }

    run("live acceptance: newer sentAt and a lastSeq covering this watch's commands") {
      var f = following(live(sentAt: at(0)))
      let (_, _) = try f.log(SetValues(reps: 10, weight: 60, rir: nil), now: at(10), outstanding: [])!
      let accepted = f.current!
      check(f.receive(live(sentAt: at(0), setKey: "102:1"), copy: copy, now: at(20)) == .stale, "not newer")
      check(f.current!.view.index == accepted.view.index, "a stale live moves nothing")
      check(f.current!.lastContact == at(0), "an old live is old contact, not contact now")
      guard case .behind(let resend) = f.receive(live(sentAt: at(15), setKey: "101:1", lastSeq: 0), copy: copy, now: at(21))
      else { return check(false, "behind") }
      check(resend.map(\.seq) == [1], "the uncovered command is sent again")
      check(f.current!.lastContact == at(15), "timers moved, to when the phone built it")
      check(f.outbox.count == 1, "still waiting")
      let e = f.receive(live(sentAt: at(16), setKey: "102:1", done: ["101:1"], lastSeq: 1), copy: copy, now: at(22))
      guard case .accepted = e else { return check(false, "accepted", "\(e)") }
      check(f.outbox.isEmpty, "covered")
      check(f.current!.view.page.key == "102:1", "the phone's set")
    }

    run("seq continues from the phone's count, the watch's own and what is still in flight") {
      var f = following(live(lastSeq: 7))
      check(f.nextSeq(outstanding: []) == 8, "a watch without state continues from the phone's lastSeq")
      check(f.nextSeq(outstanding: [9]) == 10, "never reuses a seq still in flight")
      let (json, _) = try f.log(SetValues(reps: 8, weight: 60, rir: nil), now: at(5), outstanding: [])!
      check(decodedCommand(json)["seq"] as? Int == 8 && f.current!.highestSent == 8, "seq 8 sent")
      check(f.nextSeq(outstanding: []) == 9, "then 9")
    }

    run("a log is a command with its owner, session, seq, set and time; nothing else is queued") {
      var f = following()
      let (json, tap) = try f.log(SetValues(reps: 10, weight: 60, rir: 2), now: at(5), outstanding: [])!
      let c = decodedCommand(json)
      check(c["kind"] as? String == "cmd" && c["op"] as? String == "log", "a cmd log")
      check(c["owner"] as? String == owner && c["sessionId"] as? String == sidA, "owner and session")
      check(c["setKey"] as? String == "101:1" && (c["at"] as? NSNumber)?.int64Value == ms(at(5)), "set and time")
      check((try? Inbound.parse(json)) == nil, "never an importer event")
      check(tap == .restStart, "101:1 rests 60 s")
      check(f.outbox.count == 1 && f.unsentCount == 1, "waiting, counted as unsent")
      check(f.current!.anySet, "a set in this Health workout")
    }

    run("no set key on the phone: the log button hides") {
      var f = following(live(setKey: nil))
      check(!f.canLog, "no set key")
      check(try f.log(SetValues(reps: 1, weight: nil, rir: nil), now: at(1), outstanding: []) == nil, "nothing logged")
      _ = f.receive(live(sentAt: at(2), setKey: "102:1"), copy: copy, now: at(2))
      check(f.canLog, "a set key again")
    }

    run("a swipe has no seq, goes only while reachable and is never queued") {
      var f = following()
      check(try f.select(index: 1, now: at(1), reachable: false) == nil, "away: not sent")
      check(f.current!.view.page.key == "102:1", "shown here")
      let json = try f.select(index: 2, now: at(2), reachable: true)!
      let c = decodedCommand(json)
      check(c["op"] as? String == "select" && c["seq"] is NSNull && c["owner"] as? String == owner, "no seq")
      check(f.outbox.isEmpty && f.current!.highestSent == 0, "never queued, no seq used")
    }

    run("waiting commands outlive the end, Encerrar, a session switch and a wipe that isn't full") {
      var f = following()
      _ = try f.log(SetValues(reps: 10, weight: 60, rir: nil), now: at(5), outstanding: [])
      _ = f.end(LinkEnd(sessionId: sidA, save: true, endedAt: at(60)), now: at(61))
      _ = f.finished(ok: true)
      check(f.outbox.count == 1, "the end keeps it")
      var g = following()
      _ = try g.log(SetValues(reps: 10, weight: 60, rir: nil), now: at(5), outstanding: [])
      _ = try g.encerrar(now: at(6), outstanding: [])
      check(g.outbox.count == 2, "Encerrar keeps it, with its end after it")
      _ = g.wipe(WipePlan(.routine), now: at(7))
      check(g.outbox.count == 2, "an expired login's wipe keeps them")
      var h = following()
      _ = try h.log(SetValues(reps: 10, weight: 60, rir: nil), now: at(5), outstanding: [])
      _ = h.receive(live(sidB, sentAt: at(6)), copy: copy, now: at(6))
      check(h.outbox.count == 1, "a switch keeps it")
      _ = h.wipe(WipePlan(.all), now: at(8))
      check(h.outbox.isEmpty, "a full wipe deletes it")
    }

    run("a Desligar relógio wipe that showed fewer sets than wait keeps them, counted with the queue") {
      var f = following()
      _ = try f.log(SetValues(reps: 10, weight: 60, rir: nil), now: at(5), outstanding: [])
      var data = WatchData()
      data.copy = copy
      var q = EventQueue()
      guard case .wiped(let plan) = data.receive(.wipe(WipeCommand(scope: .all, unsent: 0)), queue: &q,
                                                 sessionRunning: false, waitingCommands: f.unsentCount)
      else { return check(false, "wiped") }
      check(!plan.deleteQueue, "it showed 0, one waits: kept")
      _ = f.wipe(plan, now: at(6))
      check(f.outbox.count == 1, "the command stays")
      var g = following()
      _ = try g.log(SetValues(reps: 10, weight: 60, rir: nil), now: at(5), outstanding: [])
      var d2 = WatchData()
      guard case .wiped(let p2) = d2.receive(.wipe(WipeCommand(scope: .all, unsent: 1)), queue: &q,
                                             sessionRunning: false, waitingCommands: g.unsentCount)
      else { return check(false, "wiped 2") }
      check(p2.deleteQueue, "it showed all: deleted")
    }

    run("a closed session's commands stay until the phone's ack (switch review M5); a delivered one isn't confirmed") {
      var f = following()
      let (json, _) = try f.log(SetValues(reps: 10, weight: 60, rir: nil), now: at(5), outstanding: [])!
      f.transferFinished(json: json, ok: true)
      check(f.outbox.count == 1, "open session: kept until a live or an ack covers it")
      _ = f.end(LinkEnd(sessionId: sidA, save: false, endedAt: at(9)), now: at(9))
      _ = f.finished(ok: true)
      check(f.outbox.count == 1 && f.outbox[0].delivered, "closed and delivered: kept until the phone confirms")
      check(f.confirm(LinkAck(owner: owner, sessionId: sidB, seqs: [1])) == 0, "another session's ack changes nothing")
      check(f.confirm(LinkAck(owner: "9@aaaaaaaa", sessionId: sidA, seqs: [1])) == 0, "another account's neither")
      check(f.confirm(LinkAck(owner: owner, sessionId: sidA, seqs: [2])) == 0, "another seq neither")
      check(f.confirm(LinkAck(owner: owner, sessionId: sidA, seqs: [1])) == 1 && f.outbox.isEmpty, "confirmed: gone")
      var g = following()
      let (j2, _) = try g.log(SetValues(reps: 10, weight: 60, rir: nil), now: at(5), outstanding: [])!
      _ = try g.encerrar(now: at(6), outstanding: [])
      g.transferFinished(json: j2, ok: false)
      check(g.outbox.count == 2 && !g.outbox[0].delivered, "a failed transfer keeps it, not delivered")
      g.transferFinished(json: j2, ok: true)
      check(g.outbox.count == 2 && g.unsentCount == 2, "delivered isn't confirmed: both wait")
      check(g.confirm(LinkAck(owner: owner, sessionId: sidA, seqs: [1, 2])) == 2 && g.unsentCount == 0, "both confirmed")
    }

    run("a closed session's delivered command is queued again every 24 h until confirmed, and given up after 7 days") {
      var f = following()
      let (json, _) = try f.log(SetValues(reps: 10, weight: 60, rir: nil), now: at(5), outstanding: [])!
      _ = f.end(LinkEnd(sessionId: sidA, save: false, endedAt: at(9)), now: at(9))
      _ = f.finished(ok: true)
      f.transferFinished(json: json, ok: true)
      check(f.dueForResend(now: at(3600), outstanding: []).isEmpty, "not yet")
      check(f.dueForResend(now: at(5 + 86_400), outstanding: []) == [json], "a day later: again (its write may have failed)")
      check(f.dueForResend(now: at(5 + 86_401), outstanding: []).isEmpty, "once per 24 h")
      check(f.outbox.count == 1, "still kept")
      check(f.dueForResend(now: at(5 + 7 * 86_400), outstanding: []).isEmpty && f.outbox.isEmpty,
            "7 days after it was first queued: given up")
      var g = following()
      let (j2, _) = try g.log(SetValues(reps: 10, weight: 60, rir: nil), now: at(5), outstanding: [])!
      g.transferFinished(json: j2, ok: true)
      check(g.dueForResend(now: at(3 * 86_400), outstanding: []).isEmpty && g.outbox.count == 1,
            "the open session's: a live covers it, never queued again, never given up")
      var h = following()
      let (j3, _) = try h.log(SetValues(reps: 10, weight: 60, rir: nil), now: at(5), outstanding: [])!
      _ = h.end(LinkEnd(sessionId: sidA, save: false, endedAt: at(9)), now: at(9))
      _ = h.finished(ok: true)
      check(h.dueForResend(now: at(10 * 86_400), outstanding: []) == [j3] && h.outbox.count == 1,
            "never delivered: kept and queued again, whatever its age")
    }

    run("waiting commands are queued again after 24 h unless WatchConnectivity still holds them") {
      var f = following()
      let (json, _) = try f.log(SetValues(reps: 10, weight: 60, rir: nil), now: at(0), outstanding: [])!
      check(f.dueForResend(now: at(3600), outstanding: []).isEmpty, "not yet")
      check(f.dueForResend(now: at(86_400), outstanding: [json]).isEmpty, "still in flight")
      check(f.dueForResend(now: at(86_400), outstanding: []) == [json], "queued again")
      check(f.dueForResend(now: at(86_401), outstanding: []).isEmpty, "once per 24 h")
    }

    run("only a new session id splits the Health workout; a new day under the same id doesn't") {
      var f = following()
      let oldStart = f.current!.healthStart
      _ = try f.log(SetValues(reps: 10, weight: 60, rir: nil), now: at(30), outstanding: [])
      let e = f.receive(live(sidB, sentAt: at(40), start: at(35)), copy: copy, now: at(41))
      check(e == .switched(saveOld: true, oldStart: oldStart, oldEnd: at(30), healthStart: at(35)),
            "a set logged: the old part is saved, from its own start", "\(e)")
      check(f.partSaving == FollowHeldPart(start: oldStart, endedAt: at(30), nextStart: at(35)),
            "the part being saved is recorded")
      check(f.current!.sessionId == sidB && f.current!.highestSent == 0, "follows the new id, seq from its count")
      var g = following()
      let gStart = g.current!.healthStart
      let e2 = g.receive(live(sidB, sentAt: at(40), start: at(35)), copy: copy, now: at(41))
      check(e2 == .switched(saveOld: false, oldStart: gStart, oldEnd: at(0), healthStart: at(35)), "no set: discarded",
            "\(e2)")
      var h = following()
      let e3 = h.receive(live(sentAt: at(50), setKey: nil, dayId: 12), copy: copy, now: at(51))
      guard case .accepted = e3 else { return check(false, "same id, another day", "\(e3)") }
      check(h.current!.dayId == 12 && h.current!.sessionId == sidA, "the display follows the day, same workout")
    }

    run("the phone's end: the followed id only, once; a failure keeps it pending") {
      var f = following()
      check(f.end(LinkEnd(sessionId: sidB, save: true, endedAt: at(9)), now: at(9)) == .ignored, "another id")
      check(f.current?.isActive == true, "still following")
      check(f.end(LinkEnd(sessionId: sidA, save: false, endedAt: at(10)), now: at(10)) == .finish(save: false, endedAt: at(10)),
            "discard")
      check(f.end(LinkEnd(sessionId: sidA, save: true, endedAt: at(11)), now: at(11)) == .ignored,
            "a second end while one is saving: never a second save")
      check(!f.finished(ok: false) && f.pendingEnd?.save == false, "kept after a failure")
      _ = f.finished(ok: true)
      check(f.current == nil, "cleared after it succeeded")
      check(f.receive(live(sentAt: at(20)), copy: copy, now: at(20)) == .ignored, "a later live of an ended session")
    }

    run("ended on the phone while the watch was out of reach or asleep: ended when it hears, without a question") {
      // Out of reach: a set logged here waits, 20 min pass with nothing asked, the workout keeps going.
      var f = following()
      let (logJSON, _) = try f.log(SetValues(reps: 10, weight: 60, rir: nil), now: at(60), outstanding: [])!
      check(f.timeout(now: at(60 + 20 * 60), reachable: false) == FollowTimeout.none, "no contact: no question")
      check(f.current?.isActive == true, "still following")
      // Asleep: the app comes back from its file and then reads the phone's end (context or userInfo).
      var g = try JSONDecoder().decode(FollowData.self, from: JSONEncoder().encode(f))
      check(g.end(LinkEnd(sessionId: sidA, save: true, endedAt: at(30 * 60)), now: at(90 * 60))
              == .finish(save: true, endedAt: at(30 * 60)), "saved as the phone ended it, at its time")
      check(g.timeout(now: at(90 * 60), reachable: false) == FollowTimeout.none, "nothing asked while it saves")
      check(g.end(LinkEnd(sessionId: sidA, save: true, endedAt: at(30 * 60)), now: at(90 * 60)) == .ignored,
            "the end's second copy: one workout in Health")
      _ = g.finished(ok: true)
      check(g.current == nil, "ended")
      check(g.outbox.map(\.json) == [logJSON], "the set logged meanwhile still goes to the phone (Revisar there)")
      g.transferFinished(json: logJSON, ok: true)
      check(g.outbox.count == 1, "delivered, still kept (M5)")
      g.confirm(LinkAck(owner: owner, sessionId: sidA, seqs: [1]))
      check(g.outbox.isEmpty, "until the phone confirmed it")
    }

    run("the phone's end without saving still saves a workout with a set; none, nothing to save") {
      var f = following(live(done: ["101:1"]))
      check(f.end(LinkEnd(sessionId: sidA, save: false, endedAt: at(30)), now: at(31))
            == .finish(save: true, endedAt: at(30)), "a set done: Health keeps it")
      check(f.book.savedUntil[sidA] == at(30), "noted as saved")
      var w = following()
      _ = try w.log(SetValues(reps: 10, weight: 60, rir: nil), now: at(5), outstanding: [])
      check(w.end(LinkEnd(sessionId: sidA, save: false, endedAt: at(30)), now: at(31))
            == .finish(save: true, endedAt: at(30)), "a set logged on the watch counts too")
      var g = following()
      check(g.end(LinkEnd(sessionId: sidA, save: false, endedAt: at(30)), now: at(31))
            == .finish(save: false, endedAt: at(30)) && g.book.savedUntil[sidA] == nil, "no set: not saved")
      var h = following()
      check(h.end(LinkEnd(sessionId: sidA, save: true, endedAt: at(30)), now: at(31))
            == .finish(save: true, endedAt: at(30)), "Salvar saves")
    }

    run("timers: 20 min asks the phone, no answer asks nothing on the watch, 60 min saves at the later of contact and use") {
      var f = following()
      check(f.timeout(now: at(19 * 60), reachable: true) == FollowTimeout.none, "19 min")
      check(f.timeout(now: at(20 * 60), reachable: true) == .askStatus, "20 min, reachable")
      f.askedStatus(now: at(20 * 60))
      check(f.timeout(now: at(20 * 60 + 5), reachable: true) == FollowTimeout.none, "waiting for the answer")
      check(f.timeout(now: at(50 * 60), reachable: true) == FollowTimeout.none, "no answer: no question, not asked again")
      check(f.timeout(now: at(60 * 60), reachable: true) == .autoSave(endedAt: t0), "60 min: saved by itself")
      var g = following()
      check(g.timeout(now: at(20 * 60), reachable: false) == FollowTimeout.none, "not reachable: no question")
      g.use(now: at(30 * 60))
      check(g.timeout(now: at(45 * 60), reachable: false) == FollowTimeout.none, "a tap restarts the timers")
      check(g.timeout(now: at(90 * 60), reachable: false) == .autoSave(endedAt: at(30 * 60)),
            "60 min after the last use: saved, ending at it")
      var h = following()
      _ = h.receive(live(sentAt: at(40 * 60)), copy: copy, now: at(40 * 60))
      check(h.timeout(now: at(59 * 60), reachable: false) == FollowTimeout.none, "any live restarts them")
      check(h.endHere(save: true, endedAt: h.current!.endTime) == .finish(save: true, endedAt: at(40 * 60)), "end time")
    }

    run("Encerrar ends both: asked only with sets left; its end after every waiting set; no rejoin while it waits") {
      var f = following(live(done: ["101:1"]))
      check(f.encerrarAsks, "sets left: Encerrar agora?")
      _ = try f.log(SetValues(reps: 10, weight: 60, rir: nil), now: at(50), outstanding: [])
      let plan = try f.encerrar(now: at(100), outstanding: [4])!
      check(plan.stopWatch && plan.tellPhone && plan.keepCommands && plan.endedAt == at(100), "ends both, at the tap")
      let c = decodedCommand(plan.json!)
      check(c["op"] as? String == "end" && c["seq"] as? Int == 5 && (c["at"] as? NSNumber)?.int64Value == ms(at(100))
            && c["saveToHealth"] is NSNull && c["owner"] as? String == owner, "a sequenced end after every waiting set")
      check(f.outbox.map(\.seq) == [1, 5] && f.outbox.last!.isEnd, "the set, then the end, both waiting")
      check(f.current!.phase == .ending(save: true, endedAt: at(100)) && f.book.savedUntil[sidA] == at(100),
            "saved to Health at once, at the tap: no choice after it")
      check(f.receive(live(sentAt: at(101)), copy: copy, now: at(101)) == .ignored, "its lives change nothing")
      check(f.end(LinkEnd(sessionId: sidA, save: true, endedAt: at(102)), now: at(102)) == .ignored,
            "the phone's end coming back saves nothing again")
      _ = f.finished(ok: true)
      check(f.outbox.map(\.seq) == [1], "the phone ended it: the end has nothing left to do, the set still waits")
      var g = following()
      _ = try g.encerrar(now: at(10), outstanding: [])
      _ = g.finished(ok: true)
      _ = g.ledStart(now: at(20))
      check(g.receive(live(sentAt: at(20)), copy: copy, now: at(20)) == .ignored && g.current == nil,
            "no rejoin while the end waits, even with a live built after it")
      g.transferFinished(json: g.outbox.last!.json, ok: true)
      check(g.outbox.count == 1 && g.outbox[0].delivered, "the end reached the phone: kept until it confirms (M5)")
      check(g.receive(live(sentAt: at(9)), copy: copy, now: at(21)) == .ignored, "a live from before the tap")
      check(g.receive(live(sentAt: at(22)), copy: copy, now: at(22)) != .ignored,
            "a live built after it: followed again once the end was delivered, before any ack")
      var h = following(live(setKey: "108:1", done: copy.day(11)!.pages.map(\.key).filter { $0 != "108:1" }))
      check(h.encerrarAsks, "one set left")
      _ = try h.log(SetValues(reps: 5, weight: nil, rir: nil), now: at(5), outstanding: [])
      check(!h.encerrarAsks, "none left: Encerrar ends at once")
      var k = following(live(setKey: "108:1", done: copy.day(11)!.pages.map(\.key)))
      _ = k.receive(live(sentAt: at(9), setKey: "901:1", done: copy.day(11)!.pages.map(\.key)), copy: copy, now: at(9))
      check(k.encerrarAsks, "the only set left is in an exercise added on the phone")
    }

    run("\"Encerrar agora?\" stays through the phone's lives until it is answered") {
      var f = following(live(done: ["101:1"]))
      f.current!.view.phase = .endPrompt
      _ = f.receive(live(sentAt: at(5), setKey: "102:2", done: ["101:1", "102:1"]), copy: copy, now: at(5))
      check(f.current!.view.phase == .endPrompt, "still asking")
      check(Set(f.current!.view.logs.keys) == ["101:1", "102:1"], "with the set count current")
    }

    run("a workout reopened under the same id is followed again by a live built after its end") {
      var f = following()
      _ = f.end(LinkEnd(sessionId: sidA, save: false, endedAt: at(60)), now: at(61))
      _ = f.finished(ok: true)
      _ = f.ledStart(now: at(65))
      check(f.receive(live(sentAt: at(59)), copy: copy, now: at(65)) == .ignored, "a live from before the end")
      check(f.receive(live(sentAt: at(64)), copy: copy, now: at(65)) == .began(healthStart: at(-600)),
            "built after the end: the phone reopened it")
      // With a set the first part was saved (even "Sem salvar"): the reopened part's Health starts where it ended.
      var g = following(live(done: ["101:1"]))
      _ = g.end(LinkEnd(sessionId: sidA, save: false, endedAt: at(60)), now: at(61))
      _ = g.finished(ok: true)
      _ = g.ledStart(now: at(65))
      check(g.receive(live(sentAt: at(64)), copy: copy, now: at(65)) == .began(healthStart: at(60)),
            "no overlap with the saved part")
    }

    run("following the same session again never reuses a seq the phone may hold") {
      var f = following()
      _ = try f.log(SetValues(reps: 10, weight: 60, rir: nil), now: at(5), outstanding: [])
      _ = try f.log(SetValues(reps: 10, weight: 60, rir: nil), now: at(6), outstanding: [])
      _ = f.wipe(WipePlan(.routine), now: at(7))
      _ = f.finished(ok: true)
      _ = f.ledStart(now: at(100))
      _ = f.receive(live(sentAt: at(100), lastSeq: 0), copy: copy, now: at(100))
      f.outbox.removeAll()  // delivered and swept: only the book remembers
      check(f.nextSeq(outstanding: []) == 3, "after the two sent before")
    }

    run("a failed Health save keeps the workout and asks; only missing permission discards it, and says so") {
      var f = following(live(done: ["101:1"]))
      _ = f.end(LinkEnd(sessionId: sidA, save: true, endedAt: at(60)), now: at(60))
      f.saving()
      check(f.current!.saveStarted, "the save's start is recorded")
      check(f.saveFailed(denied: false) == .ignored, "nothing discarded alone")
      check(f.current!.saveFailed && f.pendingEnd?.save == true && !f.current!.saveStarted, "kept, the question shows")
      check(f.autoEnd == nil, "no check or relaunch retries it by itself")
      check(f.retrySave() == .finish(save: true, endedAt: at(60)) && !f.current!.saveFailed, "Tentar de novo")
      _ = f.saveFailed(denied: false)
      check(f.endStopped(save: false) == .finish(save: false, endedAt: at(60)) && !f.current!.saveFailed, "Não salvar")
      var g = following(live(done: ["101:1"]))
      _ = g.end(LinkEnd(sessionId: sidA, save: true, endedAt: at(60)), now: at(60))
      check(g.saveFailed(denied: true) == .finish(save: false, endedAt: at(60)), "no permission: discarded")
      check(g.healthDeniedNotice, "and the watch says so")
    }

    run("the end's route: HealthKit; wait while recovering; never a save without a session once one had started") {
      var f = following(live(done: ["101:1"]))
      _ = f.end(LinkEnd(sessionId: sidA, save: true, endedAt: at(60)), now: at(60))
      check(f.endRoute(hasSession: true, recovering: true) == .healthKit, "a session: HealthKit")
      check(f.endRoute(hasSession: false, recovering: true) == .wait, "recovery may bring it back")
      check(f.endRoute(hasSession: false, recovering: false) == .withoutSession, "never saved: from the recorded start")
      f.saving()
      check(f.endRoute(hasSession: false, recovering: false) == .clear, "a save had started: never again")
      var h = following(live(done: ["101:1"]))
      _ = h.end(LinkEnd(sessionId: sidA, save: true, endedAt: at(60)), now: at(60))
      h.saving()
      check(FollowRecovery.decide(h, hkRecovered: false, system: false, afterGrace: true) == .clearEnded,
            "recovery agrees: cleared, not saved again")
      var d = following()
      _ = d.end(LinkEnd(sessionId: sidA, save: false, endedAt: at(60)), now: at(60))
      check(d.endRoute(hasSession: false, recovering: false) == .clear, "a discard without a session: nothing to do")
    }

    run("a switch whose old part fails to save keeps it and asks; the new part's end waits for the answer") {
      var f = following()
      check(f.partSaveFailed(start: at(-600), endedAt: at(30), nextStart: at(35), denied: false) == .hold, "kept")
      check(f.heldPart == FollowHeldPart(start: at(-600), endedAt: at(30), nextStart: at(35)), "asked")
      _ = f.end(LinkEnd(sessionId: sidA, save: true, endedAt: at(60)), now: at(60))
      check(f.endRoute(hasSession: true, recovering: false) == .wait && f.autoEnd == nil,
            "the current end waits: the session is still the old part's")
      check(f.answerPart(retry: true) == .retry(endedAt: at(30), nextStart: at(35)) && f.heldPart != nil, "Tentar de novo")
      check(f.answerPart(retry: false) == .discardThenStart(nextStart: at(35)) && f.heldPart == nil, "Não salvar")
      var g = following()
      check(g.partSaveFailed(start: at(0), endedAt: at(30), nextStart: at(35), denied: true)
            == .discardThenStart(nextStart: at(35)) && g.heldPart == nil && g.healthDeniedNotice,
            "no permission: discarded, and said")
    }

    run("a held or saving old part: a second switch waits; a relaunch starts no new session") {
      let sidC = "0193f1a2-7b00-7c3d-8e4f-00000000000c"
      var f = following()
      _ = try f.log(SetValues(reps: 10, weight: 60, rir: nil), now: at(30), outstanding: [])
      _ = f.receive(live(sidB, sentAt: at(40), start: at(35)), copy: copy, now: at(41))
      check(f.receive(live(sidC, sentAt: at(50), start: at(45)), copy: copy, now: at(51)) == .ignored,
            "the old part is being saved: the next switch waits")
      check(f.current!.sessionId == sidB, "still on the first switch's session")
      _ = f.partSaveFailed(start: f.partSaving!.start, endedAt: at(30), nextStart: at(35), denied: false)
      check(f.partSaving == nil && f.heldPart != nil, "held")
      check(f.receive(live(sidC, sentAt: at(60), start: at(45)), copy: copy, now: at(61)) == .ignored,
            "held: the next switch waits")
      check(FollowRecovery.decide(f, hkRecovered: false, system: false, afterGrace: true) == .nothing,
            "a relaunch without the old session starts no new one while the part is held")
      _ = f.answerPart(retry: false)
      f.partSaved()
      guard case .switched = f.receive(live(sidC, sentAt: at(70), start: at(45)), copy: copy, now: at(71)) else {
        return check(false, "answered: the next switch goes on")
      }
      var k = following()
      _ = try k.log(SetValues(reps: 10, weight: 60, rir: nil), now: at(30), outstanding: [])
      _ = k.receive(live(sidB, sentAt: at(40), start: at(35)), copy: copy, now: at(41))
      k.partSaved()
      guard case .switched = k.receive(live(sidC, sentAt: at(50), start: at(45)), copy: copy, now: at(51)) else {
        return check(false, "the old part saved: the next switch goes on")
      }
      var r = following()
      _ = try r.log(SetValues(reps: 10, weight: 60, rir: nil), now: at(30), outstanding: [])
      _ = r.receive(live(sidB, sentAt: at(40), start: at(35)), copy: copy, now: at(41))
      let saving = r.partSaving
      r.recoverPart(hkRecovered: true)
      check(r.heldPart == saving && r.partSaving == nil, "relaunched mid-save, the session back: kept and asked")
      var q = following()
      _ = try q.log(SetValues(reps: 10, weight: 60, rir: nil), now: at(30), outstanding: [])
      _ = q.receive(live(sidB, sentAt: at(40), start: at(35)), copy: copy, now: at(41))
      q.recoverPart(hkRecovered: false)
      check(q.heldPart == nil && q.partSaving == nil, "without the session: never saved again")
    }

    run("part 2: the phone's numbers win over the watch's own last set; without them the watch's last set is used") {
      var f = following(live(setKey: "102:1"))
      _ = try f.log(SetValues(reps: 8, weight: 70, rir: nil), now: at(5), outstanding: [])
      _ = f.receive(live(sentAt: at(10), setKey: "102:2", done: ["102:1"], lastSeq: 1, draft: vals(10, 62.5, 2),
                         epoch: ep1), copy: copy, now: at(10))
      check(draftOf(f) == SetValues(reps: 10, weight: 62.5, rir: 2), "the phone's numbers", "\(draftOf(f))")
      _ = f.receive(live(sentAt: at(15), setKey: "102:2", done: ["102:1"], lastSeq: 1, draft: vals(10, 140, 2, unit: 2),
                         epoch: ep1), copy: copy, now: at(15))
      check(f.current!.view.page.weightUnitId == 2, "the phone's unit on a copy's set")
      let (lj, _) = try f.log(SetValues(reps: 10, weight: 140, rir: 2), now: at(16), outstanding: [])!
      check((cmd(lj)["values"] as? NSDictionary)?["weightUnit"] as? Int == 2, "logged in the phone's unit")
      var g = following(live(setKey: "102:1"))
      _ = try g.log(SetValues(reps: 8, weight: 70, rir: nil), now: at(5), outstanding: [])
      _ = g.receive(live(sentAt: at(20), setKey: "102:3", done: ["102:1"], lastSeq: 1, epoch: ep1), copy: copy,
                    now: at(20))
      check(draftOf(g) == SetValues(reps: 8, weight: 70, rir: 2), "no numbers ever sent: the watch's last set (plan RIR)",
            "\(draftOf(g))")
    }

    run("part 2: done sets show the phone's logged values; a set undone on the phone leaves") {
      var f = following(live(setKey: "102:1"))
      _ = f.receive(live(sentAt: at(5), setKey: "102:1", done: ["101:1"], doneValues: ["101:1": vals(12, 55, 1)]),
                    copy: copy, now: at(5))
      let l = f.current!.view.logs["101:1"]
      check(l?.repetitions == 12 && l?.weight == 55 && l?.rir == 1, "the phone's values, not the plan's")
      _ = f.receive(live(sentAt: at(6), setKey: "102:1", done: ["101:1"], doneValues: ["101:1": vals(11, 55, 1)]),
                    copy: copy, now: at(6))
      check(f.current!.view.logs["101:1"]?.repetitions == 11, "edited on the phone after it was done")
      _ = f.receive(live(sentAt: at(8), setKey: "101:1", done: []), copy: copy, now: at(8))
      check(f.current!.view.logs["101:1"] == nil, "undone on the phone: not done here either")
    }

    run("part 2: sets of an exercise added on the phone show from the live alone and can be logged") {
      var f = following(live(setKey: "101:1"))
      _ = f.receive(live(sentAt: at(5), setKey: "x1:2", done: ["x1:1"], exercise: "Remada curvada",
                         draft: vals(12, 40, unit: 2), epoch: ep1, doneValues: ["x1:1": vals(12, 40, unit: 2)]),
                    copy: copy, now: at(5))
      let v = f.current!.view
      check(v.pages.contains { $0.key == "x1:1" } && v.page.key == "x1:2", "added pages, on the phone's set")
      check(v.page.exerciseName == "Remada curvada" && v.page.weightUnitId == 2, "its name and unit")
      check(v.logs["x1:1"]?.weight == 40, "its done set with the phone's values")
      let (json, _) = try f.log(SetValues(reps: 12, weight: 40, rir: nil), now: at(6), outstanding: [])!
      let c = cmd(json)
      check(c["setKey"] as? String == "x1:2", "logged under its own key")
      check((c["values"] as? NSDictionary)?["weightUnit"] as? Int == 2, "in its unit")
    }

    run("part 2: watch edits are sent with their base; a live that includes them, or a phone change, decides") {
      var f = following(live(setKey: "101:1", draft: vals(10, 60), epoch: ep1, rev: 1))
      let j1 = try f.edit(SetValues(reps: 11, weight: 60, rir: nil), now: at(1))
      let c1 = cmd(j1)
      check(c1["op"] as? String == "draft" && c1["seq"] is NSNull, "a draft command, no seq")
      check(c1["base"] as? NSDictionary == ["epoch": ep1, "rev": 1, "edit": 1], "its base", "\(c1)")
      check(draftOf(f) == SetValues(reps: 11, weight: 60, rir: nil), "shown at once")
      let c2 = cmd(try f.edit(SetValues(reps: 12, weight: 60, rir: nil), now: at(2)))
      check((c2["base"] as? NSDictionary)?["edit"] as? Int == 2 && (c2["base"] as? NSDictionary)?["rev"] as? Int == 1,
            "a fast second turn: the next edit on the same rev")
      _ = f.receive(live(sentAt: at(3), setKey: "101:1", draft: vals(11, 60), epoch: ep1, rev: 1, watchEdit: 1),
                    copy: copy, now: at(3))
      check(draftOf(f).reps == 12, "a live with only the first edit doesn't overwrite the second")
      _ = f.receive(live(sentAt: at(4), setKey: "101:1", draft: vals(12, 60), epoch: ep1, rev: 1, watchEdit: 2),
                    copy: copy, now: at(4))
      check(f.current!.draft!.pending.isEmpty, "included: nothing pending")
      _ = try f.edit(SetValues(reps: 13, weight: 60, rir: nil), now: at(5))
      _ = f.receive(live(sentAt: at(6), setKey: "101:1", draft: vals(9, 65), epoch: ep1, rev: 2, watchEdit: 2),
                    copy: copy, now: at(6))
      check(draftOf(f) == SetValues(reps: 9, weight: 65, rir: nil) && f.current!.draft!.pending.isEmpty,
            "a phone change wins; the watch's edit is dropped")
      _ = try f.edit(SetValues(reps: 14, weight: 65, rir: nil), now: at(7))
      _ = f.receive(live(sentAt: at(8), setKey: "101:1", draft: vals(9, 65), epoch: ep2, rev: 2, watchEdit: 0),
                    copy: copy, now: at(8))
      check(draftOf(f).reps == 9 && f.current!.draft!.pending.isEmpty, "a phone restart (new epoch) wins")
      let c3 = cmd(try f.edit(SetValues(reps: 15, weight: 65, rir: nil), now: at(9)))
      check((c3["base"] as? NSDictionary)?["edit"] as? Int == 5, "the counter never goes back", "\(c3)")
    }

    run("part 2: the edit counter continues from live.watchEdit; edits only for the phone's open set") {
      var f = following(live(setKey: "101:1", draft: vals(10, 60), epoch: ep1, rev: 1, watchEdit: 7))
      let c = cmd(try f.edit(SetValues(reps: 11, weight: 60, rir: nil), now: at(1)))
      check((c["base"] as? NSDictionary)?["edit"] as? Int == 8, "after a watch restart: above the phone's", "\(c)")
      var g = following(live(setKey: "101:1", draft: vals(10, 60)))
      check(try g.edit(SetValues(reps: 11, weight: 60, rir: nil), now: at(1)) == nil, "no phone version: not sent")
      var h = following(live(setKey: "102:1", done: ["101:1"], draft: vals(10, 60), epoch: ep1))
      _ = try h.select(index: 0, now: at(1), reachable: true)
      check(try h.edit(SetValues(reps: 11, weight: 60, rir: nil), now: at(2)) == nil, "a done set: not sent")
    }

    run("part 2: with the phone on the overview (no draft) an edit isn't sent but waits; an edit it dropped shows no more") {
      // The phone on the exercise's overview: it names set 101:1 as the next one, without a draft.
      var f = following(live(setKey: "101:1", epoch: ep1, rev: 1))
      check(try f.edit(SetValues(reps: 10, weight: 65, rir: nil), now: at(1)) == nil, "not sent")
      check(draftOf(f).weight == 65 && f.current?.draft?.pending.isEmpty == true
              && f.current?.draft?.waiting?["101:1"]?.weight == 65, "it waits, shown", "\(draftOf(f))")
      // Edited while the phone showed the set, which went to the overview before the edit came: dropped there.
      var g = following(live(setKey: "101:1", draft: vals(10, 60), epoch: ep1, rev: 1))
      _ = try g.edit(SetValues(reps: 10, weight: 65, rir: nil), now: at(1))
      check(draftOf(g).weight == 65, "shown while the phone takes edits")
      _ = g.receive(live(sentAt: at(5), setKey: "101:1", epoch: ep1, rev: 1, watchEdit: 0), copy: copy, now: at(5))
      check(draftOf(g) == SetValues(reps: 10, weight: 60, rir: nil), "the phone's 60 again, not 65", "\(draftOf(g))")
      check(g.current?.draft?.pending.isEmpty == true, "the edit is gone")
      g.editUnanswered(key: "101:1")
      _ = g.reachableAgain()
      check(try g.resendEdit() == nil, "and never sent again")
      // Two edits, then dropped: the numbers from before the first.
      var h = following(live(setKey: "101:1", draft: vals(10, 60), epoch: ep1, rev: 1))
      _ = try h.edit(SetValues(reps: 10, weight: 65, rir: nil), now: at(1))
      _ = try h.edit(SetValues(reps: 10, weight: 70, rir: nil), now: at(2))
      _ = h.receive(live(sentAt: at(5), setKey: "101:1", epoch: ep1, rev: 1, watchEdit: 0), copy: copy, now: at(5))
      check(draftOf(h).weight == 60, "before the first edit", "\(draftOf(h))")
      // The phone took the first in (its live says 65), then went to the overview before the second: 65.
      var i = following(live(setKey: "101:1", draft: vals(10, 60), epoch: ep1, rev: 1))
      _ = try i.edit(SetValues(reps: 10, weight: 65, rir: nil), now: at(1))
      _ = i.receive(live(sentAt: at(3), setKey: "101:1", draft: vals(10, 65), epoch: ep1, rev: 1, watchEdit: 1),
                    copy: copy, now: at(3))
      _ = try i.edit(SetValues(reps: 10, weight: 70, rir: nil), now: at(4))
      _ = i.receive(live(sentAt: at(5), setKey: "101:1", epoch: ep1, rev: 1, watchEdit: 1), copy: copy, now: at(5))
      check(draftOf(i).weight == 65, "the phone's last one", "\(draftOf(i))")
    }

    run("part 2: Ajustar without the phone's draft asks the phone to the set; the edit waits until it is sent or logged") {
      // The phone on the exercise's overview (101:1 next, no draft); Ajustar opens on 101:1.
      var f = following(live(setKey: "101:1", epoch: ep1, rev: 1))
      let i1 = f.current!.view.pages.firstIndex { $0.key == "101:1" }!
      let i2 = f.current!.view.pages.firstIndex { $0.key == "102:1" }!
      check(f.phoneTakesNoEdit(index: i1), "no draft: the phone is asked to go to the set")
      let sel = cmd(try f.select(index: i1, now: at(1), reachable: true))
      check(sel["op"] as? String == "select" && sel["setKey"] as? String == "101:1", "select, even for the shown set")
      _ = try f.edit(SetValues(reps: 10, weight: 65, rir: nil), now: at(2))
      // Going back (Ajustar closed) and a live still without the draft: the edit stays.
      _ = f.receive(live(sentAt: at(3), setKey: "101:1", epoch: ep1, rev: 1), copy: copy, now: at(3))
      check(draftOf(f).weight == 65 && f.current?.draft?.waiting?["101:1"] != nil, "kept after going back",
            "\(draftOf(f))")
      let used = f.current!.lastUse
      check(try f.sendWaiting(now: at(3)) == nil && f.current!.lastUse == used,
            "the phone takes no edit yet: nothing sent, and a live is no use of the watch")
      // The phone reaches the set first, with its 60: the watch's 65 shows and goes as an edit of that version.
      _ = f.receive(live(sentAt: at(4), setKey: "101:1", draft: vals(10, 60), epoch: ep1, rev: 1), copy: copy, now: at(4))
      check(draftOf(f).weight == 65, "the phone's number doesn't replace it", "\(draftOf(f))")
      check(!f.phoneTakesNoEdit(index: i1), "the phone has the set's draft now")
      let c = cmd(try f.sendWaiting(now: at(4)))
      check(c["op"] as? String == "draft" && (c["values"] as? NSDictionary)?["weight"] as? Double == 65
              && c["base"] as? NSDictionary == ["epoch": ep1, "rev": 1, "edit": 1], "sent on the phone's version", "\(c)")
      check(f.current?.draft?.waiting?["101:1"] == nil && f.current?.draft?.pending["101:1"]?.before == vals(10, 60),
            "pending now, the phone's 60 before it")
      check(try f.sendWaiting(now: at(4)) == nil, "sent once")
      _ = f.receive(live(sentAt: at(5), setKey: "101:1", draft: vals(10, 65), epoch: ep1, rev: 1, watchEdit: 1),
                    copy: copy, now: at(5))
      check(draftOf(f).weight == 65 && f.current?.draft?.pending.isEmpty == true, "the phone took it in")

      // The watch moves on to the next set before the phone reached 101:1: the edit stays with 101:1, never 102:1's.
      var g = following(live(setKey: "101:1", epoch: ep1, rev: 1))
      _ = try g.select(index: i1, now: at(1), reachable: true)
      _ = try g.edit(SetValues(reps: 10, weight: 65, rir: nil), now: at(2))
      _ = try g.select(index: i2, now: at(3), reachable: true)
      _ = g.receive(live(sentAt: at(4), setKey: "102:1", draft: vals(8, 50), epoch: ep1, rev: 3), copy: copy, now: at(4))
      check(try g.sendWaiting(now: at(4)) == nil && draftOf(g).weight == 50, "102:1 keeps the phone's numbers")
      check(SessionEngine.draft(g.current!.view, at: i1).weight == 65, "101:1 still shows the edit")
      _ = try g.select(index: i1, now: at(5), reachable: true)
      _ = g.receive(live(sentAt: at(6), setKey: "101:1", draft: vals(10, 60), epoch: ep1, rev: 1), copy: copy, now: at(6))
      let back = cmd(try g.sendWaiting(now: at(6)))
      check((back["values"] as? NSDictionary)?["weight"] as? Double == 65 && back["setKey"] as? String == "101:1",
            "back on 101:1 with the phone there: sent", "\(back)")

      // Logged on the watch: the log carries the values, nothing waits.
      var h = following(live(setKey: "101:1", epoch: ep1, rev: 1))
      _ = try h.edit(SetValues(reps: 10, weight: 65, rir: nil), now: at(1))
      _ = try h.log(SetValues(reps: 10, weight: 65, rir: nil), now: at(2), outstanding: [])
      check(h.current?.draft?.waiting?.isEmpty == true, "logged here: gone")
      // Logged on the phone: gone too, and never sent.
      var k = following(live(setKey: "101:1", epoch: ep1, rev: 1))
      _ = try k.edit(SetValues(reps: 10, weight: 65, rir: nil), now: at(1))
      _ = k.receive(live(sentAt: at(2), setKey: "102:1", done: ["101:1"], draft: vals(8, 50), epoch: ep1, rev: 2,
                         doneValues: ["101:1": vals(10, 60)]), copy: copy, now: at(2))
      check(k.current?.draft?.waiting?.isEmpty == true, "logged on the phone: gone")
      check(k.current!.view.logs["101:1"]?.weight == 60, "the phone's logged 60 stands")
    }

    run("part 2: a waiting edit never overwrites a newer phone change of the set; the same version still takes it") {
      // Out of reach with the phone on 101:1's overview (rev 1): the watch's 65 waits. Then the phone changes the set
      // itself to 70 (rev 2): when the link returns, the phone's newer 70 stays.
      var f = following(live(setKey: "101:1", draft: nil, epoch: ep1, rev: 1))
      let i1 = f.current!.view.pages.firstIndex { $0.key == "101:1" }!
      let shown = SessionEngine.draft(f.current!.view, at: i1)
      _ = try f.edit(SetValues(reps: 10, weight: 65, rir: nil), now: at(1))
      _ = f.receive(live(sentAt: at(9), setKey: "101:1", draft: vals(10, 70), epoch: ep1, rev: 2), copy: copy, now: at(9))
      check(try f.sendWaiting(now: at(9)) == nil, "not sent over the phone's newer change")
      check(draftOf(f).weight == 70 && f.current?.draft?.waiting?["101:1"] == nil, "the phone's 70", "\(draftOf(f))")
      // The phone changed it and went back to the overview: dropped, and the set shows what it did before the edit.
      var g = following(live(setKey: "101:1", epoch: ep1, rev: 1))
      _ = try g.edit(SetValues(reps: 10, weight: 65, rir: nil), now: at(1))
      _ = try g.edit(SetValues(reps: 10, weight: 67.5, rir: nil), now: at(2))
      _ = g.receive(live(sentAt: at(9), setKey: "101:1", epoch: ep1, rev: 2), copy: copy, now: at(9))
      check(g.current?.draft?.waiting?["101:1"] == nil && draftOf(g) == shown, "dropped, the numbers from before",
            "\(draftOf(g))")
      // A later edit after one was sent and taken in starts from the phone's new numbers.
      var n = following(live(setKey: "101:1", epoch: ep1, rev: 1))
      _ = try n.edit(SetValues(reps: 10, weight: 65, rir: nil), now: at(1))
      _ = n.receive(live(sentAt: at(2), setKey: "101:1", draft: vals(10, 60), epoch: ep1, rev: 1), copy: copy, now: at(2))
      _ = try n.sendWaiting(now: at(2))
      _ = n.receive(live(sentAt: at(3), setKey: "101:1", draft: vals(10, 65), epoch: ep1, rev: 1, watchEdit: 1),
                    copy: copy, now: at(3))
      _ = n.receive(live(sentAt: at(4), setKey: "101:1", epoch: ep1, rev: 1, watchEdit: 1), copy: copy, now: at(4))
      _ = try n.edit(SetValues(reps: 10, weight: 75, rir: nil), now: at(5))
      _ = n.receive(live(sentAt: at(9), setKey: "101:1", epoch: ep1, rev: 2, watchEdit: 1), copy: copy, now: at(9))
      check(draftOf(n).weight == 65, "dropped: the 65 the phone had taken in", "\(draftOf(n))")
      // A phone restart (new epoch) since the edit: dropped too.
      var h = following(live(setKey: "101:1", epoch: ep1, rev: 1))
      _ = try h.edit(SetValues(reps: 10, weight: 65, rir: nil), now: at(1))
      _ = h.receive(live(sentAt: at(9), setKey: "101:1", draft: vals(10, 60), epoch: ep2, rev: 1), copy: copy, now: at(9))
      check(try h.sendWaiting(now: at(9)) == nil && draftOf(h).weight == 60, "a new epoch: the phone's 60")
      // Edited while the phone was on another set: the version of 101:1 the watch last saw is the base.
      var k = following(live(setKey: "101:1", draft: vals(10, 60), epoch: ep1, rev: 3))
      _ = k.receive(live(sentAt: at(2), setKey: "102:1", draft: vals(8, 50), epoch: ep1, rev: 0), copy: copy, now: at(2))
      _ = try k.select(index: i1, now: at(3), reachable: false)
      _ = try k.edit(SetValues(reps: 10, weight: 65, rir: nil), now: at(4))
      _ = k.receive(live(sentAt: at(9), setKey: "101:1", draft: vals(10, 60), epoch: ep1, rev: 3), copy: copy, now: at(9))
      check(cmd(try k.sendWaiting(now: at(9)))["op"] as? String == "draft", "unchanged since (rev 3): sent")
      var m = following(live(setKey: "101:1", draft: vals(10, 60), epoch: ep1, rev: 3))
      _ = m.receive(live(sentAt: at(2), setKey: "102:1", draft: vals(8, 50), epoch: ep1, rev: 0), copy: copy, now: at(2))
      _ = try m.select(index: i1, now: at(3), reachable: false)
      _ = try m.edit(SetValues(reps: 10, weight: 65, rir: nil), now: at(4))
      _ = m.receive(live(sentAt: at(9), setKey: "101:1", draft: vals(10, 72), epoch: ep1, rev: 4), copy: copy, now: at(9))
      check(try m.sendWaiting(now: at(9)) == nil && draftOf(m).weight == 72, "changed since (rev 4): the phone's 72")
      // The phone's app restarted (new epoch) after the watch last saw 101:1 at rev 3: the first edit after it
      // counts on rev 0 of the new epoch, so the unchanged set takes it.
      var r = following(live(setKey: "101:1", draft: vals(10, 60), epoch: ep1, rev: 3))
      _ = r.receive(live(sentAt: at(2), setKey: "102:1", draft: vals(8, 50), epoch: ep2, rev: 0), copy: copy, now: at(2))
      _ = try r.select(index: i1, now: at(3), reachable: false)
      _ = try r.edit(SetValues(reps: 10, weight: 65, rir: nil), now: at(4))
      _ = r.receive(live(sentAt: at(9), setKey: "101:1", draft: vals(10, 60), epoch: ep2, rev: 0), copy: copy, now: at(9))
      let rc = cmd(try r.sendWaiting(now: at(9)))
      check((rc["values"] as? NSDictionary)?["weight"] as? Double == 65, "unchanged since the restart: sent", "\(rc)")
    }

    run("part 2: an edit without a reply is asked again with status and sent once more only on the same version") {
      var f = following(live(setKey: "101:1", draft: vals(10, 60), epoch: ep1, rev: 1))
      let j = try f.edit(SetValues(reps: 11, weight: 60, rir: nil), now: at(1))!
      f.editUnanswered(key: "101:1")
      check(f.reachableAgain(), "reachable again: ask status")
      _ = f.receive(live(sentAt: at(5), setKey: "101:1", draft: vals(10, 60), epoch: ep1, rev: 1, watchEdit: 0),
                    copy: copy, now: at(5))
      check(try f.resendEdit() == j, "same version: the newest edit again")
      check(try f.resendEdit() == nil, "only once")
      f.editUnanswered(key: "101:1")
      _ = f.reachableAgain()
      _ = f.receive(live(sentAt: at(6), setKey: "101:1", draft: vals(10, 60), epoch: ep1, rev: 1, watchEdit: 0),
                    copy: copy, now: at(6))
      check(try f.resendEdit() == nil, "a second failure after the resend: not sent again")
      var g = following(live(setKey: "101:1", draft: vals(10, 60), epoch: ep1, rev: 1))
      _ = try g.edit(SetValues(reps: 11, weight: 60, rir: nil), now: at(1))
      g.editUnanswered(key: "101:1")
      _ = g.receive(live(sentAt: at(5), setKey: "101:1", draft: vals(9, 60), epoch: ep1, rev: 2), copy: copy, now: at(5))
      check(try g.resendEdit() == nil && draftOf(g).reps == 9, "the phone changed it meanwhile: its values win")
    }

    run("part 2: a swipe out of reach asks status when the phone is back, once") {
      var f = following(live(setKey: "101:1"))
      check(try f.select(index: 2, now: at(1), reachable: false) == nil, "not sent")
      check(f.reachableAgain(), "asks status")
      check(!f.reachableAgain(), "once")
      f.sendFailed()
      check(f.reachableAgain(), "a failed send asks too")
    }

    run("part 2: a switch that waits behind a held part gets idle, not the old session's live") {
      var f = following()
      _ = try f.log(SetValues(reps: 10, weight: 60, rir: nil), now: at(30), outstanding: [])
      check(!f.switchWaits(live(sidB, sentAt: at(40))), "nothing held: the switch goes on")
      _ = f.receive(live(sidB, sentAt: at(40), start: at(35)), copy: copy, now: at(41))
      let sidC = "0193f1a2-7b00-7c3d-8e4f-00000000000c"
      check(f.switchWaits(live(sidC, sentAt: at(50))), "the old part is being saved: idle")
      check(!f.switchWaits(live(sidB, sentAt: at(50))), "the current session's own live: the follow's live")
      _ = f.partSaveFailed(start: at(-600), endedAt: at(30), nextStart: at(35), denied: false)
      check(f.switchWaits(live(sidC, sentAt: at(60))), "held: idle")
      f.partSaved()
      check(!f.switchWaits(live(sidC, sentAt: at(70))), "answered: the switch goes on")
    }

    run("a wipe while waiting ends the led start's session; a led start during Encerrar's save waits its turn") {
      var f = FollowData()
      _ = f.ledStart(now: t0)
      check(f.wipe(WipePlan(.routine), now: at(5)) == .stopWaiting && !f.isFollowing, "the waiting session ends")
      var g = following()
      _ = try g.encerrar(now: at(10), outstanding: [])
      check(g.ledStart(now: at(11)) == .waitTurn, "the save runs: the start waits")
      check(g.finished(ok: true), "then runs")
      check(g.ledStart(now: at(40), waited: true) == .startHealthKit(askStatus: true), "and asks the phone for status")
      var h = FollowData()
      check(h.ledStart(now: at(0)) == .startHealthKit(askStatus: false), "a fresh start uses the phone's live")
    }

    run("an answer from the phone closes the 20 min check: the next quiet 20 min ask again") {
      var f = following()
      f.askedStatus(now: at(20 * 60))
      _ = f.receive(live(sentAt: at(20 * 60 + 30)), copy: copy, now: at(20 * 60 + 30))
      check(f.current!.statusAskedAt == nil, "answered")
      check(f.timeout(now: at(40 * 60 + 30), reachable: true) == .askStatus, "asked again 20 min later")
    }

    run("an expired login (a wipe that isn't full) saves where the part ended; a new login follows on from there") {
      var f = following(live(done: ["101:1"]))
      f.use(now: at(300))
      check(f.wipe(WipePlan(.routine), now: at(310)) == .finish(save: true, endedAt: at(300)), "saved at the last use")
      _ = f.finished(ok: true)
      _ = f.ledStart(now: at(400))
      check(f.receive(live(sentAt: at(400)), copy: copy, now: at(400)) == .began(healthStart: at(300)),
            "the next follow starts at the saved end")
      var g = following()
      check(g.wipe(WipePlan(.routine), now: at(10)) == .finish(save: false, endedAt: at(0)), "no set: discarded")
      var h = following(live(done: ["101:1"]))
      check(h.wipe(WipePlan(.all), now: at(10)) == .finish(save: false, endedAt: at(0)), "a full wipe discards")
    }

    run("rest and taps: a known rest only when it ends more than 2 s ahead, once; a phone log without rest taps") {
      var f = following()
      let r = LinkRest(endsAt: ms(at(90)), total: 90)
      check(f.receive(live(sentAt: at(1), setKey: "102:1", done: ["101:1"], rest: r), copy: copy, now: at(1))
            == .accepted(tap: .restStart, alertAt: ms(at(90))), "a new rest")
      check(f.receive(live(sentAt: at(2), setKey: "102:1", done: ["101:1"], rest: r), copy: copy, now: at(2))
            == .accepted(tap: nil, alertAt: nil), "the same rest again: no second tap")
      let near = LinkRest(endsAt: ms(at(4)), total: 60)
      check(f.receive(live(sentAt: at(3), setKey: "102:2", done: ["101:1", "102:1"], rest: near), copy: copy, now: at(3))
            == .accepted(tap: .logged, alertAt: nil), "a rest ending within 2 s: no alert, a log tap")
      check(f.receive(live(sentAt: at(5), setKey: "102:3", done: ["101:1", "102:1", "102:2"]), copy: copy, now: at(5))
            == .accepted(tap: .logged, alertAt: nil), "a phone log without rest")
    }

    run("the display: the copy's day, the phone's set, draft and exercise; a stale copy shows the phone's set alone") {
      let f = following(live(setKey: "102:2", done: ["101:1", "102:1"], exercise: "Supino inclinado",
                             draft: LinkValues(reps: 9, weight: 62.5, rir: 1)))
      let v = f.current!.view
      check(v.pages.count == copy.day(11)!.pages.count, "the copy's pages")
      check(v.page.key == "102:2" && v.page.exerciseName == "Supino inclinado", "current set, swapped exercise name")
      check(v.page.reps == 9 && v.page.weight == 62.5 && v.page.rir == 1, "the phone's draft")
      check(Set(v.logs.keys) == ["101:1", "102:1"], "done")
      var g = FollowData()
      _ = g.ledStart(now: t0)
      var other = live(setKey: "901:1", exercise: "Remada")
      other.routineId = 99
      _ = g.receive(other, copy: copy, now: t0)
      check(g.current!.view.pages.map(\.key) == ["901:1"] && g.current!.view.page.exerciseName == "Remada",
            "the phone's one set")
      check(g.canLog, "and it can be logged")
    }

    run("link drop: a set logged on the watch starts the rest by the shared rule and shows the next set") {
      var f = following(live(setKey: "102:1", done: ["101:1"]))
      f.dropped()
      check(f.current!.phase == .dropped, "dropped")
      let (_, tap) = try f.log(SetValues(reps: 10, weight: 60, rir: nil), now: at(10), outstanding: [])!
      check(tap == .restStart && f.current!.view.rest?.total == 90, "102:1 rests 90 s")
      check(f.current!.setKey == "102:2", "the next planned set")
      check(f.current!.knownRests.contains(ms(at(100))), "its own rest is known")
    }

    run("+30 s and Pular apply here first and name the rest they acted on") {
      var f = following()
      let r = LinkRest(endsAt: ms(at(90)), total: 90)
      _ = f.receive(live(sentAt: at(1), setKey: "102:1", done: ["101:1"], rest: r), copy: copy, now: at(1))
      let add = decodedCommand(try f.restCommand(.addRest, now: at(10), outstanding: [])!)
      check((add["rest"] as? NSNumber)?.int64Value == ms(at(90)), "+30 s names the old end")
      check(f.current!.view.rest?.endsAt == at(120) && f.current!.knownRests.contains(ms(at(120))), "moved here")
      let skip = decodedCommand(try f.restCommand(.skipRest, now: at(11), outstanding: [])!)
      check((skip["rest"] as? NSNumber)?.int64Value == ms(at(120)) && f.current!.view.rest == nil, "Pular")
      check(f.outbox.map(\.seq) == [1, 2], "both wait for the phone")
    }

    run("recovery keeps following, carries out a pending end, restarts at the Health start") {
      var f = following()
      check(FollowRecovery.decide(f, hkRecovered: true, system: true, afterGrace: false) == .resume, "recovered")
      check(FollowRecovery.decide(f, hkRecovered: false, system: false, afterGrace: false) == .waitGrace, "grace")
      check(FollowRecovery.decide(f, hkRecovered: false, system: false, afterGrace: true) == .restart(at: at(-600)),
            "restart at the Health start")
      _ = f.end(LinkEnd(sessionId: sidA, save: true, endedAt: at(60)), now: at(60))
      check(FollowRecovery.decide(f, hkRecovered: true, system: false, afterGrace: false) == .resume, "end after recovery")
      check(FollowRecovery.decide(f, hkRecovered: false, system: false, afterGrace: true)
            == .endWithoutSession(save: true, endedAt: at(60)), "no session: saved from the recorded start")
      check(FollowRecovery.decide(FollowData(), hkRecovered: true, system: true, afterGrace: false) == .nothing,
            "no follow: today's rules")
    }

    run("a summary an earlier build left waiting for its Health answer is saved at the tap after the update") {
      var f = following(live(done: ["101:1"]))
      f.current!.phase = .stopped(endedAt: at(100))
      f.upgradeStopped()
      check(f.current!.phase == .ending(save: true, endedAt: at(100)) && f.book.savedUntil[sidA] == at(100),
            "now a pending save at the tap")
      check(f.autoEnd.map { $0.save && $0.endedAt == at(100) } == true, "recovery runs it")
      var g = following()
      g.upgradeStopped()
      check(g.current!.phase == .following, "anything else stays")
    }

    run("follow state round-trips through follow.json") {
      var f = following(live(done: ["101:1"]))
      _ = try f.log(SetValues(reps: 10, weight: 60, rir: nil), now: at(5), outstanding: [])
      _ = try f.encerrar(now: at(6), outstanding: [])
      let back = try JSONDecoder().decode(FollowData.self, from: try JSONEncoder().encode(f))
      check(back == f, "same state after a relaunch")
    }

    finish()
  }
}
