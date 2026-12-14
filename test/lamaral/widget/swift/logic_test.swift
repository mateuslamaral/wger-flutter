// sources: tool/lamaral/swift/widget/freya_widget_shared.swift tool/lamaral/swift/widget/freya_widget_logic.swift
// Freya widget: host tests T1–T24 for FreyaTodayLogic (health runbooks/freya-widget-PLAN.md §10.2), compiled with the
// shared + logic snippets by `tool/lamaral/test.sh swift` (first line). Prints PASS <name> per case; exit 1 on failure.
import Foundation

var failures = 0
var passed = 0

func check(_ ok: Bool, _ name: String, _ detail: @autoclosure () -> String = "", line: Int = #line) {
  if !ok {
    failures += 1
    print("FAIL \(name) (line \(line)) \(detail())")
  }
}

func run(_ name: String, _ body: () -> Void) {
  let before = failures
  body()
  if failures == before {
    passed += 1
    print("PASS \(name)")
  }
}

/// The process zone (TimeZone.current) for cases where the device zone matters.
func setDeviceZone(_ id: String) {
  setenv("TZ", id, 1)
  tzset()
  NSTimeZone.resetSystemTimeZone()
}

let sp = "America/Sao_Paulo"

func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0, zone: String = sp) -> Date {
  var c = Calendar(identifier: .gregorian)
  c.timeZone = TimeZone(identifier: zone)!
  return c.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
}

func ymd(_ y: Int, _ m: Int, _ d: Int) -> String { String(format: "%04d-%02d-%02d", y, m, d) }

typealias S = FreyaWidgetSnapshot

func trainDay(_ date: String, name: String = "Treino A", n: Int = 6, more: Int = 2) -> S.Day {
  S.Day(date: date, kind: "train", dayId: 31, name: name, exercises: (1...n).map { "Ex \($0)" }, more: more)
}

/// Mon 14 … Tue 29 Dec 2026, all train unless `kinds` says otherwise.
func snapshot(
  locale: String = "pt", zone: String = sp, status: String = "active", start: String = "2026-12-01",
  end: String = "2027-02-22", daysState: String = "hydrated", fetchedAt: Date? = at(2026, 12, 14, 8),
  days: [S.Day]? = nil, sessionDates: [String] = [], targets: [S.WeekTarget]? = nil, weight: S.Weight? = nil,
  routine: Bool = true
) -> S {
  let ds = days ?? (14...29).map { trainDay(ymd(2026, 12, $0)) }
  return S(
    v: 1, writtenAt: 1_765_752_130, owner: "0badf00d", zone: zone, locale: locale, routineStatus: status,
    routine: routine ? S.Routine(id: 12, name: "Hipertrofia", start: start, end: end) : nil,
    daysState: daysState, daysFetchedAt: daysState == "hydrated" ? fetchedAt.map { Int($0.timeIntervalSince1970) } : nil,
    days: daysState == "hydrated" ? ds : [],
    week: S.Week(
      start: "2026-12-14", sessionDates: sessionDates,
      targets: targets ?? [S.WeekTarget(start: "2026-12-14", m: 4), S.WeekTarget(start: "2026-12-21", m: 3)]),
    weight: weight)
}

func model(_ s: S?, _ d: Date, weight: Bool = false) -> FreyaTodayModel {
  FreyaTodayLogic.model(s, at: d, showWeight: weight, preferredLanguages: ["pt-BR"])
}

@main
struct FreyaWidgetLogicTests {
  static func main() {
    setDeviceZone(sp)

    run("T1 noFile_noData") {
      check(FreyaTodayLogic.decode(nil) == nil, "decode nil")
      let m = model(nil, at(2026, 12, 14, 9))
      check(m.state == .noData, "state", "\(m.state)")
      check(m.body == "Abra a Freya", "body", m.body ?? "nil")
      check(m.routineId == nil && !m.showWeight, "no link, no weight")
    }

    run("T2 wrongVersion_noData / oversize_noData") {
      let s = snapshot()
      var data = try! JSONEncoder().encode(s)
      check(FreyaTodayLogic.decode(data) == s, "v1 round-trips")
      var obj = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
      obj["v"] = 2
      data = try! JSONSerialization.data(withJSONObject: obj)
      check(FreyaTodayLogic.decode(data) == nil, "v2")
      check(FreyaTodayLogic.decode(Data(repeating: 0x20, count: 20_000)) == nil, "20 KB")
      check(FreyaTodayLogic.decode(Data("{".utf8)) == nil, "garbage")
    }

    run("T3 today_train") {
      let m = model(snapshot(), at(2026, 12, 14, 9))
      check(m.state == .train, "state", "\(m.state)")
      check(m.header == "Hoje · seg 14", "header", m.header)
      check(m.exercises.count == 6 && m.more == 2, "exercises", "\(m.exercises) +\(m.more)")
      check(m.dayName == "Treino A" && m.body == nil, "dayName")
      check(m.routineId == 12, "routine link")
    }

    run("T4 midnight_rollover") {
      var days = (14...29).map { trainDay(ymd(2026, 12, $0)) }
      days[1] = S.Day(date: "2026-12-15", kind: "rest", dayId: 34, name: "Descanso", exercises: [], more: 0)
      let s = snapshot(days: days)
      let cal = FreyaTodayLogic.calendar(zone: sp)
      let now = at(2026, 12, 14, 21)
      let e = FreyaTodayLogic.entryDates(now: now, calendar: cal)
      check(e.count == 8, "8 dates", "\(e.count)")
      check(e[0] == now && e[1] == at(2026, 12, 15) && e[7] == at(2026, 12, 21), "midnights", "\(e)")
      check(model(s, e[1]).state == .rest, "Tue rest")
    }

    run("T5 restDay / noneDay") {
      let rest = snapshot(days: [S.Day(date: "2026-12-14", kind: "rest", dayId: 2, name: "Descanso", exercises: [], more: 0)])
      check(model(rest, at(2026, 12, 14, 9)).body == "Descanso", "rest")
      let none = snapshot(days: [S.Day(date: "2026-12-14", kind: "none", dayId: nil, name: nil, exercises: [], more: 0)])
      let m = model(none, at(2026, 12, 14, 9))
      check(m.state == .none && m.body == "Sem treino hoje", "none", m.body ?? "nil")
    }

    run("T6 beforeStart_notStarted / afterEnd_ended") {
      let f = snapshot(status: "future", start: "2027-01-05", end: "2027-03-01", daysState: "pending")
      let m = model(f, at(2027, 1, 4, 9))
      check(m.state == .notStarted("05/01"), "notStarted", "\(m.state)")
      check(m.body == "Programa começa em 05/01", "body", m.body ?? "nil")
      check(model(snapshot(end: "2026-12-18"), at(2026, 12, 19, 9)).state == .ended, "ended")
    }

    run("T7 pending") {
      check(model(snapshot(daysState: "pending"), at(2026, 12, 14, 9)).state == .pending, "pending")
      check(
        model(snapshot(daysState: "pending"), at(2026, 12, 14, 9)).body
          == "Abra a Freya com internet para carregar o treino", "pending body")
    }

    run("T8 hint_after_2_days / stale_after_7") {
      let now = at(2026, 12, 16, 9)
      let two = model(snapshot(fetchedAt: at(2026, 12, 14, 9)), now)
      check(two.hintDays == 2 && two.state == .train, "hint", "\(String(describing: two.hintDays)) \(two.state)")
      let seven = model(snapshot(fetchedAt: at(2026, 12, 9, 9)), now)
      check(seven.state == .stale && seven.body == "Abra a Freya para atualizar", "stale", "\(seven.state)")
      let one = model(snapshot(fetchedAt: at(2026, 12, 15, 9)), now)
      check(one.hintDays == nil, "no hint at 1 day")
    }

    run("T9 outside_window_unknownDay") {
      let m = model(snapshot(fetchedAt: at(2026, 12, 29, 8)), at(2026, 12, 30, 9))
      check(m.state == .unknownDay, "unknownDay", "\(m.state)")
    }

    run("T10 week_target_this_week") {
      let m = model(snapshot(sessionDates: ["2026-12-14"]), at(2026, 12, 16, 9))
      check(m.weekDone == 1 && m.weekTarget == 4, "(1, 4)", "(\(m.weekDone), \(String(describing: m.weekTarget)))")
      check(m.strings.week(done: 1, target: 4, small: false) == "1/4 treinos esta semana", "text")
    }

    run("T11 week_target_next_week") {
      let m = model(snapshot(sessionDates: ["2026-12-14"]), at(2026, 12, 21))
      check(m.weekDone == 0 && m.weekTarget == 3, "(0, 3)", "(\(m.weekDone), \(String(describing: m.weekTarget)))")
    }

    run("T12 week_target_unknown") {
      let s = snapshot(sessionDates: ["2026-12-14"], targets: [S.WeekTarget(start: "2026-12-14", m: nil)])
      let m = model(s, at(2026, 12, 16, 9))
      check(m.weekTarget == nil, "nil target")
      check(m.strings.week(done: m.weekDone, target: m.weekTarget, small: false) == "1 treino esta semana", "text")
      check(m.strings.week(done: 2, target: nil, small: true) == "2 treinos", "small")
    }

    run("T13 week_rollover_resets_done") {
      let s = snapshot(sessionDates: (14...18).map { ymd(2026, 12, $0) })
      check(model(s, at(2026, 12, 18, 9)).weekDone == 5, "5 this week")
      check(model(s, at(2026, 12, 21)).weekDone == 0, "0 next Monday")
    }

    let w = S.Weight(value: 82.4, unit: "kg", date: "2026-12-14")

    run("T14 weight_hidden_when_toggle_off") {
      let m = model(snapshot(weight: w), at(2026, 12, 14, 9), weight: false)
      check(m.weight == nil && !m.weightMissing && !m.showWeight, "hidden")
      let on = model(snapshot(weight: w), at(2026, 12, 14, 9), weight: true)
      check(on.weight == w && on.strings.weight(w) == "82,4 kg", "shown on")
    }

    run("T15 weight_missing_when_on_without_data") {
      let m = model(snapshot(), at(2026, 12, 14, 9), weight: true)
      check(m.weightMissing && m.strings.weightOpen == "Peso: abra a Freya", "missing")
    }

    run("T16 weight_relative_dates") {
      let cal = FreyaTodayLogic.calendar(zone: sp)
      let now = at(2026, 12, 14, 9)
      for (lang, expected) in [("pt", ["hoje", "ontem", "há 3 dias"]), ("en", ["today", "yesterday", "3 days ago"])] {
        let str = FreyaTodayStrings.for(lang)
        let got = ["2026-12-14", "2026-12-13", "2026-12-11"].map {
          FreyaTodayLogic.relativeWeightDate($0, at: now, calendar: cal, strings: str)
        }
        check(got == expected, "relative \(lang)", "\(got)")
      }
      let m = model(snapshot(weight: S.Weight(value: 82.4, unit: "kg", date: "2026-12-11")), now, weight: true)
      check(m.weightAge == "há 3 dias", "model weightAge", m.weightAge ?? "nil")
    }

    run("T17 dst_midnights_newYork") {
      let ny = "America/New_York"
      let cal = FreyaTodayLogic.calendar(zone: ny)
      let now = at(2026, 3, 7, 22, zone: ny)
      let e = FreyaTodayLogic.entryDates(now: now, calendar: cal)
      check(e.count == 8, "8 dates", "\(e.count)")
      check(e.contains(at(2026, 3, 8, zone: ny)), "Sun 8 Mar 00:00 present")
      let keys = e.dropFirst().map { FreyaTodayLogic.dayKey($0, calendar: cal) }
      check(keys == (8...14).map { ymd(2026, 3, $0) }, "consecutive, no skip or duplicate", "\(keys)")
      check(e.dropFirst().allSatisfy { cal.component(.hour, from: $0) == 0 }, "all local midnights")
    }

    run("T18 urls") {
      check(FreyaTodayLogic.routineURL(12)?.absoluteString == "wger://freya/routine/12", "12")
      check(FreyaTodayLogic.routineURL(nil) == nil && FreyaTodayLogic.routineURL(0) == nil, "nil")
      check(FreyaTodayLogic.weekURL.absoluteString == "wger://freya/week", "week")
      check(FreyaTodayLogic.weightURL.absoluteString == "wger://freya/weight", "weight")
    }

    run("T19 english_locale") {
      let rest = snapshot(
        locale: "en", days: [S.Day(date: "2026-12-14", kind: "rest", dayId: 2, name: "Rest", exercises: [], more: 0)],
        sessionDates: ["2026-12-14", "2026-12-15"])
      let m = model(rest, at(2026, 12, 16, 9))
      let mon = model(rest, at(2026, 12, 14, 9))
      check(mon.body == "Rest day" && mon.header == "Today · Mon 14", "rest", "\(mon.body ?? "nil") \(mon.header)")
      check(m.strings.week(done: m.weekDone, target: m.weekTarget, small: false) == "2/4 workouts this week", "week")
      check(m.strings.weight(w) == "82.4 kg", "decimal point")
    }

    run("T20 owner_zone_not_device_zone_at_2330") {
      setDeviceZone("Europe/Lisbon")
      defer { setDeviceZone(sp) }
      var days = (14...29).map { trainDay(ymd(2026, 12, $0)) }
      days[1] = S.Day(date: "2026-12-15", kind: "rest", dayId: 34, name: "Descanso", exercises: [], more: 0)
      let s = snapshot(days: days, sessionDates: ["2026-12-14"], targets: [S.WeekTarget(start: "2026-12-14", m: 4)])
      let now = at(2026, 12, 14, 23, 30)  // = Tue 02:30 in Lisbon
      let m = model(s, now)
      check(m.state == .train && m.header == "Hoje · seg 14", "Mon in São Paulo", "\(m.state) \(m.header)")
      check(m.weekDone == 1 && m.weekTarget == 4, "São Paulo's Monday week")
      let e = FreyaTodayLogic.entryDates(now: now, calendar: FreyaTodayLogic.calendar(zone: s.zone))
      check(e[1] == at(2026, 12, 15), "next entry Tue 00:00 São Paulo", "\(e[1])")
      check(e[1] == at(2026, 12, 15, 3, zone: "Europe/Lisbon"), "= 03:00 Lisbon")
      check(model(s, e[1]).state == .rest, "Tue rest")
    }

    run("T21 bad_zone_falls_back_to_current") {
      setDeviceZone(sp)
      for z in ["", "Mars/Base"] {
        let id = FreyaTodayLogic.calendar(zone: z).timeZone.identifier
        check(id == sp, "zone '\(z)'", id)
      }
      check(FreyaTodayLogic.calendar(zone: "Europe/Lisbon").firstWeekday == 2, "weeks from Monday")
    }

    // --- implementation-review fixes (build 09) ---------------------------------------------------------------
    run("T22 standBy_hides_dayName_exercises_weight (C1 / security F1)") {
      let m = model(snapshot(weight: S.Weight(value: 82.4, unit: "kg", date: "2026-12-12")), at(2026, 12, 14, 9),
        weight: true)
      check(m.state == .train && m.dayName != nil, "a train day with a name")
      let home = FreyaTodayLogic.visibility(m, showsBackground: true)
      check(home == FreyaTodayVisibility(dayName: true, exercises: true, weight: true), "Home Screen", "\(home)")
      let standBy = FreyaTodayLogic.visibility(m, showsBackground: false)
      check(standBy == FreyaTodayVisibility(dayName: false, exercises: false, weight: false), "StandBy", "\(standBy)")
      let rest = model(snapshot(days: [S.Day(date: "2026-12-14", kind: "rest", dayId: 2, name: "Descanso",
        exercises: [], more: 0)]), at(2026, 12, 14, 9))
      check(!FreyaTodayLogic.visibility(rest, showsBackground: true).dayName, "no day name on a rest day")
    }

    run("T23 noData_follows_phone_language (N4)") {
      let en = FreyaTodayLogic.model(nil, at: at(2026, 12, 14, 9), showWeight: false, preferredLanguages: ["en-US"])
      check(en.body == "Open Freya" && en.header == "Freya", "EN", en.body ?? "nil")
      let pt = FreyaTodayLogic.model(nil, at: at(2026, 12, 14, 9), showWeight: false, preferredLanguages: ["pt-PT"])
      check(pt.body == "Abra a Freya", "PT", pt.body ?? "nil")
      let none = FreyaTodayLogic.model(nil, at: at(2026, 12, 14, 9), showWeight: false, preferredLanguages: [])
      check(none.body == "Open Freya", "no language → EN", none.body ?? "nil")
      // With a snapshot the snapshot's locale wins over the phone's.
      let s = snapshot(locale: "en", status: "bogus")
      let m = FreyaTodayLogic.model(s, at: at(2026, 12, 14, 9), showWeight: false, preferredLanguages: ["pt-BR"])
      check(m.state == .noData && m.body == "Open Freya", "snapshot locale", m.body ?? "nil")
    }

    run("T24 file_in_backup_excluded_folder (security F3)") {
      let container = FileManager.default.temporaryDirectory.appendingPathComponent("freya-f3-\(UUID().uuidString)")
      defer { try? FileManager.default.removeItem(at: container) }
      do {
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        let url = try FreyaWidgetShared.prepareFolder(in: container)
        check(url.path.hasSuffix("/Freya/freya-widget.json"), "path", url.path)
        let folder = url.deletingLastPathComponent()
        let ex = try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        check(ex == true, "folder excluded from backup", "\(String(describing: ex))")
        _ = try FreyaWidgetShared.prepareFolder(in: container)  // idempotent
        try Data("{}".utf8).write(to: url, options: .atomic)
        let again = try FreyaWidgetShared.prepareFolder(in: container)
        check(again == url && FileManager.default.fileExists(atPath: url.path), "idempotent, file kept")
        check(FreyaWidgetShared.fileURL(in: container) == url, "fileURL(in:) = the prepared path")
      } catch {
        check(false, "no throw", "\(error)")
      }
    }

    print("\(passed) passed, \(failures) failed")
    exit(failures == 0 ? 0 : 1)
  }
}
