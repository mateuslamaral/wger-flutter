/// Freya widget: the pure timeline logic (plan §4, §6.3). Foundation only (no SwiftUI/WidgetKit types) and its own
/// `import Foundation` (contract delta 2026-12-14: compiles standalone, so a future watch target can share it);
/// tool/lamaral/checks/widget.sh compiles it on the macOS host for the T1–T21 logic tests. Appended to
/// RestWidget.swift (extension only). Every date is cut in the snapshot's `zone` (the owner's profile zone), never
/// in the phone's current zone; an empty or unknown zone falls back to the device zone.
import Foundation

/// What the widget shows for one timeline entry (plan §4.1).
enum FreyaTodayState: Equatable {
  case noData, noRoutine, notStarted(String), ended, pending, train, rest, none, unknownDay, stale
}

/// Every PT-BR / EN text the widget renders, chosen by `snapshot.locale` ("pt" → PT-BR, anything else → EN).
/// The labelled state texts (openFreya … weightOpen) are the fixed, unredacted texts; the Dart side mirrors them in
/// widgetLockScreenTextsPt/En (test MOD4 reads this file). Texts with numbers are built by the functions below.
struct FreyaTodayStrings: Equatable {
  let isPt: Bool
  let appName: String
  let today: String
  let openFreya: String
  let noRoutine: String
  let ended: String
  let pending: String
  let rest: String
  let noWorkout: String
  let refresh: String
  let weightOpen: String
  let weightTitle: String
  /// Gregorian weekday 1 (Sunday) … 7 (Saturday).
  let weekdays: [String]
  let months: [String]

  static let pt = FreyaTodayStrings(
    isPt: true,
    appName: "Freya",
    today: "Hoje",
    openFreya: "Abra a Freya",
    noRoutine: "Nenhum programa ativo",
    ended: "Programa encerrado",
    pending: "Abra a Freya com internet para carregar o treino",
    rest: "Descanso",
    noWorkout: "Sem treino hoje",
    refresh: "Abra a Freya para atualizar",
    weightOpen: "Peso: abra a Freya",
    weightTitle: "PESO",
    weekdays: ["dom", "seg", "ter", "qua", "qui", "sex", "sáb"],
    months: ["jan", "fev", "mar", "abr", "mai", "jun", "jul", "ago", "set", "out", "nov", "dez"])

  static let en = FreyaTodayStrings(
    isPt: false,
    appName: "Freya",
    today: "Today",
    openFreya: "Open Freya",
    noRoutine: "No active program",
    ended: "Program ended",
    pending: "Open Freya online to load your workout",
    rest: "Rest day",
    noWorkout: "No workout today",
    refresh: "Open Freya to refresh",
    weightOpen: "Weight: open Freya",
    weightTitle: "WEIGHT",
    weekdays: ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"],
    months: ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"])

  static func `for`(_ locale: String) -> FreyaTodayStrings { locale == "pt" ? pt : en }

  /// "Hoje · seg 14" / "Today · Mon 14" (weekday: 1 = Sunday … 7 = Saturday).
  func header(weekday: Int, day: Int) -> String {
    let i = min(max(weekday, 1), 7) - 1
    return "\(today) · \(weekdays[i]) \(day)"
  }

  /// "Programa começa em 05/01" / "Program starts Jan 5" from the routine's "YYYY-MM-DD" start.
  func startDate(_ ymd: String) -> String {
    let p = ymd.split(separator: "-").compactMap { Int($0) }
    guard p.count == 3, (1...12).contains(p[1]) else { return ymd }
    return isPt ? String(format: "%02d/%02d", p[2], p[1]) : "\(months[p[1] - 1]) \(p[2])"
  }

  func notStarted(_ formatted: String) -> String {
    isPt ? "Programa começa em \(formatted)" : "Program starts \(formatted)"
  }

  /// Medium: "2/4 treinos esta semana" · "2 treinos esta semana" · "1 treino esta semana".
  /// Small: "2/4 treinos" · "2 treinos" · "1 treino".
  func week(done: Int, target: Int?, small: Bool) -> String {
    let plural = target != nil || done != 1
    let count = target.map { "\(done)/\($0)" } ?? "\(done)"
    let noun = isPt ? (plural ? "treinos" : "treino") : (plural ? "workouts" : "workout")
    if small { return "\(count) \(noun)" }
    return "\(count) \(noun) \(isPt ? "esta semana" : "this week")"
  }

  /// "82,4 kg" / "82.4 kg".
  func weight(_ w: FreyaWidgetSnapshot.Weight) -> String {
    let n = String(format: "%.1f", w.value)
    return "\(isPt ? n.replacingOccurrences(of: ".", with: ",") : n) \(w.unit)"
  }

  /// hoje / ontem / há 3 dias · today / yesterday / 3 days ago.
  func relative(days: Int) -> String {
    switch days {
    case ...0: return isPt ? "hoje" : "today"
    case 1: return isPt ? "ontem" : "yesterday"
    default: return isPt ? "há \(days) dias" : "\(days) days ago"
    }
  }

  /// "Atualizado há 3 dias" / "Updated 3 days ago".
  func updated(days: Int) -> String { isPt ? "Atualizado há \(days) dias" : "Updated \(days) days ago" }

  func more(_ n: Int) -> String { "+\(n)" }
}

struct FreyaTodayModel: Equatable {
  let date: Date
  let state: FreyaTodayState
  /// "Hoje · seg 14" for day states, "Hoje" otherwise, "Freya" without data.
  let header: String
  /// The text under the header for every state except train (which shows dayName + exercises).
  let body: String?
  let routineId: Int?
  let dayName: String?
  let exercises: [String]
  let more: Int
  let weekDone: Int
  let weekTarget: Int?
  let showWeight: Bool
  let weight: FreyaWidgetSnapshot.Weight?
  let weightMissing: Bool
  /// "há N dias" for the weight's date, when shown.
  let weightAge: String?
  /// Days since the plan was last fetched, 2…6 (the footer hint); nil otherwise.
  let hintDays: Int?
  let strings: FreyaTodayStrings
}

/// What a view may draw (plan §4.2, §8; review C1 = security F1). Where the system removes the container background
/// (StandBy and similar: `showsWidgetContainerBackground == false`) the day name, the exercises and the weight are
/// hidden outright, whatever the redaction; the header, state texts and week count stay.
struct FreyaTodayVisibility: Equatable {
  let dayName: Bool
  let exercises: Bool
  let weight: Bool
}

enum FreyaTodayLogic {
  static let hintAfterDays = 2
  static let staleAfterDays = 7
  static let horizonMidnights = 7
  static let weekURL = URL(string: "wger://freya/week")!
  static let weightURL = URL(string: "wger://freya/weight")!

  /// Nil when missing, larger than maxBytes, undecodable or not schema v1 (→ noData; never throws).
  static func decode(_ data: Data?) -> FreyaWidgetSnapshot? {
    guard let data, !data.isEmpty, data.count <= FreyaWidgetShared.maxBytes,
      let s = try? JSONDecoder().decode(FreyaWidgetSnapshot.self, from: data), s.v == FreyaWidgetShared.version
    else { return nil }
    return s
  }

  /// Gregorian, weeks from Monday, in the zone `zone` (else the device zone).
  static func calendar(zone: String?) -> Calendar {
    var c = Calendar(identifier: .gregorian)
    c.locale = Locale(identifier: "en_US_POSIX")
    c.firstWeekday = 2
    if let zone, !zone.isEmpty, let tz = TimeZone(identifier: zone) {
      c.timeZone = tz
    } else {
      c.timeZone = .current
    }
    return c
  }

  /// "YYYY-MM-DD" of `date` in calendar.timeZone.
  static func dayKey(_ date: Date, calendar: Calendar) -> String {
    let c = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
  }

  /// Midnight of a "YYYY-MM-DD" in calendar.timeZone.
  static func date(ofKey ymd: String, calendar: Calendar) -> Date? {
    let p = ymd.split(separator: "-").compactMap { Int($0) }
    guard p.count == 3 else { return nil }
    return calendar.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
  }

  /// The Monday (00:00) of `date`'s week.
  static func weekStart(of date: Date, calendar: Calendar) -> Date {
    let start = calendar.startOfDay(for: date)
    let weekday = calendar.component(.weekday, from: start)  // 1 = Sunday … 7 = Saturday
    let back = (weekday + 5) % 7
    return calendar.date(byAdding: .day, value: -back, to: start) ?? start
  }

  /// Whole calendar days from `from` to `to` (both cut to their day in calendar.timeZone).
  static func daysBetween(_ from: Date, _ to: Date, calendar: Calendar) -> Int {
    calendar.dateComponents([.day], from: calendar.startOfDay(for: from), to: calendar.startOfDay(for: to)).day
      ?? 0
  }

  /// `now` plus the next horizonMidnights midnights in calendar.timeZone (8 dates).
  static func entryDates(now: Date, calendar: Calendar) -> [Date] {
    let start = calendar.startOfDay(for: now)
    var out = [now]
    for i in 1...horizonMidnights {
      if let d = calendar.date(byAdding: .day, value: i, to: start), d > now, !out.contains(d) {
        out.append(d)
      }
    }
    return out
  }

  /// N = distinct session days within `date`'s Monday–Sunday week; M = the precomputed target for that week.
  static func weekCount(_ s: FreyaWidgetSnapshot, at date: Date, calendar: Calendar) -> (done: Int, target: Int?) {
    let ws = weekStart(of: date, calendar: calendar)
    let from = dayKey(ws, calendar: calendar)
    let to = dayKey(calendar.date(byAdding: .day, value: 6, to: ws) ?? ws, calendar: calendar)
    let done = Set(s.week.sessionDates.filter { $0 >= from && $0 <= to }).count
    let target = s.week.targets.first(where: { $0.start == from })?.m
    return (done, target)
  }

  static func relativeWeightDate(_ ymd: String, at date: Date, calendar: Calendar, strings: FreyaTodayStrings)
    -> String
  {
    guard let d = self.date(ofKey: ymd, calendar: calendar) else { return strings.relative(days: 0) }
    return strings.relative(days: daysBetween(d, date, calendar: calendar))
  }

  static func routineURL(_ id: Int?) -> URL? {
    guard let id, id > 0 else { return nil }
    return URL(string: "wger://freya/routine/\(id)")
  }

  static func visibility(_ m: FreyaTodayModel, showsBackground: Bool) -> FreyaTodayVisibility {
    FreyaTodayVisibility(
      dayName: showsBackground && m.state == .train && m.dayName != nil,
      exercises: showsBackground && m.state == .train,
      weight: showsBackground && m.showWeight)
  }

  /// "pt" when the first preferred language is Portuguese, else "en" (the noData texts without a snapshot, N4: the
  /// file is gone after a logout, so the last snapshot's locale is unknown; the phone's language is the best guess).
  static func language(preferred: [String]) -> String {
    (preferred.first ?? "").lowercased().hasPrefix("pt") ? "pt" : "en"
  }

  static func model(
    _ s: FreyaWidgetSnapshot?, at date: Date, showWeight: Bool,
    preferredLanguages: [String] = Locale.preferredLanguages
  ) -> FreyaTodayModel {
    guard let s else {
      let str = FreyaTodayStrings.for(language(preferred: preferredLanguages))
      return FreyaTodayModel(
        date: date, state: .noData, header: str.appName, body: str.openFreya, routineId: nil, dayName: nil,
        exercises: [], more: 0, weekDone: 0, weekTarget: nil, showWeight: false, weight: nil,
        weightMissing: false, weightAge: nil, hintDays: nil, strings: str)
    }
    let str = FreyaTodayStrings.for(s.locale)
    let cal = calendar(zone: s.zone)
    let key = dayKey(date, calendar: cal)
    let (done, target) = weekCount(s, at: date, calendar: cal)

    var age: Int?
    if s.daysState == "hydrated", let at = s.daysFetchedAt {
      age = daysBetween(Date(timeIntervalSince1970: TimeInterval(at)), date, calendar: cal)
    }

    var state: FreyaTodayState
    var day: FreyaWidgetSnapshot.Day?
    switch s.routineStatus {
    case "none": state = .noRoutine
    case "ended": state = .ended
    case "active", "future":
      if let r = s.routine, key < r.start {
        state = .notStarted(str.startDate(r.start))
      } else if let r = s.routine, key > r.end {
        state = .ended
      } else if s.routine == nil || s.daysState != "hydrated" {
        state = .pending
      } else if let a = age, a >= staleAfterDays {
        state = .stale
      } else if let d = s.days.first(where: { $0.date == key }) {
        day = d
        switch d.kind {
        case "train": state = .train
        case "rest": state = .rest
        default: state = .none
        }
      } else {
        state = .unknownDay
      }
    default: state = .noData
    }

    let isDay = state == .train || state == .rest || state == .none
    let header: String
    if state == .noData {
      header = str.appName
    } else if isDay {
      header = str.header(weekday: cal.component(.weekday, from: date), day: cal.component(.day, from: date))
    } else {
      header = str.today
    }
    let body: String?
    switch state {
    case .noData: body = str.openFreya
    case .noRoutine: body = str.noRoutine
    case .notStarted(let f): body = str.notStarted(f)
    case .ended: body = str.ended
    case .pending: body = str.pending
    case .rest: body = str.rest
    case .none: body = str.noWorkout
    case .unknownDay, .stale: body = str.refresh
    case .train: body = nil
    }

    let weight = showWeight ? s.weight : nil
    let hint: Int?
    if isDay, let a = age, a >= hintAfterDays, a < staleAfterDays { hint = a } else { hint = nil }
    return FreyaTodayModel(
      date: date, state: state, header: header, body: body,
      routineId: state == .noData || state == .noRoutine ? nil : s.routine?.id,
      dayName: state == .train ? day?.name : nil,
      exercises: state == .train ? (day?.exercises ?? []) : [],
      more: state == .train ? (day?.more ?? 0) : 0,
      weekDone: done, weekTarget: target, showWeight: showWeight && state != .noData, weight: weight,
      weightMissing: showWeight && state != .noData && s.weight == nil,
      weightAge: weight.map { relativeWeightDate($0.date, at: date, calendar: cal, strings: str) },
      hintDays: hint, strings: str)
  }
}
