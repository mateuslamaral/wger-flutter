// Hoje screen logic, sync line, stale footer, wipe, inbound handling, complication snapshot, HealthKit scopes.
import Foundation

// MARK: - Wipe (PROTOCOL §2, W-F4 / W-D11)

public struct WipePlan: Equatable {
  public var deleteCopy: Bool
  public var deleteSnapshot: Bool
  public var deleteQueue: Bool
  /// End a running session without saving to Health and drop its state.
  public var endSessionDiscarding: Bool

  public init(_ scope: WipeScope) {
    deleteCopy = true
    deleteSnapshot = true
    deleteQueue = scope == .all
    endSessionDiscarding = scope == .all
  }
}

// MARK: - Watch data (everything the phone sends, as kept on the watch)

public struct WatchMeta: Codable, Equatable {
  /// A wipe arrived and no copy since (`Entre na Freya no iPhone`).
  public var wiped = false
  /// The last wipe said the phone is signed in but this account's opt-in is off (`Ative o relógio no iPhone`).
  public var notOptedIn = false
  public var lastAckAt: Date?
  public var review = 0
  /// The last session had no heart-rate sample (HealthKit read denied or not granted yet).
  public var hrMissing = false
  /// Local start hours (0–23) of the last 3 sessions started here: the Smart Stack's usual gym time (stage 2).
  public var recentStartHours: [Int] = []
  public init() {}

  public init(from d: Decoder) throws {
    let c = try d.container(keyedBy: CodingKeys.self)
    wiped = try c.decodeIfPresent(Bool.self, forKey: .wiped) ?? false
    notOptedIn = try c.decodeIfPresent(Bool.self, forKey: .notOptedIn) ?? false
    lastAckAt = try c.decodeIfPresent(Date.self, forKey: .lastAckAt)
    review = try c.decodeIfPresent(Int.self, forKey: .review) ?? 0
    hrMissing = try c.decodeIfPresent(Bool.self, forKey: .hrMissing) ?? false
    recentStartHours = (try c.decodeIfPresent([Int].self, forKey: .recentStartHours) ?? []).filter { (0...23).contains($0) }
  }

  public mutating func noteStart(_ date: Date, tz: TimeZone) {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = tz
    recentStartHours = Array((recentStartHours + [cal.component(.hour, from: date)]).suffix(3))
  }

  /// The median of the last 3 start hours; nil until 3 sessions were started here (no relevance before that).
  public var usualHour: Int? { recentStartHours.count == 3 ? recentStartHours.sorted()[1] : nil }
}

public enum InboundEffect: Equatable {
  case ignored
  case copyApplied
  /// A copy arrived mid-session: kept and applied after Encerrar (pages are frozen at start).
  case copyDeferred
  case acksApplied(Int)
  case wiped(WipePlan)
}

public struct WatchData: Equatable {
  public var copy: WatchCopy?
  public var pendingCopy: WatchCopy?
  public var meta = WatchMeta()
  public init() {}

  /// Applies one inbound message. Stale guard: a copy older than the stored one is ignored (application
  /// context and userInfo may arrive out of order); `lastAckAt` only moves forward.
  /// `waitingCommands`: follow mode's commands still waiting for the phone (`FollowData.unsentCount`); they count with
  /// the queued events against what a `Desligar relógio` wipe showed.
  public mutating func receive(_ msg: Inbound, queue: inout EventQueue, sessionRunning: Bool,
                               waitingCommands: Int = 0) -> InboundEffect {
    switch msg {
    case .copy(let c):
      let newest = [pendingCopy?.updatedAt, copy?.updatedAt].compactMap { $0 }.max()
      if let newest, c.updatedAt < newest { return .ignored }
      queue.applyAcks(c.acked)
      bumpAck(c.lastAckAt)
      meta.review = c.review
      if sessionRunning { pendingCopy = c; return .copyDeferred }
      copy = c
      pendingCopy = nil
      meta.wiped = false
      meta.notOptedIn = false
      return .copyApplied
    case .ack(let a):
      let n = queue.applyAcks(a.acked)
      bumpAck(a.lastAckAt)
      meta.review = a.review
      return .acksApplied(n)
    case .wipe(let w):
      var plan = WipePlan(w.scope)
      // Desligar relógio: events the phone never showed stay (and keep going to the phone), and so does a workout
      // in progress (started away from the phone): ending it would drop its heart rate and later sets.
      if plan.deleteQueue, let shown = w.unsent, queue.entries.count + waitingCommands > shown {
        plan.deleteQueue = false
        plan.endSessionDiscarding = false
      }
      copy = nil
      pendingCopy = nil
      meta.wiped = true
      meta.notOptedIn = w.notOptedIn
      if plan.deleteQueue { queue.removeAll(); meta.lastAckAt = nil; meta.review = 0 }
      return .wiped(plan)
    }
  }

  mutating func bumpAck(_ d: Date?) {
    guard let d else { return }
    if meta.lastAckAt.map({ d > $0 }) ?? true { meta.lastAckAt = d }
  }

  /// After Encerrar: the deferred copy replaces the frozen one.
  public mutating func applyPendingCopy() -> Bool {
    guard let p = pendingCopy else { return false }
    copy = p
    pendingCopy = nil
    meta.wiped = false
    meta.notOptedIn = false
    return true
  }
}

// MARK: - Hoje

public enum HomeState: Equatable {
  /// No routine copy yet: `Abra a Freya no iPhone para começar`.
  case firstUse
  /// After a wipe: `Entre na Freya no iPhone`.
  case loggedOut
  /// After a "not opted in" wipe: signed in on the phone, `Usar o Apple Watch` off (`Ative o relógio no iPhone`).
  case notOptedIn
  /// The watch holds unsynced sets of another account: `Esta rotina é de outra conta. Entre como <nome> no iPhone.`
  case ownerMismatch(name: String)
  case restDay(next: Day7?)
  case training(Day)
}

public enum Home {
  public static func state(_ d: WatchData, queue: EventQueue, now: Date) -> HomeState {
    if let qo = queue.owner, !queue.isEmpty, let c = d.copy, c.owner != qo {
      return .ownerMismatch(name: queue.ownerName ?? "")
    }
    guard let c = d.copy else { return d.meta.wiped ? (d.meta.notOptedIn ? .notOptedIn : .loggedOut) : .firstUse }
    guard c.routine != nil else { return .firstUse }  // no active routine: the empty state, nothing can start
    return today(c, now: now)
  }

  /// Today by the local date in the copy's zone (Hoje, the Action button, `handle(_:)`): `copy.today` only when
  /// days7 starts today; a later day of days7 by its name when exactly one training day has it; else no training
  /// (rest day, or a copy too old to know: nothing starts, Hoje shows `Dia de descanso` + `Outro treino`).
  public static func today(_ c: WatchCopy, now: Date) -> HomeState {
    let cal = calendar(TimeZone(identifier: c.zone) ?? .current)
    let todayStr = ComplicationTimeline.dayString(now, cal)
    guard let i = c.days7.firstIndex(where: { $0.date == todayStr }) else { return .restDay(next: nil) }
    let next = c.days7[(i + 1)...].first { !$0.isRest && $0.dayName != nil }
    let d7 = c.days7[i]
    let trainable = { (day: Day) in !day.isRest && !day.pages.isEmpty }
    if i == 0, let day = c.todayDay, trainable(day) { return .training(day) }
    guard i > 0, !d7.isRest, let name = d7.dayName else { return .restDay(next: next) }
    let named = c.days.filter { $0.name == name && trainable($0) }
    return named.count == 1 ? .training(named[0]) : .restDay(next: next)
  }

  /// `N/M treinos esta semana` on Hoje, with the same week rules as the complication (D6).
  public static func week(_ c: WatchCopy, queue: EventQueue, now: Date) -> Week {
    let cal = calendar(TimeZone(identifier: c.zone) ?? .current)
    return WeekCount.done(phone: c.week, phoneDay: c.days7.first?.date,
                          closed: queue.closedSessionStarts.map { ComplicationTimeline.dayString($0, cal) }, at: now, cal: cal)
  }

  /// Days offered by `Outro treino`: every non-rest day with pages.
  public static func otherDays(_ c: WatchCopy) -> [Day] { c.days.filter { !$0.isRest && !$0.pages.isEmpty } }

  /// Exercise names in order, once each.
  public static func exerciseNames(_ day: Day) -> [String] {
    var seen = Set<Int>(), out: [String] = []
    for p in day.pages where !seen.contains(p.exerciseId) { seen.insert(p.exerciseId); out.append(p.exerciseName) }
    return out
  }

  static func calendar(_ tz: TimeZone) -> Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = tz
    return c
  }

  public static let weekdayKeys = ["Domingo", "Segunda", "Terça", "Quarta", "Quinta", "Sexta", "Sábado"]

  public static func weekday(_ date: Date, tz: TimeZone, _ L: Localizer) -> String {
    L.t(weekdayKeys[calendar(tz).component(.weekday, from: date) - 1])
  }

  /// Weekday of a `YYYY-MM-DD` day.
  public static func weekday(day: String, _ L: Localizer) -> String? {
    let parts = day.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return nil }
    let c = calendar(TimeZone(identifier: "UTC")!)
    guard let d = c.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)) else { return nil }
    return L.t(weekdayKeys[c.component(.weekday, from: d) - 1])
  }

  static func dayMonth(_ d: Date, tz: TimeZone, _ L: Localizer) -> String {
    let c = calendar(tz).dateComponents([.day, .month], from: d)
    return L.lang == .pt ? String(format: "%02d/%02d", c.day!, c.month!) : String(format: "%d/%d", c.month!, c.day!)
  }

  static func hourMinute(_ d: Date, tz: TimeZone) -> String {
    let c = calendar(tz).dateComponents([.hour, .minute], from: d)
    return String(format: "%02d:%02d", c.hour!, c.minute!)
  }

  public static let staleAfter: TimeInterval = 24 * 3600

  /// `rotina de 12/12` when the copy is more than 24 h old.
  public static func staleFooter(updatedAt: Date, now: Date, tz: TimeZone, _ L: Localizer) -> String? {
    guard now.timeIntervalSince(updatedAt) > staleAfter else { return nil }
    return L.t("rotina de %@", dayMonth(updatedAt, tz: tz, L))
  }

  /// One line under Hoje: review first, then pending sets, then the last server-confirmed ack time.
  public static func syncLine(pendingLogs: Int, review: Int, lastAckAt: Date?, now: Date, tz: TimeZone,
                              _ L: Localizer) -> String? {
    if review > 0 { return L.t("%lld séries para revisar no iPhone", review) }
    if pendingLogs > 0 { return L.t("%lld séries ainda não sincronizadas", pendingLogs) }
    guard let at = lastAckAt else { return nil }
    let cal = calendar(tz)
    let hm = hourMinute(at, tz: tz)
    if cal.isDate(at, inSameDayAs: now) { return L.t("Sincronizado %@", hm) }
    if let y = cal.date(byAdding: .day, value: -1, to: now), cal.isDate(at, inSameDayAs: y) {
      return L.t("Sincronizado %@", L.t("ontem, %@", hm))
    }
    return L.t("Sincronizado %@", "\(dayMonth(at, tz: tz, L)), \(hm)")
  }
}

// MARK: - Complication snapshot (§2.2/§3.1; weight-free by construction, W-F3 allow-list)

/// The weight-free file the complications read (W-F6): day names, the week count, the running session's start and day
/// name, the usual start hour. No exercise names, sets, reps or weights. Strict both ways (allow-listed keys).
public struct ComplicationSnapshot: Codable, Equatable {
  public struct Running: Codable, Equatable {
    public var start: Date
    public var dayName: String
    public init(start: Date, dayName: String) { self.start = start; self.dayName = dayName }
    public init(from d: Decoder) throws {
      let o = try StrictObject(d, required: ["start", "dayName"])
      start = try o.date("start"); dayName = try o.str("dayName")
    }
    public func encode(to e: Encoder) throws {
      var w = StrictWriter(e); try w.date("start", start); try w.put("dayName", dayName)
    }
  }
  public var owner: String
  public var days7: [Day7]
  public var week: Week
  public var session: Running?
  /// Local hour (0–23) around which the Smart Stack raises the rectangular widget; nil = no relevance.
  public var usualHour: Int?
  /// IANA zone of the copy: days7 dates and midnights are in this zone, not the watch's.
  public var zone: String
  /// Local start days (`YYYY-MM-DD`, in `zone`) of sessions closed here and not yet confirmed by the phone (D6).
  public var closed: [String]

  public init(owner: String, days7: [Day7], week: Week, session: Running?, usualHour: Int? = nil,
              zone: String, closed: [String] = []) {
    self.owner = owner; self.days7 = days7; self.week = week; self.session = session; self.usualHour = usualHour
    self.zone = zone; self.closed = closed
  }

  public init(from d: Decoder) throws {
    let o = try StrictObject(d, required: ["v", "owner", "days7", "week", "zone"],
                             optional: ["session", "usualHour", "closed"])
    guard try o.int("v") == 1 else { throw FreyaParseError.badValue("v") }
    owner = try o.str("owner", max: 24)
    days7 = try o.obj("days7", [Day7].self)
    guard days7.count <= 7 else { throw FreyaParseError.badValue("days7") }
    week = try o.obj("week", Week.self)
    session = try o.objOpt("session", Running.self)
    usualHour = try o.intOpt("usualHour")
    if let h = usualHour, !(0...23).contains(h) { throw FreyaParseError.badValue("usualHour") }
    zone = try o.str("zone", max: 64)
    guard TimeZone(identifier: zone) != nil else { throw FreyaParseError.badValue("zone") }
    closed = try o.objOpt("closed", [String].self) ?? []
    guard closed.count <= 50, closed.allSatisfy(FreyaDate.isDay) else { throw FreyaParseError.badValue("closed") }
  }

  public static func decode(_ data: Data) -> ComplicationSnapshot? {
    let dec = JSONDecoder()
    return try? dec.decode(ComplicationSnapshot.self, from: data)
  }

  public static let appGroup = "group.org.lamaral.wger.watch"
  public static let fileName = "complication.json"
  /// Every key the snapshot may contain, at any level.
  public static let allowedKeys: Set<String> = ["v", "owner", "days7", "date", "dayName", "isRest", "week", "done",
                                                "target", "session", "start", "usualHour", "zone", "closed"]

  /// `N/M treinos` = the phone's count (`week`, for days7's first week) plus `closed` (unconfirmed, by their week).
  public static func make(copy: WatchCopy, queue: EventQueue, running: SessionState?,
                          usualHour: Int? = nil) -> ComplicationSnapshot {
    let run = running.flatMap { $0.phase == .ended ? nil : Running(start: $0.session.start, dayName: $0.dayName) }
    // An empty/unknown zone falls back to the watch's (the widget refuses an invalid zone: never an empty face).
    let zone = TimeZone(identifier: copy.zone)?.identifier ?? TimeZone.current.identifier
    let cal = Home.calendar(TimeZone(identifier: zone) ?? .current)
    let closed = queue.closedSessionStarts.map { ComplicationTimeline.dayString($0, cal) }.sorted()
    return ComplicationSnapshot(owner: copy.owner, days7: copy.days7, week: copy.week, session: run,
                                usualHour: usualHour, zone: zone, closed: closed)
  }

  public func encode(to e: Encoder) throws {
    var w = StrictWriter(e)
    try w.put("v", 1); try w.put("owner", owner); try w.put("days7", days7); try w.put("week", week)
    if let session { try w.put("session", session) }
    if let usualHour { try w.put("usualHour", usualHour) }
    try w.put("zone", zone)
    if !closed.isEmpty { try w.put("closed", closed) }
  }

  public func data() throws -> Data {
    let enc = JSONEncoder()
    enc.outputFormatting = [.sortedKeys]
    return try enc.encode(self)
  }
}

// MARK: - HealthKit scopes (§7.1, pinned)

public enum HealthScopes {
  /// Share (write): the workout only. Apple's live-builder sample requests share for the workout type alone; S3
  /// confirms on device that HR/energy samples still attach to the saved workout (⚠️).
  public static let share: Set<String> = ["HKWorkoutTypeIdentifier"]
  /// Read: live display + summary of the running session only (no history queries).
  public static let read: Set<String> = ["HKQuantityTypeIdentifierHeartRate", "HKQuantityTypeIdentifierActiveEnergyBurned"]
}
