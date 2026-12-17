// Complication timeline and texts (plan v5 §2.2 + security review W-F6), Foundation-only so the host tests cover it.
// The widget extension decodes the weight-free snapshot, asks `ComplicationTimeline.build` for its entries and
// renders `ComplicationText`. No exercise names exist in the snapshot; day names are marked sensitive and are dropped
// in the dimmed layout (Always-On, `isLuminanceReduced`, locked/redacted): `Treino · 2/4` + timer only.
import Foundation

public struct ComplicationEntry: Equatable {
  public enum Kind: Equatable { case empty, idle, running }
  public struct Relevance: Equatable {
    public var score: Float
    public var duration: TimeInterval
  }
  public var date: Date
  public var kind: Kind
  /// Idle: today's day name (nil on a rest day or a date past `days7`). Running: the session's day name.
  public var dayName: String?
  public var isRest: Bool
  public var week: Week
  /// Running only: the session start (`Text(start, style: .timer)` ticks by itself).
  public var start: Date?
  /// Smart Stack relevance (nil when the snapshot has no usual hour).
  public var relevance: Relevance?

  public init(date: Date, kind: Kind, dayName: String? = nil, isRest: Bool = false, week: Week = Week(done: 0, target: 0),
              start: Date? = nil, relevance: Relevance? = nil) {
    self.date = date; self.kind = kind; self.dayName = dayName; self.isRest = isRest; self.week = week
    self.start = start; self.relevance = relevance
  }
}

public enum ComplicationTimeline {
  public static let kind = "FreyaWatchToday"
  /// A running entry older than this falls back to idle (the app reloads at Encerrar; this covers a lost reload).
  public static let staleRunning: TimeInterval = 6 * 3600
  /// Smart Stack window around the usual hour: from 1 h before to 2 h after.
  public static let windowBefore = 1, windowAfter = 2

  /// Entries at now, at every midnight of `days7` still ahead, at the Smart Stack window edges and at the stale-running
  /// cut-off; reload after the last day so the face rolls over 7 days without the phone.
  /// `tz` is the fallback when there is no snapshot; otherwise midnights are in the snapshot's (copy's) zone.
  public static func build(_ snap: ComplicationSnapshot?, now: Date, tz: TimeZone)
    -> (entries: [ComplicationEntry], reloadAfter: Date) {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = snap.flatMap { TimeZone(identifier: $0.zone) } ?? tz
    let nextMidnight = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now))!
    guard let snap else { return ([ComplicationEntry(date: now, kind: .empty)], nextMidnight) }

    let days: [(day: Day7, start: Date)] = snap.days7
      .compactMap { d in dayStart(d.date, cal).map { (d, $0) } }
      .sorted { $0.start < $1.start }
    let end = days.last.map { cal.date(byAdding: .day, value: 1, to: $0.start)! } ?? nextMidnight
    let horizon = max(end, nextMidnight)

    var windows: [(from: Date, to: Date)] = []
    if let h = snap.usualHour {
      for d in days where !d.day.isRest && d.day.dayName != nil {
        windows.append((d.start.addingTimeInterval(Double(h - windowBefore) * 3600),
                        d.start.addingTimeInterval(Double(h + windowAfter) * 3600)))
      }
    }
    var points: Set<Date> = [now]
    for d in days where d.start > now && d.start < horizon { points.insert(d.start) }
    for w in windows {
      for p in [w.from, w.to] where p > now && p < horizon { points.insert(p) }
    }
    if let run = snap.session {
      let stale = run.start.addingTimeInterval(staleRunning)
      if stale > now && stale < horizon { points.insert(stale) }
    }

    let entries = points.sorted().map { p -> ComplicationEntry in
      let week = WeekCount.done(phone: snap.week, phoneDay: snap.days7.first?.date, closed: snap.closed, at: p, cal: cal)
      var e: ComplicationEntry
      if let run = snap.session, p >= run.start.addingTimeInterval(-60), p < run.start.addingTimeInterval(staleRunning) {
        e = ComplicationEntry(date: p, kind: .running, dayName: run.dayName, week: week, start: run.start)
      } else {
        let today = days.last { $0.start <= p && p < cal.date(byAdding: .day, value: 1, to: $0.start)! }
        e = ComplicationEntry(date: p, kind: .idle, dayName: today?.day.dayName, isRest: today?.day.isRest ?? false,
                              week: week)
      }
      if snap.usualHour != nil {
        if let w = windows.first(where: { $0.from <= p && p < $0.to }) {
          e.relevance = .init(score: 1, duration: w.to.timeIntervalSince(p))
        } else if e.kind == .running, let s = e.start {
          e.relevance = .init(score: 1, duration: s.addingTimeInterval(staleRunning).timeIntervalSince(p))
        } else {
          e.relevance = .init(score: 0, duration: 0)
        }
      }
      return e
    }
    return (entries, horizon)
  }

  public static func dayString(_ d: Date, _ cal: Calendar) -> String {
    let c = cal.dateComponents([.year, .month, .day], from: d)
    return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
  }

  static func dayStart(_ s: String, _ cal: Calendar) -> Date? {
    let parts = s.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return nil }
    return cal.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
  }

  static func monday(_ d: Date, _ cal: Calendar) -> Date {
    let start = cal.startOfDay(for: d)
    let sinceMonday = (cal.component(.weekday, from: start) + 5) % 7  // weekday 1 = Sunday
    return cal.date(byAdding: .day, value: -sinceMonday, to: start)!
  }
}

/// `N/M` at a moment (D6). The phone's `done` holds for the week of days7's first date (the copy's today) and is 0 in
/// any later week (Monday start, like the phone's `freyaMondayOf`); sessions closed here and not yet confirmed are
/// added AFTER that reset, each in the week it started.
public enum WeekCount {
  public static func done(phone: Week, phoneDay: String?, closed: [String], at p: Date, cal: Calendar) -> Week {
    let weekOfP = ComplicationTimeline.monday(p, cal)
    let phoneWeek = phoneDay.flatMap { ComplicationTimeline.dayStart($0, cal) }.map { ComplicationTimeline.monday($0, cal) }
    var done = phoneWeek.map { weekOfP > $0 ? 0 : phone.done } ?? phone.done
    done += closed.filter { day in
      ComplicationTimeline.dayStart(day, cal).map { ComplicationTimeline.monday($0, cal) == weekOfP } ?? false
    }.count
    return Week(done: done, target: phone.target)
  }
}

/// One text of a complication. `sensitive` = contains a day name: the view applies `.privacySensitive()`.
public struct ComplicationLine: Equatable {
  public var text: String
  public var sensitive: Bool
  public init(_ text: String, sensitive: Bool = false) { self.text = text; self.sensitive = sensitive }
}

public enum ComplicationText {
  public static func count(_ w: Week) -> String { "\(w.done)/\(w.target)" }

  /// The day label, or nil when there is nothing to name (empty, unknown day).
  static func label(_ e: ComplicationEntry, _ L: Localizer) -> ComplicationLine? {
    if let n = e.dayName { return ComplicationLine(n, sensitive: true) }
    if e.kind == .running { return ComplicationLine(L.t("Treino")) }
    if e.isRest { return ComplicationLine(L.t("Descanso")) }
    return nil
  }

  /// `accessoryRectangular` lines; the view adds `Text(start, style: .timer)` when `e.kind == .running`.
  /// Idle `Hoje · Treino A` / `2/4 treinos`; running `Treino A` / `Em andamento`; dimmed `Treino · 2/4`.
  public static func rectangular(_ e: ComplicationEntry, dimmed: Bool, _ L: Localizer) -> [ComplicationLine] {
    switch e.kind {
    case .empty:
      return [ComplicationLine(L.t("Freya")), ComplicationLine(L.t("Abra a Freya no iPhone"))]
    case _ where dimmed:
      return [ComplicationLine(L.t("Treino · %@", count(e.week)))]
    case .running:
      return [label(e, L) ?? ComplicationLine(L.t("Treino")), ComplicationLine(L.t("Em andamento"))]
    case .idle:
      let l = label(e, L)
      return [l.map { ComplicationLine(L.t("Hoje · %@", $0.text), sensitive: $0.sensitive) } ?? ComplicationLine(L.t("Freya")),
              ComplicationLine(L.t("%lld/%lld treinos", e.week.done, e.week.target))]
    }
  }

  /// `accessoryInline`: idle `Treino A · 2/4`; running prefix `Treino A` (the view appends ` · <timer>`);
  /// dimmed `Treino · 2/4` / `Treino` + timer.
  public static func inline(_ e: ComplicationEntry, dimmed: Bool, _ L: Localizer) -> ComplicationLine {
    switch e.kind {
    case .empty: return ComplicationLine(L.t("Freya"))
    case .running: return dimmed ? ComplicationLine(L.t("Treino")) : (label(e, L) ?? ComplicationLine(L.t("Treino")))
    case .idle:
      if dimmed { return ComplicationLine(L.t("Treino · %@", count(e.week))) }
      let l = label(e, L) ?? ComplicationLine(L.t("Freya"))
      return ComplicationLine("\(l.text) · \(count(e.week))", sensitive: l.sensitive)
    }
  }

  /// `accessoryCorner` curved label (one label view); the centre is the count (idle) or the timer (running).
  public static func cornerLabel(_ e: ComplicationEntry, dimmed: Bool, _ L: Localizer) -> ComplicationLine {
    if e.kind == .empty { return ComplicationLine(L.t("Freya")) }
    if dimmed { return ComplicationLine(L.t("Treino")) }
    return label(e, L) ?? ComplicationLine(L.t("Freya"))
  }

  /// Gauge fraction for the circular ring (0…1).
  public static func fraction(_ w: Week) -> Double {
    w.target > 0 ? min(1, Double(w.done) / Double(w.target)) : 0
  }
}
