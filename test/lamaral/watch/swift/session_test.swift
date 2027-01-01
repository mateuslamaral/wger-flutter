// sources: test/lamaral/watch/swift/harness.swift tool/lamaral/watch/FreyaWatchCore/Protocol.swift tool/lamaral/watch/FreyaWatchCore/Localizer.swift tool/lamaral/watch/FreyaWatchCore/SetFormat.swift tool/lamaral/watch/FreyaWatchCore/Session.swift tool/lamaral/watch/FreyaWatchCore/Queue.swift tool/lamaral/watch/FreyaWatchCore/Home.swift tool/lamaral/watch/FreyaWatchCore/Complication.swift
// Freya watch: guided session state machine (plan §2.1.2, §12; W-D13/W-D14/W-D15) on the copy_basic day.
// Pages: 0 warmup supino · 1–3 supino · 4–7 superset rosca/tríceps · 8 prancha (s) · 9 barra fixa (bw) ·
// 10 leg press (failure × plates) · 11 esteira (m, km/h).
import Foundation

let t0 = iso("2026-12-17T12:00:00.000Z")
func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }

@main
struct SessionTests {
  static func main() {
    let c = basicCopy()
    let ids = FakeIDs()

    run("start: session_open rev 1, pages frozen, first page") {
      let (s, e) = try SessionEngine.start(copy: c, dayId: 11, now: t0, ids: ids.next)
      check(e.kind == .sessionOpen && e.session.rev == 1 && e.id == s.session.id && e.log == nil, "event")
      check(s.pages == c.days[0].pages && s.index == 0 && s.phase == .active, "state")
      check(s.session.routineId == 3 && s.session.dayId == 11 && s.session.iteration == 2, "session record")
      check((try? SessionEngine.start(copy: c, dayId: 12, now: t0, ids: ids.next)) == nil, "rest day cannot start")
      check((try? SessionEngine.start(copy: c, dayId: 99, now: t0, ids: ids.next)) == nil, "unknown day")
    }

    run("warmup is not counted in Série n de N") {
      let (s, _) = try SessionEngine.start(copy: c, dayId: 11, now: t0, ids: ids.next)
      check(SessionEngine.position(s, 0) == nil, "warmup has no position")
      check(SessionEngine.position(s, 1)! == (1, 3) && SessionEngine.position(s, 3)! == (3, 3), "1..3 of 3")
      check(SessionEngine.dots(s, 0).isEmpty, "no dots on warmup")
      check(SessionEngine.counts(s) == (0, 11), "summary counts working sets only")
    }

    var s = try! SessionEngine.start(copy: c, dayId: 11, now: t0, ids: ids.next).0

    run("log → rest → next; skip rest") {
      let e = SessionEngine.log(&s, values: SessionEngine.draft(s, at: 0), now: at(30), ids: ids.next)
      check(e.kind == .logUpsert && e.log?.rev == 1 && e.log?.pageKey == "101:1", "warmup logged")
      check(s.rest?.nextIndex == 1 && s.rest?.total == 60 && s.rest?.lastKey == "101:1", "rest after warmup")
      check(SessionEngine.restRemaining(s, now: at(45)) == 45, "countdown from an absolute end date")
      SessionEngine.skipRest(&s)
      check(s.rest == nil && s.index == 1, "Pular → next page")
    }

    run("rest alert plan: taps, pause, backup (watch rest fixes 2026-12-29)") {
      var r = try! SessionEngine.start(copy: c, dayId: 11, now: t0, ids: ids.next).0
      check(RestAlertPlan.alertAt(r) == nil, "no rest, no alert")
      _ = SessionEngine.log(&r, values: SessionEngine.draft(r, at: 0), now: at(30), ids: ids.next)
      check(RestAlertPlan.afterLog(r) == .restStart, "a log that starts a rest: the rest-start tap")
      check(RestAlertPlan.alertAt(r) == r.rest?.endsAt, "rest end tap at the end date")
      SessionEngine.pause(&r, now: at(40))
      check(RestAlertPlan.alertAt(r) == nil, "no tap while paused")
      check(RestAlertPlan.afterLog(r) == .logged, "paused: no rest-start tap")
      SessionEngine.unpause(&r, now: at(50))
      check(RestAlertPlan.alertAfterResume(r, now: at(50)) == r.rest?.endsAt, "resume mid-rest: the tap comes back")
      SessionEngine.pause(&r, now: at(60))
      SessionEngine.unpause(&r, now: at(200))
      check(RestAlertPlan.alertAfterResume(r, now: at(200)) == nil, "rest ran out during the pause: no tap on resume")
      SessionEngine.skipRest(&r)
      check(RestAlertPlan.afterLog(r) == .logged && RestAlertPlan.alertAt(r) == nil, "no rest: the log tap only")
      // One tap at rest end, whichever fires first (review finding 1).
      check(RestAlertPlan.backup(appActive: true, alreadyTapped: false) == .hidden, "on screen: backup hidden")
      check(RestAlertPlan.backup(appActive: true, alreadyTapped: true) == .hidden, "on screen, tapped: hidden")
      check(RestAlertPlan.backup(appActive: false, alreadyTapped: true) == .silentBanner,
            "wrist down, in-app tap played: banner without a second tap")
      check(RestAlertPlan.backup(appActive: false, alreadyTapped: false) == .banner,
            "wrist down, no tap yet: the system taps (fallback)")
      check(RestAlertPlan.removeBackupAfterTap(appActive: true), "on screen: remove after the tap")
      check(!RestAlertPlan.removeBackupAfterTap(appActive: false), "wrist down: keep it for when the wrist comes up")
    }

    run("rest alert plan: +30 s after the end, relaunch after the end, log while paused") {
      var r = try! SessionEngine.start(copy: c, dayId: 11, now: t0, ids: ids.next).0
      _ = SessionEngine.log(&r, values: SessionEngine.draft(r, at: 0), now: at(30), ids: ids.next)
      let end = r.rest!.endsAt
      check(RestAlertPlan.alertAfterResume(r, now: end.addingTimeInterval(5)) == nil,
            "relaunch after the rest ran out: no late tap")
      SessionEngine.addRest(&r, now: end.addingTimeInterval(5))
      let moved = RestAlertPlan.alertAt(r)
      check(moved != nil && moved! > end.addingTimeInterval(5), "+30 s after the end: a new tap in the future")
      SessionEngine.skipRest(&r)
      SessionEngine.pause(&r, now: at(200))
      _ = SessionEngine.log(&r, values: SessionEngine.draft(r, at: r.index), now: at(210), ids: ids.next)
      check(RestAlertPlan.afterLog(r) == .logged && RestAlertPlan.alertAt(r) == nil, "log while paused: no rest taps")
      SessionEngine.unpause(&r, now: at(220))
      check(r.rest == nil || RestAlertPlan.alertAfterResume(r, now: at(220)) == r.rest?.endsAt,
            "resume: the rest started by that log alerts again if still running")
    }

    run("W-D14: warmup does not feed the working set; plan shown first") {
      check(SessionEngine.draft(s, at: 1) == SetValues(reps: 8, weight: 60, rir: 2), "plan draft")
      check(SessionEngine.draftIsPlan(s, at: 1), "draft is the plan")
    }

    var firstLogId = ""
    run("log with adjusted values; +30 s; next set inherits") {
      let e = SessionEngine.log(&s, values: SetValues(reps: 10, weight: 62.5, rir: 2), now: at(120), ids: ids.next)
      firstLogId = e.id
      check(e.log?.repetitions == 10 && e.log?.weight == 62.5 && e.log?.repetitionsTarget == 8 && e.log?.weightTarget == 60,
            "values + targets")
      check(s.rest?.nextIndex == 2 && SessionEngine.restRemaining(s, now: at(120)) == 90, "rest 90")
      SessionEngine.addRest(&s, now: at(130))
      check(SessionEngine.restRemaining(s, now: at(130)) == 110 && s.rest?.total == 120, "+30 s")
      check(SessionEngine.draft(s, at: 2) == SetValues(reps: 10, weight: 62.5, rir: 2), "inherits 10 × 62,5")
      check(!SessionEngine.draftIsPlan(s, at: 2), "not the plan any more")
      check(SessionEngine.dots(s, 2) == [.done, .current, .todo], "dots")
    }

    run("previous set re-logged: same id, rev + 1, no new rest") {
      SessionEngine.skipRest(&s)
      SessionEngine.select(&s, index: 1)
      let e = SessionEngine.log(&s, values: SetValues(reps: 9, weight: 62.5, rir: 2), now: at(300), ids: ids.next)
      check(e.id == firstLogId && e.log?.rev == 2, "same id rev 2", "\(e.id) \(String(describing: e.log?.rev))")
      check(s.index == 1 && s.rest == nil, "stays, no rest")
      check(s.logs.count == 2, "still two logs")
      check(e.session.rev == 1, "session rev unchanged while open")
    }

    run("finish supino") {
      SessionEngine.select(&s, index: 2)
      SessionEngine.log(&s, values: SessionEngine.draft(s, at: 2), now: at(400), ids: ids.next)
      check(s.logs["102:2"]?.repetitions == 9, "inherits the latest (re-logged) values")
      SessionEngine.skipRest(&s)
      SessionEngine.log(&s, values: SessionEngine.draft(s, at: 3), now: at(500), ids: ids.next)
      check(s.rest?.nextIndex == 4, "rest before the superset")
      SessionEngine.skipRest(&s)
    }

    run("superset: no rest inside a round, rest after its last member") {
      check(SessionEngine.supersetPosition(s, 4)! == (1, 2) && SessionEngine.supersetPosition(s, 5)! == (2, 2), "k de m")
      check(SessionEngine.nextInRound(s, 4)?.exerciseName == "Tríceps corda" && SessionEngine.nextInRound(s, 5) == nil,
            "Depois:")
      SessionEngine.log(&s, values: SessionEngine.draft(s, at: 4), now: at(600), ids: ids.next)
      check(s.rest == nil && s.index == 5, "no rest between members")
      SessionEngine.log(&s, values: SessionEngine.draft(s, at: 5), now: at(640), ids: ids.next)
      check(s.rest?.nextIndex == 6 && s.rest?.total == 90, "rest after the round")
      SessionEngine.skipRest(&s)
      SessionEngine.log(&s, values: SessionEngine.draft(s, at: 6), now: at(800), ids: ids.next)
      check(s.rest == nil && s.index == 7, "round 2 no rest")
      SessionEngine.log(&s, values: SessionEngine.draft(s, at: 7), now: at(840), ids: ids.next)
      check(s.rest?.nextIndex == 8, "rest after round 2")
      SessionEngine.skipRest(&s)
    }

    run("timed set: hold timer logs the time") {
      check(SessionEngine.isTimed(s, at: 8) && !SessionEngine.isTimed(s, at: 9), "seconds unit")
      check(SessionEngine.holdTarget(s, at: 8) == 45, "target 45 s")
      SessionEngine.startHold(&s, now: at(1000))
      check(s.hold?.key == "105:1", "holding")
      let e = SessionEngine.finishHold(&s, now: at(1045.4), ids: ids.next)
      check(e?.log?.repetitions == 45 && e?.log?.repetitionsUnitId == 3, "45 s logged",
            "\(String(describing: e?.log?.repetitions))")
      check(s.hold == nil && s.rest?.nextIndex == 9, "rest after the hold")
      SessionEngine.skipRest(&s)
    }

    run("Pular exercício") {
      SessionEngine.skipExercise(&s, now: at(1200))
      check(s.skipped.contains("106:1") && s.index == 10, "skipped barra fixa → leg press")
    }

    run("last set → Encerrar agora?; Voltar ao treino") {
      SessionEngine.log(&s, values: SetValues(reps: 15, weight: 4), now: at(1300), ids: ids.next)
      SessionEngine.skipRest(&s)
      check(s.index == 11, "esteira")
      SessionEngine.log(&s, values: SessionEngine.draft(s, at: 11), now: at(1500), ids: ids.next)
      check(s.phase == .endPrompt && s.rest == nil, "end prompt")
      SessionEngine.resume(&s)
      check(s.phase == .active, "back to workout")
      check(SessionEngine.counts(s) == (10, 11), "10 de 11", "\(SessionEngine.counts(s))")
    }

    run("pause excludes time; Encerrar closes rev 2") {
      SessionEngine.pause(&s, now: at(1600))
      check(s.isPaused, "paused")
      SessionEngine.unpause(&s, now: at(1700))
      check(SessionEngine.elapsed(s, now: at(1800)) == 1700, "elapsed minus pause")
      let e = SessionEngine.end(&s, now: at(1900))
      check(e.kind == .sessionClose && e.session.rev == 2 && e.session.end == at(1900) && s.phase == .ended, "close")
      check(SessionEngine.elapsed(s, now: at(9999)) == 1800, "frozen at end")
    }

    run("a skipped page can still be logged later") {
      var t = try SessionEngine.start(copy: c, dayId: 11, now: t0, ids: ids.next).0
      SessionEngine.select(&t, index: 9)
      SessionEngine.skipExercise(&t, now: at(10))
      check(t.index == 10, "moved on")
      SessionEngine.select(&t, index: 9)
      SessionEngine.log(&t, values: SetValues(reps: 8), now: at(20), ids: ids.next)
      check(!t.skipped.contains("106:1") && t.logs["106:1"] != nil, "logged after skip")
      check(t.index == 10, "next open page", "\(t.index)")
    }

    run("recovered flag cleared by the next log") {
      var t = try SessionEngine.start(copy: c, dayId: 11, now: t0, ids: ids.next).0
      t.recovered = true
      SessionEngine.log(&t, values: SessionEngine.draft(t, at: 0), now: at(5), ids: ids.next)
      check(!t.recovered, "banner gone")
    }

    run("hold: clamped to 3600 s, logged on its own page after a swipe away") {
      var t = try SessionEngine.start(copy: c, dayId: 11, now: t0, ids: ids.next).0
      SessionEngine.select(&t, index: 8)
      SessionEngine.startHold(&t, now: at(100))
      SessionEngine.select(&t, index: 2)  // swiped to another set, then Parar
      let e = SessionEngine.finishHold(&t, now: at(100 + 2 * 3600), ids: ids.next)
      check(e?.log?.pageKey == "105:1", "logged on the hold page", "\(String(describing: e?.log?.pageKey))")
      check(e?.log?.repetitions == 3600, "clamped to the Crown max", "\(String(describing: e?.log?.repetitions))")
      check(t.logs["102:2"] == nil && t.hold == nil, "other page untouched, hold cleared")
    }

    run("hold in minutes: snapped to the 0,5 min Crown step") {
      var cm = c
      cm.days[0].pages[8].repsUnitId = 4
      cm.days[0].pages[8].reps = 2
      var t = try SessionEngine.start(copy: cm, dayId: 11, now: t0, ids: ids.next).0
      SessionEngine.select(&t, index: 8)
      check(SessionEngine.holdTarget(t, at: 8) == 120, "2 min target")
      SessionEngine.startHold(&t, now: at(0))
      let e = SessionEngine.finishHold(&t, now: at(100), ids: ids.next)  // 1,67 min
      check(e?.log?.repetitions == 1.5, "1,5 min", "\(String(describing: e?.log?.repetitions))")
      SessionEngine.skipRest(&t)
      SessionEngine.select(&t, index: 8)
      SessionEngine.startHold(&t, now: at(200))
      check(SessionEngine.finishHold(&t, now: at(200 + 5 * 3600), ids: ids.next)?.log?.repetitions == 60, "60 min max")
    }

    run("record: enqueue first, send always, then save") {
      let (st, e) = try SessionEngine.start(copy: c, dayId: 11, now: t0, ids: ids.next)
      var calls: [String] = []
      var f = SessionEngine.record(e, state: st, enqueue: { _ in calls.append("enqueue"); return "Q" },
                                   send: { calls.append("send:\($0)") }, save: { _ in calls.append("save") })
      check(calls == ["enqueue", "send:Q", "save"] && f.isEmpty, "order", "\(calls)")
      calls = []
      struct Boom: Error {}
      f = SessionEngine.record(e, state: st, enqueue: { _ in calls.append("enqueue"); throw Boom() },
                               send: { calls.append("send:\($0 == (try? e.json()) ? "event" : "?")") },
                               save: { _ in calls.append("save") })
      check(calls == ["enqueue", "send:event", "save"], "queue write failed: still sent and saved", "\(calls)")
      check(f == ["queue.write.failed"], "failure code", "\(f)")
      f = SessionEngine.record(e, state: st, enqueue: { _ in "Q" }, send: { _ in }, save: { _ in throw Boom() })
      check(f == ["session.write.failed"], "save failure code")
    }

    run("no routine: no session (never routine id 0)") {
      var nr = c
      nr.routine = nil
      do { _ = try SessionEngine.start(copy: nr, dayId: 11, now: t0, ids: ids.next); check(false, "started") }
      catch { check(error as? SessionEngine.Failure == .noRoutine, "noRoutine") }
      var d = WatchData(); d.copy = nr
      check(Home.state(d, queue: EventQueue(), now: t0) == .firstUse, "Hoje shows the empty state")
    }

    run("W-F7 start requests: running → bring forward; training → start; else → Hoje") {
      let day = c.days.first { $0.dayId == 11 }!
      let running = try SessionEngine.start(copy: c, dayId: 11, now: t0, ids: ids.next).0
      check(StartRequest.decide(session: running, home: .training(day)) == .bringForward, "repeat while running")
      check(StartRequest.decide(session: running, home: .restDay(next: nil)) == .bringForward, "running on a rest day")
      check(StartRequest.decide(session: nil, home: .training(day)) == .start(dayId: 11), "start today")
      for h in [HomeState.restDay(next: nil), .firstUse, .loggedOut, .ownerMismatch(name: "Bia")] {
        check(StartRequest.decide(session: nil, home: h) == .openHoje, "open Hoje for \(h)")
      }
    }

    run("recovery: rebuild with the same Freya id; grace then restart; orphan/summary rules") {
      var s = try SessionEngine.start(copy: c, dayId: 11, now: t0, ids: ids.next).0
      SessionEngine.log(&s, values: SessionEngine.draft(s, at: s.index), now: at(30), ids: ids.next)
      check(Recovery.decide(freya: s, hkRecovered: true, system: true, afterGrace: false) == .resume, "system: resume")
      check(Recovery.decide(freya: s, hkRecovered: true, system: false, afterGrace: false) == .resume, "launch: resume")
      let r = Recovery.rebuilt(s)
      check(r.recovered && r.session.id == s.session.id && r.logs == s.logs && r.index == s.index, "same id, logs, page")
      check(Recovery.decide(freya: nil, hkRecovered: true, system: false, afterGrace: false) == .endOrphan, "orphan")
      check(Recovery.decide(freya: s, hkRecovered: false, system: false, afterGrace: false) == .waitGrace, "grace first")
      check(Recovery.decide(freya: s, hkRecovered: false, system: false, afterGrace: true) == .restart(at: t0),
            "restart at the Freya start after the grace")
      check(Recovery.decide(freya: s, hkRecovered: false, system: true, afterGrace: false) == .nothing, "system path never starts")
      check(Recovery.decide(freya: nil, hkRecovered: false, system: false, afterGrace: false) == .nothing, "no session")
      var ended = s
      _ = SessionEngine.end(&ended, now: at(600))
      check(Recovery.decide(freya: ended, hkRecovered: true, system: false, afterGrace: false) == .keepForSummary,
            "after Encerrar: keep for Salvar")
      check(Recovery.decide(freya: ended, hkRecovered: false, system: false, afterGrace: false) == .waitGrace,
            "ended: a late recovery gets its grace")
      check(Recovery.decide(freya: ended, hkRecovered: false, system: false, afterGrace: true) == .nothing,
            "ended, after the grace: no restart (the save route decides)")
      check(Recovery.decide(freya: ended, hkRecovered: false, system: true, afterGrace: false) == .nothing,
            "ended, system path: nothing")
    }

    run("own workout ended, Health: finish the session; none: save from the start once; a started save never twice") {
      var s = try SessionEngine.start(copy: c, dayId: 11, now: t0, ids: ids.next).0
      check(OwnHealth.route(s, hasSession: true, recovering: false) == .clear, "running: nothing to save")
      _ = SessionEngine.end(&s, now: at(600))
      check(OwnHealth.route(s, hasSession: true, recovering: false) == .healthKit, "a session: finish it")
      check(OwnHealth.route(s, hasSession: true, recovering: true) == .healthKit, "a session: finish it while recovering")
      check(OwnHealth.route(s, hasSession: false, recovering: true) == .wait, "recovery may bring it back")
      check(OwnHealth.route(s, hasSession: false, recovering: false) == .withoutSession,
            "the app stopped after Encerrar: save from the recorded start")
      s.healthSaveStarted = true
      check(OwnHealth.route(s, hasSession: false, recovering: false) == .clear, "a save had started: close, never again")
      check(OwnHealth.route(s, hasSession: true, recovering: false) == .healthKit, "its session came back: finish it")
      // The flag survives the app stopping (it is what a relaunch reads)
      let back = try JSONDecoder().decode(SessionState.self, from: JSONEncoder().encode(s))
      check(back.healthSaveStarted == true, "saved with the session")
      var old = s
      old.healthSaveStarted = nil
      check(OwnHealth.route(old, hasSession: false, recovering: false) == .withoutSession,
            "a session saved before this: never started")
    }

    run("state survives a Codable round trip (crash recovery)") {
      let data = try JSONEncoder().encode(s)
      let back = try JSONDecoder().decode(SessionState.self, from: data)
      let enc = JSONEncoder()
      enc.outputFormatting = [.sortedKeys]
      // dates are kept to the millisecond (the wire format), so compare the encoded state
      var a = back, b = s
      check(a.skipped == b.skipped, "skipped")
      a.skipped = []; b.skipped = []  // a Set encodes in any order
      check(try enc.encode(a) == enc.encode(b), "same state")
      check(back.logs.keys.sorted() == s.logs.keys.sorted() && back.index == s.index && back.phase == s.phase, "fields")
    }

    run("Encerrar treino from a set's or the rest's ⋯ menu: asks first, Voltar keeps the rest and the set") {
      var r = try SessionEngine.start(copy: c, dayId: 11, now: t0, ids: ids.next).0
      SessionEngine.log(&r, values: SessionEngine.draft(r, at: 0), now: at(30), ids: ids.next)
      let rest = r.rest
      check(rest != nil && r.index == 1, "a rest runs before set 1")
      SessionEngine.askEnd(&r)
      check(r.phase == .endPrompt, "the question, not the end")
      check(r.session.end == nil && r.session.rev == 1, "nothing closed yet")
      check(r.rest == rest && r.index == 1, "the rest and the page are kept while asking")
      SessionEngine.resume(&r)
      check(r.phase == .active && r.rest == rest && r.index == 1, "Voltar ao treino: the same rest, the same set")
      SessionEngine.pause(&r, now: at(40))
      SessionEngine.askEnd(&r)
      SessionEngine.resume(&r)
      check(r.isPaused && r.phase == .active, "a paused workout stays paused after Voltar")
    }

    finish()
  }
}
