// Freya watch ↔ phone protocol v1 (tool/lamaral/watch/PROTOCOL.md). Foundation only: host-tested on the Mac.
// Strict at every nesting level (W-F2): exact keys, exact types, finite numbers, bounded strings.
import Foundation

public enum FreyaParseError: Error, Equatable {
  case notJSON
  case extraKeys([String])
  case missingKeys([String])
  case badValue(String)
}

// MARK: - Strict decoding helpers

struct AnyKey: CodingKey {
  let stringValue: String
  var intValue: Int? { nil }
  init(_ s: String) { stringValue = s }
  init?(stringValue: String) { self.stringValue = stringValue }
  init?(intValue: Int) { nil }
}

/// One JSON object read strictly: unknown keys and missing required keys throw.
struct StrictObject {
  let c: KeyedDecodingContainer<AnyKey>

  init(_ decoder: Decoder, required: [String], optional: [String] = []) throws {
    c = try decoder.container(keyedBy: AnyKey.self)
    let present = Set(c.allKeys.map(\.stringValue))
    let allowed = Set(required).union(optional)
    let extra = present.subtracting(allowed)
    if !extra.isEmpty { throw FreyaParseError.extraKeys(extra.sorted()) }
    let missing = Set(required).subtracting(present)
    if !missing.isEmpty { throw FreyaParseError.missingKeys(missing.sorted()) }
  }

  private func isNull(_ k: String) throws -> Bool {
    if !c.contains(AnyKey(k)) { return true }
    return try c.decodeNil(forKey: AnyKey(k))
  }

  func int(_ k: String) throws -> Int { try c.decode(Int.self, forKey: AnyKey(k)) }
  func intOpt(_ k: String) throws -> Int? { try isNull(k) ? nil : try int(k) }
  func bool(_ k: String) throws -> Bool { try c.decode(Bool.self, forKey: AnyKey(k)) }

  func num(_ k: String) throws -> Double {
    let v = try c.decode(Double.self, forKey: AnyKey(k))
    guard v.isFinite else { throw FreyaParseError.badValue(k) }
    return v
  }
  func numOpt(_ k: String) throws -> Double? { try isNull(k) ? nil : try num(k) }

  func str(_ k: String, max: Int = 120) throws -> String {
    let v = try c.decode(String.self, forKey: AnyKey(k))
    guard v.count <= max else { throw FreyaParseError.badValue(k) }
    return v
  }
  func strOpt(_ k: String, max: Int = 120) throws -> String? { try isNull(k) ? nil : try str(k, max: max) }

  func date(_ k: String) throws -> Date {
    guard let d = FreyaDate.parse(try str(k, max: 40)) else { throw FreyaParseError.badValue(k) }
    return d
  }
  func dateOpt(_ k: String) throws -> Date? { try isNull(k) ? nil : try date(k) }

  func uuid(_ k: String) throws -> String {
    let v = try str(k, max: 36)
    guard FreyaID.isValid(v) else { throw FreyaParseError.badValue(k) }
    return v
  }

  func obj<T: Decodable>(_ k: String, _ t: T.Type) throws -> T { try c.decode(T.self, forKey: AnyKey(k)) }
  func objOpt<T: Decodable>(_ k: String, _ t: T.Type) throws -> T? { try isNull(k) ? nil : try obj(k, t) }

  func expect(_ k: String, _ value: String) throws {
    guard try str(k, max: 40) == value else { throw FreyaParseError.badValue(k) }
  }
  func expectVersion() throws {
    guard try int("v") == 1 else { throw FreyaParseError.badValue("v") }
  }
}

/// Encoding helper that always writes optional keys (as null when nil), so the shape equals the golden files.
struct StrictWriter {
  var c: KeyedEncodingContainer<AnyKey>
  init(_ encoder: Encoder) { c = encoder.container(keyedBy: AnyKey.self) }
  mutating func put<T: Encodable>(_ k: String, _ v: T) throws { try c.encode(v, forKey: AnyKey(k)) }
  mutating func opt<T: Encodable>(_ k: String, _ v: T?) throws {
    if let v { try c.encode(v, forKey: AnyKey(k)) } else { try c.encodeNil(forKey: AnyKey(k)) }
  }
  mutating func date(_ k: String, _ d: Date) throws { try c.encode(FreyaDate.format(d), forKey: AnyKey(k)) }
  mutating func dateOpt(_ k: String, _ d: Date?) throws {
    if let d { try date(k, d) } else { try c.encodeNil(forKey: AnyKey(k)) }
  }
}

// MARK: - Dates and ids

public enum FreyaDate {
  private static let lock = NSLock()
  private static let fmt: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    f.timeZone = TimeZone(identifier: "UTC")
    return f
  }()
  /// `2026-12-17T14:02:05.123Z` only (milliseconds and Z are required).
  public static func parse(_ s: String) -> Date? {
    guard s.count == 24, s.hasSuffix("Z") else { return nil }
    lock.lock(); defer { lock.unlock() }
    return fmt.date(from: s)
  }
  public static func format(_ d: Date) -> String {
    lock.lock(); defer { lock.unlock() }
    return fmt.string(from: d)
  }
  /// `YYYY-MM-DD`
  public static func isDay(_ s: String) -> Bool {
    s.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil
  }
}

public enum FreyaID {
  public static func isValid(_ s: String) -> Bool {
    s.range(of: #"^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$"#,
            options: .regularExpression) != nil
  }
  public static func isOwner(_ s: String) -> Bool {
    s.range(of: #"^[0-9]{1,12}@[0-9a-f]{8}$"#, options: .regularExpression) != nil
  }
}

// MARK: - Phone → watch: copy

public struct RoutineRef: Codable, Equatable {
  public var id: Int
  public var name: String
  public init(id: Int, name: String) { self.id = id; self.name = name }
  public init(from d: Decoder) throws {
    let o = try StrictObject(d, required: ["id", "name"])
    id = try o.int("id"); name = try o.str("name")
  }
  public func encode(to e: Encoder) throws { var w = StrictWriter(e); try w.put("id", id); try w.put("name", name) }
}

public struct Page: Codable, Equatable {
  public var key: String
  public var slotEntryId: Int
  public var slotIndex: Int
  public var isSuperset: Bool
  public var type: String
  public var exerciseId: Int
  public var exerciseName: String
  public var setNr: Int
  public var setsTotal: Int
  public var reps: Double?
  public var repsMax: Double?
  public var repsUnitId: Int
  public var weight: Double?
  public var weightMax: Double?
  public var weightUnitId: Int
  public var rir: Double?
  public var rirMax: Double?
  public var rpe: Double?
  public var restSeconds: Int?

  public var isWarmup: Bool { type == "warmup" }

  public init(key: String, slotEntryId: Int, slotIndex: Int, isSuperset: Bool, type: String, exerciseId: Int,
              exerciseName: String, setNr: Int, setsTotal: Int, reps: Double?, repsMax: Double?, repsUnitId: Int,
              weight: Double?, weightMax: Double?, weightUnitId: Int, rir: Double?, rirMax: Double?, rpe: Double?,
              restSeconds: Int?) {
    self.key = key; self.slotEntryId = slotEntryId; self.slotIndex = slotIndex; self.isSuperset = isSuperset
    self.type = type; self.exerciseId = exerciseId; self.exerciseName = exerciseName; self.setNr = setNr
    self.setsTotal = setsTotal; self.reps = reps; self.repsMax = repsMax; self.repsUnitId = repsUnitId
    self.weight = weight; self.weightMax = weightMax; self.weightUnitId = weightUnitId; self.rir = rir
    self.rirMax = rirMax; self.rpe = rpe; self.restSeconds = restSeconds
  }

  static let types: Set<String> = ["normal", "warmup", "dropset", "myo", "partial", "forced", "tut", "iso", "jump"]

  public init(from d: Decoder) throws {
    let o = try StrictObject(d, required: ["key", "slotEntryId", "slotIndex", "isSuperset", "type", "exerciseId",
                                          "exerciseName", "setNr", "setsTotal", "repsUnitId", "weightUnitId"],
                             optional: ["reps", "repsMax", "weight", "weightMax", "rir", "rirMax", "rpe", "restSeconds"])
    key = try o.str("key", max: 40)
    guard key.range(of: #"^[0-9]+:[0-9]+$"#, options: .regularExpression) != nil else {
      throw FreyaParseError.badValue("key")
    }
    slotEntryId = try o.int("slotEntryId"); slotIndex = try o.int("slotIndex"); isSuperset = try o.bool("isSuperset")
    type = try o.str("type", max: 20)
    guard Page.types.contains(type) else { throw FreyaParseError.badValue("type") }
    exerciseId = try o.int("exerciseId"); exerciseName = try o.str("exerciseName")
    setNr = try o.int("setNr"); setsTotal = try o.int("setsTotal")
    reps = try o.numOpt("reps"); repsMax = try o.numOpt("repsMax"); repsUnitId = try o.int("repsUnitId")
    weight = try o.numOpt("weight"); weightMax = try o.numOpt("weightMax"); weightUnitId = try o.int("weightUnitId")
    rir = try o.numOpt("rir"); rirMax = try o.numOpt("rirMax"); rpe = try o.numOpt("rpe")
    // Out-of-range rest (< 0 or > 1 h) is dropped to "no planned rest", not a refused copy (the phone clamps too).
    restSeconds = try o.intOpt("restSeconds").flatMap { (0...3600).contains($0) ? $0 : nil }
  }

  public func encode(to e: Encoder) throws {
    var w = StrictWriter(e)
    try w.put("key", key); try w.put("slotEntryId", slotEntryId); try w.put("slotIndex", slotIndex)
    try w.put("isSuperset", isSuperset); try w.put("type", type); try w.put("exerciseId", exerciseId)
    try w.put("exerciseName", exerciseName); try w.put("setNr", setNr); try w.put("setsTotal", setsTotal)
    try w.opt("reps", reps); try w.opt("repsMax", repsMax); try w.put("repsUnitId", repsUnitId)
    try w.opt("weight", weight); try w.opt("weightMax", weightMax); try w.put("weightUnitId", weightUnitId)
    try w.opt("rir", rir); try w.opt("rirMax", rirMax); try w.opt("rpe", rpe); try w.opt("restSeconds", restSeconds)
  }
}

public struct Day: Codable, Equatable {
  public var dayId: Int
  public var name: String
  public var iteration: Int
  public var isRest: Bool
  public var pages: [Page]
  public init(dayId: Int, name: String, iteration: Int, isRest: Bool, pages: [Page]) {
    self.dayId = dayId; self.name = name; self.iteration = iteration; self.isRest = isRest; self.pages = pages
  }
  public init(from d: Decoder) throws {
    let o = try StrictObject(d, required: ["dayId", "name", "iteration", "isRest", "pages"])
    dayId = try o.int("dayId"); name = try o.str("name"); iteration = try o.int("iteration")
    isRest = try o.bool("isRest"); pages = try o.obj("pages", [Page].self)
    guard Set(pages.map(\.key)).count == pages.count else { throw FreyaParseError.badValue("pages.key") }
  }
  public func encode(to e: Encoder) throws {
    var w = StrictWriter(e)
    try w.put("dayId", dayId); try w.put("name", name); try w.put("iteration", iteration)
    try w.put("isRest", isRest); try w.put("pages", pages)
  }
}

public struct TodayRef: Codable, Equatable {
  public var dayId: Int
  public var iteration: Int
  public init(from d: Decoder) throws {
    let o = try StrictObject(d, required: ["dayId", "iteration"])
    dayId = try o.int("dayId"); iteration = try o.int("iteration")
  }
  public func encode(to e: Encoder) throws { var w = StrictWriter(e); try w.put("dayId", dayId); try w.put("iteration", iteration) }
}

public struct Week: Codable, Equatable {
  public var done: Int
  public var target: Int
  public init(done: Int, target: Int) { self.done = done; self.target = target }
  public init(from d: Decoder) throws {
    let o = try StrictObject(d, required: ["done", "target"])
    done = try o.int("done"); target = try o.int("target")
  }
  public func encode(to e: Encoder) throws { var w = StrictWriter(e); try w.put("done", done); try w.put("target", target) }
}

public struct Day7: Codable, Equatable {
  public var date: String
  public var dayName: String?
  public var isRest: Bool
  public init(date: String, dayName: String?, isRest: Bool) { self.date = date; self.dayName = dayName; self.isRest = isRest }
  public init(from d: Decoder) throws {
    let o = try StrictObject(d, required: ["date", "isRest"], optional: ["dayName"])
    date = try o.str("date", max: 10)
    guard FreyaDate.isDay(date) else { throw FreyaParseError.badValue("date") }
    dayName = try o.strOpt("dayName"); isRest = try o.bool("isRest")
  }
  public func encode(to e: Encoder) throws {
    var w = StrictWriter(e); try w.put("date", date); try w.opt("dayName", dayName); try w.put("isRest", isRest)
  }
}

public struct UnitDef: Codable, Equatable {
  public var id: Int
  public var name: String
  public var type: String
  public init(id: Int, name: String, type: String) { self.id = id; self.name = name; self.type = type }
  public init(from d: Decoder) throws {
    let o = try StrictObject(d, required: ["id", "name", "type"])
    id = try o.int("id"); name = try o.str("name", max: 40); type = try o.str("type", max: 20)
  }
  public func encode(to e: Encoder) throws {
    var w = StrictWriter(e); try w.put("id", id); try w.put("name", name); try w.put("type", type)
  }
}

public struct Units: Codable, Equatable {
  public var reps: [UnitDef]
  public var weight: [UnitDef]
  public init(reps: [UnitDef], weight: [UnitDef]) { self.reps = reps; self.weight = weight }
  public init(from d: Decoder) throws {
    let o = try StrictObject(d, required: ["reps", "weight"])
    reps = try o.obj("reps", [UnitDef].self); weight = try o.obj("weight", [UnitDef].self)
  }
  public func encode(to e: Encoder) throws { var w = StrictWriter(e); try w.put("reps", reps); try w.put("weight", weight) }
}

public struct Ack: Codable, Equatable {
  public var id: String
  public var rev: Int
  public init(id: String, rev: Int) { self.id = id; self.rev = rev }
  public init(from d: Decoder) throws {
    let o = try StrictObject(d, required: ["id", "rev"])
    id = try o.uuid("id"); rev = try o.int("rev")
  }
  public func encode(to e: Encoder) throws { var w = StrictWriter(e); try w.put("id", id); try w.put("rev", rev) }
}

public struct WatchCopy: Codable, Equatable {
  public var owner: String
  public var ownerName: String
  public var updatedAt: Date
  public var zone: String
  public var locale: String
  public var routine: RoutineRef?
  public var days: [Day]
  public var today: TodayRef?
  public var week: Week
  public var days7: [Day7]
  public var plateStep: Double
  public var units: Units
  public var acked: [Ack]
  public var lastAckAt: Date?
  public var review: Int

  public func day(_ id: Int) -> Day? { days.first { $0.dayId == id } }
  public var todayDay: Day? { today.flatMap { day($0.dayId) } }

  public init(from d: Decoder) throws {
    let o = try StrictObject(d, required: ["v", "kind", "owner", "ownerName", "updatedAt", "zone", "locale", "days",
                                          "week", "days7", "plateStep", "units", "acked", "review"],
                             optional: ["routine", "today", "lastAckAt"])
    try o.expectVersion(); try o.expect("kind", "copy")
    owner = try o.str("owner", max: 40)
    guard FreyaID.isOwner(owner) else { throw FreyaParseError.badValue("owner") }
    ownerName = try o.str("ownerName", max: 64)
    updatedAt = try o.date("updatedAt"); zone = try o.str("zone", max: 64); locale = try o.str("locale", max: 16)
    routine = try o.objOpt("routine", RoutineRef.self); days = try o.obj("days", [Day].self)
    guard Set(days.map(\.dayId)).count == days.count else { throw FreyaParseError.badValue("days.dayId") }
    today = try o.objOpt("today", TodayRef.self); week = try o.obj("week", Week.self)
    days7 = try o.obj("days7", [Day7].self); plateStep = try o.num("plateStep")
    guard plateStep > 0, plateStep <= 50 else { throw FreyaParseError.badValue("plateStep") }
    units = try o.obj("units", Units.self); acked = try o.obj("acked", [Ack].self)
    lastAckAt = try o.dateOpt("lastAckAt"); review = try o.int("review")
  }

  public func encode(to e: Encoder) throws {
    var w = StrictWriter(e)
    try w.put("v", 1); try w.put("kind", "copy"); try w.put("owner", owner); try w.put("ownerName", ownerName)
    try w.date("updatedAt", updatedAt); try w.put("zone", zone); try w.put("locale", locale)
    try w.opt("routine", routine); try w.put("days", days); try w.opt("today", today); try w.put("week", week)
    try w.put("days7", days7); try w.put("plateStep", plateStep); try w.put("units", units)
    try w.put("acked", acked); try w.dateOpt("lastAckAt", lastAckAt); try w.put("review", review)
  }
}

// MARK: - Phone → watch: wipe, ack

public enum WipeScope: String, Codable, Equatable { case routine, all }

public struct WipeCommand: Codable, Equatable {
  public var scope: WipeScope
  /// `"optIn": false`: the phone is signed in, but this account has not turned on `Usar o Apple
  /// Watch`; Hoje says how to turn it on (device check, build 2026122802).
  public var notOptedIn: Bool
  /// `Desligar relógio` only, and only to a watch that reported its queue (`QueueReport`): how many unsent events
  /// the phone showed. A full wipe keeps a larger queue (it was never shown, so never agreed to be lost). Absent:
  /// the wipe deletes the queue as before.
  public var unsent: Int?
  public init(scope: WipeScope, notOptedIn: Bool = false, unsent: Int? = nil) {
    self.scope = scope; self.notOptedIn = notOptedIn; self.unsent = unsent
  }
  public init(from d: Decoder) throws {
    let o = try StrictObject(d, required: ["v", "kind", "scope"], optional: ["optIn", "unsent"])
    try o.expectVersion(); try o.expect("kind", "wipe")
    guard let s = WipeScope(rawValue: try o.str("scope", max: 10)) else { throw FreyaParseError.badValue("scope") }
    scope = s
    let c = o.c
    if c.contains(AnyKey("optIn")) {
      guard try c.decode(Bool.self, forKey: AnyKey("optIn")) == false else {
        throw FreyaParseError.badValue("optIn")
      }
      notOptedIn = true
    } else {
      notOptedIn = false
    }
    unsent = c.contains(AnyKey("unsent")) ? try QueueReport.count(o, "unsent") : nil
  }
  public func encode(to e: Encoder) throws {
    var w = StrictWriter(e); try w.put("v", 1); try w.put("kind", "wipe"); try w.put("scope", scope.rawValue)
    if notOptedIn { try w.put("optIn", false) }
    if let unsent { try w.put("unsent", unsent) }
  }
}

/// The watch's application context (PROTOCOL §2, §8), sent whole (WatchConnectivity replaces it): the queue report
/// and `freya_follow`, which says this watch app follows a workout the phone leads. An older app has no
/// `freya_follow` and starts a workout of its own when the phone opens it, so the phone never leads one (review M1).
/// `freya_led` (step 5): this watch applies the phone's commands to its own workout; without it the phone shows the
/// watch's workout read-only. A new ability gets a new key; a key's value never changes.
public enum WatchContextReport {
  public static let followKey = "freya_follow"
  public static let follows = "1"
  public static let ledKey = "freya_led"
  public static let led = "1"
  public static func context(count: Int) throws -> [String: Any] {
    let data = try JSONEncoder().encode(QueueReport(count: count))
    return [QueueReport.key: String(decoding: data, as: UTF8.self), followKey: follows, ledKey: led]
  }
}

/// Watch → phone, as the watch's application context under `freya_queue` (latest wins, kept by WatchConnectivity
/// across launches): how many events wait on the watch for the server's confirmation. An older phone ignores it.
public struct QueueReport: Codable, Equatable {
  public static let key = "freya_queue"
  public var count: Int
  public init(count: Int) { self.count = count }
  static func count(_ o: StrictObject, _ k: String) throws -> Int {
    let v = try o.int(k)
    guard (0...100_000).contains(v) else { throw FreyaParseError.badValue(k) }
    return v
  }
  public init(from d: Decoder) throws {
    let o = try StrictObject(d, required: ["v", "kind", "count"])
    try o.expectVersion(); try o.expect("kind", "queue")
    count = try QueueReport.count(o, "count")
  }
  public func encode(to e: Encoder) throws {
    var w = StrictWriter(e); try w.put("v", 1); try w.put("kind", "queue"); try w.put("count", count)
  }
}

public struct AckCommand: Codable, Equatable {
  public var acked: [Ack]
  /// Key required, value `"<iso>" | null` (PROTOCOL §3): null while the phone has no uploaded row yet.
  public var lastAckAt: Date?
  public var review: Int
  public init(from d: Decoder) throws {
    let o = try StrictObject(d, required: ["v", "kind", "acked", "lastAckAt", "review"])
    try o.expectVersion(); try o.expect("kind", "ack")
    acked = try o.obj("acked", [Ack].self); lastAckAt = try o.dateOpt("lastAckAt"); review = try o.int("review")
  }
  public func encode(to e: Encoder) throws {
    var w = StrictWriter(e)
    try w.put("v", 1); try w.put("kind", "ack"); try w.put("acked", acked); try w.dateOpt("lastAckAt", lastAckAt)
    try w.put("review", review)
  }
}

/// Anything the phone sends the watch under the `freya` key.
public enum Inbound: Equatable {
  case copy(WatchCopy)
  case wipe(WipeCommand)
  case ack(AckCommand)

  /// PROTOCOL §1 size guard: the encoded string is at most 64 KiB.
  public static let maxBytes = 64 * 1024

  private struct KindPeek: Decodable { let kind: String }

  public static func parse(_ json: String) throws -> Inbound {
    let data = Data(json.utf8)
    guard data.count <= maxBytes else { throw FreyaParseError.badValue("size") }
    let dec = JSONDecoder()
    let kind: String
    do { kind = try dec.decode(KindPeek.self, from: data).kind } catch { throw FreyaParseError.notJSON }
    switch kind {
    case "copy": return .copy(try dec.decode(WatchCopy.self, from: data))
    case "wipe": return .wipe(try dec.decode(WipeCommand.self, from: data))
    case "ack": return .ack(try dec.decode(AckCommand.self, from: data))
    default: throw FreyaParseError.badValue("kind")
    }
  }

  /// Parse a WatchConnectivity dictionary (`["freya": "<json>"]`).
  public static func parse(message: [String: Any]) throws -> Inbound {
    guard message.count == 1, let s = message["freya"] as? String else { throw FreyaParseError.badValue("freya") }
    return try parse(s)
  }
}

// MARK: - Watch → phone: events

public struct SessionRecord: Codable, Equatable {
  public var id: String
  public var routineId: Int
  public var dayId: Int
  public var iteration: Int
  public var start: Date
  public var end: Date?
  public var impression: String?
  public var rev: Int

  public init(id: String, routineId: Int, dayId: Int, iteration: Int, start: Date, end: Date? = nil,
              impression: String? = nil, rev: Int) {
    self.id = id; self.routineId = routineId; self.dayId = dayId; self.iteration = iteration; self.start = start
    self.end = end; self.impression = impression; self.rev = rev
  }
  public init(from d: Decoder) throws {
    let o = try StrictObject(d, required: ["id", "routineId", "dayId", "iteration", "start", "rev"],
                             optional: ["end", "impression"])
    id = try o.uuid("id"); routineId = try o.int("routineId"); dayId = try o.int("dayId")
    iteration = try o.int("iteration"); start = try o.date("start"); end = try o.dateOpt("end")
    impression = try o.strOpt("impression", max: 1)
    if let i = impression, !["1", "2", "3"].contains(i) { throw FreyaParseError.badValue("impression") }
    rev = try o.int("rev")
  }
  public func encode(to e: Encoder) throws {
    var w = StrictWriter(e)
    try w.put("id", id); try w.put("routineId", routineId); try w.put("dayId", dayId); try w.put("iteration", iteration)
    try w.date("start", start); try w.dateOpt("end", end); try w.opt("impression", impression); try w.put("rev", rev)
  }
}

public struct LogRecord: Codable, Equatable {
  public var id: String
  public var sessionId: String
  public var pageKey: String
  public var slotEntryId: Int
  public var exerciseId: Int
  public var routineId: Int
  public var iteration: Int
  public var repetitions: Double?
  public var repetitionsTarget: Double?
  public var repetitionsUnitId: Int
  public var weight: Double?
  public var weightTarget: Double?
  public var weightUnitId: Int
  public var rir: Double?
  public var rirTarget: Double?
  public var date: Date
  public var rev: Int

  public init(id: String, sessionId: String, pageKey: String, slotEntryId: Int, exerciseId: Int, routineId: Int,
              iteration: Int, repetitions: Double?, repetitionsTarget: Double?, repetitionsUnitId: Int,
              weight: Double?, weightTarget: Double?, weightUnitId: Int, rir: Double?, rirTarget: Double?,
              date: Date, rev: Int) {
    self.id = id; self.sessionId = sessionId; self.pageKey = pageKey; self.slotEntryId = slotEntryId
    self.exerciseId = exerciseId; self.routineId = routineId; self.iteration = iteration
    self.repetitions = repetitions; self.repetitionsTarget = repetitionsTarget
    self.repetitionsUnitId = repetitionsUnitId; self.weight = weight; self.weightTarget = weightTarget
    self.weightUnitId = weightUnitId; self.rir = rir; self.rirTarget = rirTarget; self.date = date; self.rev = rev
  }
  public init(from d: Decoder) throws {
    let o = try StrictObject(d, required: ["id", "sessionId", "pageKey", "slotEntryId", "exerciseId", "routineId",
                                          "iteration", "repetitionsUnitId", "weightUnitId", "date", "rev"],
                             optional: ["repetitions", "repetitionsTarget", "weight", "weightTarget", "rir", "rirTarget"])
    id = try o.uuid("id"); sessionId = try o.uuid("sessionId"); pageKey = try o.str("pageKey", max: 40)
    slotEntryId = try o.int("slotEntryId"); exerciseId = try o.int("exerciseId"); routineId = try o.int("routineId")
    iteration = try o.int("iteration")
    repetitions = try o.numOpt("repetitions"); repetitionsTarget = try o.numOpt("repetitionsTarget")
    repetitionsUnitId = try o.int("repetitionsUnitId")
    weight = try o.numOpt("weight"); weightTarget = try o.numOpt("weightTarget"); weightUnitId = try o.int("weightUnitId")
    rir = try o.numOpt("rir"); rirTarget = try o.numOpt("rirTarget"); date = try o.date("date"); rev = try o.int("rev")
  }
  public func encode(to e: Encoder) throws {
    var w = StrictWriter(e)
    try w.put("id", id); try w.put("sessionId", sessionId); try w.put("pageKey", pageKey)
    try w.put("slotEntryId", slotEntryId); try w.put("exerciseId", exerciseId); try w.put("routineId", routineId)
    try w.put("iteration", iteration); try w.opt("repetitions", repetitions)
    try w.opt("repetitionsTarget", repetitionsTarget); try w.put("repetitionsUnitId", repetitionsUnitId)
    try w.opt("weight", weight); try w.opt("weightTarget", weightTarget); try w.put("weightUnitId", weightUnitId)
    try w.opt("rir", rir); try w.opt("rirTarget", rirTarget); try w.date("date", date); try w.put("rev", rev)
  }
}

public enum EventKind: String, Codable, Equatable { case sessionOpen = "session_open", logUpsert = "log_upsert",
                                                         sessionClose = "session_close" }

public struct WatchEvent: Codable, Equatable {
  public var kind: EventKind
  public var owner: String
  public var id: String
  public var sentAt: Date
  public var session: SessionRecord
  public var log: LogRecord?

  public init(kind: EventKind, owner: String, id: String, sentAt: Date, session: SessionRecord, log: LogRecord?) {
    self.kind = kind; self.owner = owner; self.id = id; self.sentAt = sentAt; self.session = session; self.log = log
  }

  /// The revision the phone acks: the log's for `log_upsert`, the session's otherwise.
  public var rev: Int { log?.rev ?? session.rev }

  public init(from d: Decoder) throws {
    let o = try StrictObject(d, required: ["v", "kind", "owner", "id", "sentAt", "session"], optional: ["log"])
    try o.expectVersion()
    guard let k = EventKind(rawValue: try o.str("kind", max: 20)) else { throw FreyaParseError.badValue("kind") }
    kind = k; owner = try o.str("owner", max: 40); id = try o.uuid("id"); sentAt = try o.date("sentAt")
    session = try o.obj("session", SessionRecord.self); log = try o.objOpt("log", LogRecord.self)
    if (kind == .logUpsert) != (log != nil) { throw FreyaParseError.badValue("log") }
  }
  public func encode(to e: Encoder) throws {
    var w = StrictWriter(e)
    try w.put("v", 1); try w.put("kind", kind.rawValue); try w.put("owner", owner); try w.put("id", id)
    try w.date("sentAt", sentAt); try w.put("session", session); try w.opt("log", log)
  }

  /// Encoded JSON string for `transferUserInfo(["freya_event": json])`.
  public func json() throws -> String {
    let enc = JSONEncoder()
    enc.outputFormatting = [.sortedKeys]
    return String(decoding: try enc.encode(self), as: UTF8.self)
  }
  public var userInfo: [String: Any] { ["freya_event": (try? json()) ?? ""] }
}
