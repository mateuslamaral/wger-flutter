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
  public var lastAckAt: Date?
  public var review = 0
  /// The last session had no heart-rate sample (HealthKit read denied or not granted yet).
  public var hrMissing = false
  public init() {}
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
  public mutating func receive(_ msg: Inbound, queue: inout EventQueue, sessionRunning: Bool) -> InboundEffect {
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
      return .copyApplied
    case .ack(let a):
      let n = queue.applyAcks(a.acked)
      bumpAck(a.lastAckAt)
      meta.review = a.review
      return .acksApplied(n)
    case .wipe(let w):
      let plan = WipePlan(w.scope)
      copy = nil
      pendingCopy = nil
      meta.wiped = true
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
    return true
  }
}

// MARK: - Hoje

public enum HomeState: Equatable {
  /// No routine copy yet: `Abra a Freya no iPhone para começar`.
  case firstUse
  /// After a wipe: `Entre na Freya no iPhone`.
  case loggedOut
  /// The watch holds unsynced sets of another account: `Esta rotina é de outra conta. Entre como <nome> no iPhone.`
  case ownerMismatch(name: String)
  case restDay(next: Day7?)
  case training(Day)
}

public enum Home {
  public static func state(_ d: WatchData, queue: EventQueue) -> HomeState {
    if let qo = queue.owner, !queue.isEmpty, let c = d.copy, c.owner != qo {
      return .ownerMismatch(name: queue.ownerName ?? "")
    }
    guard let c = d.copy else { return d.meta.wiped ? .loggedOut : .firstUse }
    if let day = c.todayDay, !day.isRest, !day.pages.isEmpty { return .training(day) }
    return .restDay(next: c.days7.dropFirst().first { !$0.isRest && $0.dayName != nil })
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

public struct ComplicationSnapshot: Encodable, Equatable {
  public struct Running: Encodable, Equatable {
    public var start: Date
    public var dayName: String
    public func encode(to e: Encoder) throws {
      var w = StrictWriter(e); try w.date("start", start); try w.put("dayName", dayName)
    }
  }
  public var owner: String
  public var days7: [Day7]
  public var week: Week
  public var session: Running?

  public static let appGroup = "group.org.lamaral.wger.watch"
  public static let fileName = "complication.json"
  /// Every key the snapshot may contain, at any level.
  public static let allowedKeys: Set<String> = ["v", "owner", "days7", "date", "dayName", "isRest", "week", "done",
                                                "target", "session", "start"]

  /// `N/M treinos` = the phone's count plus sessions finished here and not yet confirmed.
  public static func make(copy: WatchCopy, queue: EventQueue, running: SessionState?) -> ComplicationSnapshot {
    let week = Week(done: copy.week.done + queue.unconfirmedClosedSessions, target: copy.week.target)
    let run = running.flatMap { $0.phase == .ended ? nil : Running(start: $0.session.start, dayName: $0.dayName) }
    return ComplicationSnapshot(owner: copy.owner, days7: copy.days7, week: week, session: run)
  }

  public func encode(to e: Encoder) throws {
    var w = StrictWriter(e)
    try w.put("v", 1); try w.put("owner", owner); try w.put("days7", days7); try w.put("week", week)
    if let session { try w.put("session", session) }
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
