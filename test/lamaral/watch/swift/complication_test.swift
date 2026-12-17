// sources: test/lamaral/watch/swift/harness.swift tool/lamaral/watch/FreyaWatchCore/Protocol.swift tool/lamaral/watch/FreyaWatchCore/Localizer.swift tool/lamaral/watch/FreyaWatchCore/SetFormat.swift tool/lamaral/watch/FreyaWatchCore/Session.swift tool/lamaral/watch/FreyaWatchCore/Queue.swift tool/lamaral/watch/FreyaWatchCore/Home.swift tool/lamaral/watch/FreyaWatchCore/Complication.swift
// Freya watch complications (plan v5 §2.2, security review W-F6): the 7-midnight timeline, the Monday week reset,
// running / stale-running entries, Smart Stack relevance from the usual hour, the dimmed texts without day names and
// the allow-listed snapshot.
import Foundation

@main
struct ComplicationTests {
  static func main() {
    let tz = TimeZone(identifier: "America/Sao_Paulo")!
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = tz
    let copy = basicCopy()  // days7 2026-12-17 (Thu) … 2026-12-23, week 2/4
    let now = iso("2026-12-17T14:00:00.000Z")  // 11:00 local
    func local(_ d: Int, _ h: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h))! }
    let idle = ComplicationSnapshot.make(copy: copy, queue: EventQueue(), running: nil)

    run("timeline: now + 6 midnights from days7, reload after the 7th day") {
      let (entries, reload) = ComplicationTimeline.build(idle, now: now, tz: tz)
      check(entries.map(\.date) == [now] + (18...23).map { local($0) }, "dates", "\(entries.map(\.date))")
      check(reload == local(24), "reload at the midnight after the last day", "\(reload)")
      check(entries.map(\.dayName) == ["Treino A", nil, "Treino B", nil, "Treino A", "Treino B", nil], "day names")
      check(entries.map(\.isRest) == [false, true, false, true, false, false, true], "rest days")
      check(entries.allSatisfy { $0.kind == .idle && $0.relevance == nil }, "idle, no relevance without a usual hour")
    }

    run("timeline: the week count resets at Monday midnight") {
      let entries = ComplicationTimeline.build(idle, now: now, tz: tz).entries
      check(entries.map(\.week.done) == [2, 2, 2, 2, 0, 0, 0], "done", "\(entries.map(\.week.done))")
      check(entries.allSatisfy { $0.week.target == 4 }, "target kept")
    }

    run("timeline: running session ticks from its start, falls back to idle after 6 h") {
      var s = try SessionEngine.start(copy: copy, dayId: 11, now: now.addingTimeInterval(-600), ids: FakeIDs().next).0
      let snap = ComplicationSnapshot.make(copy: copy, queue: EventQueue(), running: s)
      let entries = ComplicationTimeline.build(snap, now: now, tz: tz).entries
      check(entries[0].kind == .running && entries[0].start == now.addingTimeInterval(-600)
            && entries[0].dayName == "Treino A", "running now")
      let stale = now.addingTimeInterval(-600 + ComplicationTimeline.staleRunning)
      check(entries.contains { $0.date == stale && $0.kind == .idle }, "idle at the stale cut-off")
      check(entries.filter { $0.date >= stale }.allSatisfy { $0.kind == .idle }, "idle afterwards")
      _ = SessionEngine.end(&s, now: now)
      let ended = ComplicationSnapshot.make(copy: copy, queue: EventQueue(), running: s)
      check(ComplicationTimeline.build(ended, now: now, tz: tz).entries[0].kind == .idle, "ended → idle")
    }

    run("Smart Stack: relevance window around the median of the last 3 start hours, training days only") {
      var meta = WatchMeta()
      check(meta.usualHour == nil, "no hour before 3 sessions")
      for h in [19, 7, 18, 17] { meta.noteStart(local(10, h), tz: tz) }
      check(meta.recentStartHours == [7, 18, 17] && meta.usualHour == 17, "median of the last 3", "\(meta.recentStartHours)")
      let snap = ComplicationSnapshot.make(copy: copy, queue: EventQueue(), running: nil, usualHour: meta.usualHour)
      let entries = ComplicationTimeline.build(snap, now: now, tz: tz).entries
      let on = entries.filter { ($0.relevance?.score ?? 0) > 0 }
      check(on.map(\.date) == [17, 19, 21, 22].map { local($0, 16) }, "window starts (16:00) on training days",
            "\(on.map(\.date))")
      check(on.allSatisfy { $0.relevance?.duration == 3 * 3600 }, "3 h windows")
      check(entries.contains { $0.date == local(17, 19) && $0.relevance?.score == 0 }, "score 0 after the window")
      check(!entries.contains { $0.date == local(18, 16) }, "no window on a rest day")
      let decoded = ComplicationSnapshot.decode(try snap.data())
      check(decoded == snap, "usualHour round-trips")
    }

    run("texts: idle, running and the PT/EN forms") {
      let e = ComplicationTimeline.build(idle, now: now, tz: tz).entries
      check(ComplicationText.rectangular(e[0], dimmed: false, PT).map(\.text) == ["Hoje · Treino A", "2/4 treinos"], "rect idle")
      check(ComplicationText.rectangular(e[1], dimmed: false, PT).map(\.text) == ["Hoje · Descanso", "2/4 treinos"], "rect rest")
      check(ComplicationText.inline(e[0], dimmed: false, PT).text == "Treino A · 2/4", "inline idle")
      check(ComplicationText.cornerLabel(e[0], dimmed: false, PT).text == "Treino A", "corner label")
      let r = ComplicationEntry(date: now, kind: .running, dayName: "Treino A", week: Week(done: 2, target: 4), start: now)
      check(ComplicationText.rectangular(r, dimmed: false, PT).map(\.text) == ["Treino A", "Em andamento"], "rect running")
      check(ComplicationText.rectangular(e[0], dimmed: true, EN).map(\.text) == ["Workout · 2/4"], "EN dimmed")
      check(ComplicationText.rectangular(e[0], dimmed: false, EN).map(\.text) == ["Today · Treino A", "2/4 workouts"], "EN idle")
      let empty = ComplicationTimeline.build(nil, now: now, tz: tz)
      check(empty.entries == [ComplicationEntry(date: now, kind: .empty)] && empty.reloadAfter == local(18), "no snapshot")
      let past = ComplicationTimeline.build(idle, now: local(25, 9), tz: tz).entries
      check(past.count == 1 && past[0].dayName == nil
            && ComplicationText.rectangular(past[0], dimmed: false, PT).map(\.text) == ["Freya", "0/4 treinos"],
            "after days7: no day name, the new week", "\(past)")
      check(ComplicationText.fraction(Week(done: 2, target: 4)) == 0.5 && ComplicationText.fraction(Week(done: 1, target: 0)) == 0,
            "ring fraction")
    }

    run("dimmed (Always-On, locked): `Treino · 2/4` + timer only, never a day name") {
      let names = ["Treino A", "Treino B"]
      let r = ComplicationEntry(date: now, kind: .running, dayName: "Treino A", week: Week(done: 2, target: 4), start: now)
      for e in ComplicationTimeline.build(idle, now: now, tz: tz).entries + [r] {
        let lines = ComplicationText.rectangular(e, dimmed: true, PT)
          + [ComplicationText.inline(e, dimmed: true, PT), ComplicationText.cornerLabel(e, dimmed: true, PT)]
        for l in lines {
          check(!names.contains { l.text.contains($0) } && !l.sensitive, "no name dimmed", l.text)
        }
        check(ComplicationText.rectangular(e, dimmed: true, PT).map(\.text) == ["Treino · \(e.week.done)/4"], "dimmed rect")
        // undimmed: every text carrying a name is marked sensitive (privacySensitive in the view)
        for l in ComplicationText.rectangular(e, dimmed: false, PT) + [ComplicationText.inline(e, dimmed: false, PT)]
        where names.contains(where: { l.text.contains($0) }) {
          check(l.sensitive, "name marked sensitive", l.text)
        }
      }
    }

    run("snapshot: strict decode, allow-listed keys only, no weight/reps/exercise keys") {
      let s = try SessionEngine.start(copy: copy, dayId: 11, now: now, ids: FakeIDs().next).0
      let snap = ComplicationSnapshot.make(copy: copy, queue: EventQueue(), running: s, usualHour: 18)
      let data = try snap.data()
      check(ComplicationSnapshot.decode(data) == snap, "round trip")
      let keys = allKeys(try JSONSerialization.jsonObject(with: data))
      check(keys == ComplicationSnapshot.allowedKeys.subtracting(["closed"]), "the allow-list (no closes queued)", "\(keys.symmetricDifference(ComplicationSnapshot.allowedKeys))")
      for bad in ["weight", "rep", "rir", "exercise", "page", "routine", "ownerName", "set"] {
        check(!ComplicationSnapshot.allowedKeys.contains { $0.lowercased().contains(bad.lowercased()) }, "no \(bad) key")
      }
      let text = String(decoding: data, as: UTF8.self)
      for name in Home.exerciseNames(copy.days[0]) { check(!text.contains(name), "no exercise name") }
      func mutated(_ f: (NSMutableDictionary) -> Void) -> Data {
        let o = (try! JSONSerialization.jsonObject(with: data, options: .mutableContainers)) as! NSMutableDictionary
        f(o)
        return try! JSONSerialization.data(withJSONObject: o)
      }
      check(ComplicationSnapshot.decode(mutated { $0["exerciseName"] = "Supino" }) == nil, "unknown top-level key")
      check(ComplicationSnapshot.decode(mutated { ($0["session"] as! NSMutableDictionary)["weight"] = 60 }) == nil, "nested key")
      check(ComplicationSnapshot.decode(mutated { $0["usualHour"] = 24 }) == nil, "hour out of range")
      check(ComplicationSnapshot.decode(mutated { $0["v"] = 2 }) == nil, "unknown version")
    }

    run("D6: a copy from last week resets to 0, then this week's unconfirmed closes are added") {
      // copy exported on Thu 2026-12-17 (2/4); now = Tue 2026-12-22, one session closed here today, not yet confirmed
      let ids = FakeIDs()
      var q = EventQueue()
      let tue = local(22, 18)
      var s = try SessionEngine.start(copy: copy, dayId: 11, now: tue, ids: ids.next).0
      try q.enqueue(SessionEngine.end(&s, now: tue.addingTimeInterval(3000)), ownerName: nil, now: tue)
      var s2 = try SessionEngine.start(copy: copy, dayId: 11, now: local(18, 18), ids: ids.next).0
      try q.enqueue(SessionEngine.end(&s2, now: local(18, 19)), ownerName: nil, now: tue)  // last week, unconfirmed
      let snap = ComplicationSnapshot.make(copy: copy, queue: q, running: nil)
      check(snap.closed == ["2026-12-18", "2026-12-22"], "closed local days", "\(snap.closed)")
      let after = tue.addingTimeInterval(3600)
      let e = ComplicationTimeline.build(snap, now: after, tz: tz).entries
      check(e[0].week == Week(done: 1, target: 4), "this week: 0 + 1 unconfirmed", "\(e[0].week)")
      check(ComplicationTimeline.build(snap, now: local(18, 20), tz: tz).entries[0].week.done == 3, "last week: phone 2 + the unconfirmed close of Fri 18")
      var d = WatchData(); d.copy = copy
      check(Home.week(copy, queue: q, now: after) == Week(done: 1, target: 4), "Hoje shows the same count")
      check(Home.week(copy, queue: EventQueue(), now: now) == Week(done: 2, target: 4), "same week: the phone's count")
    }

    run("zone: midnights and today follow the copy's zone, not the watch's") {
      let tokyo = TimeZone(identifier: "Asia/Tokyo")!
      let (entries, reload) = ComplicationTimeline.build(idle, now: now, tz: tokyo)
      check(entries[1].date == local(18) && reload == local(24), "São Paulo midnights with a Tokyo watch")
      check(idle.zone == "America/Sao_Paulo", "snapshot zone")
      var bad = idle; bad.zone = "Mars/Olympus"
      check(ComplicationSnapshot.decode(try bad.data()) == nil, "unknown zone rejected")
    }

    run("today by local date: Action button / handle(_:) / Hoje") {
      var d = WatchData(); d.copy = copy
      let day11 = copy.days.first { $0.dayId == 11 }!
      check(Home.state(d, queue: EventQueue(), now: now) == .training(day11), "days7[0] is today → copy.today")
      check(Home.state(d, queue: EventQueue(), now: local(18, 9)) == .restDay(next: copy.days7[2]), "next day is rest")
      check(Home.state(d, queue: EventQueue(), now: local(21, 9)) == .training(day11), "Mon: Treino A by name")
      let b = Home.state(d, queue: EventQueue(), now: local(19, 9))
      if copy.days.contains(where: { $0.name == "Treino B" && !$0.pages.isEmpty }) {
        check(b != .restDay(next: nil), "Sat: Treino B by name")
      } else {
        check(b == .restDay(next: copy.days7[4]), "Sat: Treino B has no pages in the copy → nothing starts")
      }
      check(Home.state(d, queue: EventQueue(), now: local(25, 9)) == .restDay(next: nil), "copy too old → nothing starts")
      check(Home.state(d, queue: EventQueue(), now: local(16, 23)) == .restDay(next: nil), "before days7 → nothing")
      var dup = copy
      dup.days.append(Day(dayId: 99, name: "Treino A", iteration: 1, isRest: false, pages: day11.pages))
      d.copy = dup
      check(Home.state(d, queue: EventQueue(), now: local(21, 9)) == .restDay(next: dup.days7[5]), "ambiguous name → nothing")
    }

    run("WatchMeta: an old meta.json without recentStartHours still decodes") {
      let old = Data(#"{"wiped":false,"review":0,"hrMissing":true}"#.utf8)
      let m = try JSONDecoder().decode(WatchMeta.self, from: old)
      check(m.hrMissing && m.recentStartHours.isEmpty, "defaults")
    }

    finish()
  }
}
