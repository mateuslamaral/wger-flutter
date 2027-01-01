// Freya watch ↔ phone protocol v2: the live link (tool/lamaral/watch/PROTOCOL.md §8; health
// runbooks/freya-phone-watch-interaction-REVIEW.md §4.2 Together, §4.7 Watch-led). Foundation only: host-tested.
// Strict like v1 (W-F2), and stricter about keys: every key is sent, null when empty. The watch parses only the kinds
// it receives (`live` and `end` in Together, `status` and the Watch-led `cmd` ops); v1 (`copy`, `wipe`, `ack`,
// events) is unchanged in Protocol.swift.
import Foundation

public enum LinkPhase: String, Equatable { case active, endPrompt, ended }

/// A set's values: the draft in `live`, the logged values in a `log` command.
public struct LinkValues: Equatable {
  public var reps: Double?
  public var weight: Double?
  public var rir: Double?
  /// The weight's unit (the copy's `weightUnitId`): the phone saves the set in it, never converts (part 2).
  public var weightUnit: Int?
  public init(reps: Double?, weight: Double?, rir: Double?, weightUnit: Int? = nil) {
    self.reps = reps; self.weight = weight; self.rir = rir; self.weightUnit = weightUnit
  }
}

/// Saved with the watch's pending edits (`follow.json`).
extension LinkValues: Codable {}

/// A watch edit's base (part 2): the phone's version of the set it was made on, and the watch's own counter.
public struct LinkDraftBase: Equatable {
  public var epoch: String
  public var rev: Int
  public var edit: Int
  public init(epoch: String, rev: Int, edit: Int) { self.epoch = epoch; self.rev = rev; self.edit = edit }
}

/// A rest, named by its end in whole milliseconds on the sender's clock (`RestClock`). Int64: epoch milliseconds pass
/// 2^31, and `Int` is 32 bits on the arm64_32 watches (Series 4–8, SE).
public struct LinkRest: Equatable {
  public var endsAt: Int64
  public var total: Int
  public init(endsAt: Int64, total: Int) { self.endsAt = endsAt; self.total = total }
}

public struct LinkLive: Equatable {
  public var owner: String
  public var sessionId: String
  public var routineId: Int
  public var dayId: Int
  public var iteration: Int
  /// The current set (`<slotEntryId>:<n>`); null when there is none.
  public var setKey: String?
  public var draft: LinkValues?
  /// Watch-led: whether the watch would apply a `log` for `setKey` now (§4.7). Together sends true.
  public var canLog: Bool
  public var rest: LinkRest?
  public var paused: Bool
  public var phase: LinkPhase
  public var done: [String]
  /// The last command applied (0 before the first).
  public var lastSeq: Int
  /// Sets waiting on the watch for its own road to the server (health review §4.9.4), plus its follow-mode commands
  /// not yet covered by the phone.
  public var unsent: Int
  /// When the workout started, on the sender's clock (whole ms): the Health workout starts there.
  public var workoutStart: Int64
  /// When this `live` was built, on the sender's clock (whole ms). Its age is judged by this, never by arrival.
  public var sentAt: Int64
  /// The current set's exercise as the sender shows it (≤ 120 characters); null when there is none.
  public var exercise: String?
  /// Part 2: the phone's version of the shown set (`draftEpoch` made when its link opened, `draftRev` raised only by
  /// the phone's own changes) and the last watch edit it applied. The watch's own `live`s send nil/0/0.
  public var draftEpoch: String?
  public var draftRev: Int
  public var watchEdit: Int
  /// Logged values of at most 100 done sets (every key in `done`).
  public var doneValues: [String: LinkValues]

  public init(owner: String, sessionId: String, routineId: Int, dayId: Int, iteration: Int, setKey: String?,
              draft: LinkValues?, canLog: Bool, rest: LinkRest?, paused: Bool, phase: LinkPhase, done: [String],
              lastSeq: Int, unsent: Int = 0, workoutStart: Int64, sentAt: Int64, exercise: String?,
              draftEpoch: String? = nil, draftRev: Int = 0, watchEdit: Int = 0,
              doneValues: [String: LinkValues] = [:]) {
    self.owner = owner; self.sessionId = sessionId; self.routineId = routineId; self.dayId = dayId
    self.iteration = iteration; self.setKey = setKey; self.draft = draft; self.canLog = canLog; self.rest = rest
    self.paused = paused; self.phase = phase; self.done = done; self.lastSeq = lastSeq
    self.unsent = unsent; self.workoutStart = workoutStart; self.sentAt = sentAt; self.exercise = exercise
    self.draftEpoch = draftEpoch; self.draftRev = draftRev; self.watchEdit = watchEdit; self.doneValues = doneValues
  }
}

/// Together: `log`, `skipRest`, `addRest`, `select`, `draft`, `pause`, `end` (watch → phone).
/// Watch-led: `log`, `skipRest`, `addRest`, `pause`, `end` (phone → watch).
public enum LinkOp: String, Equatable { case log, skipRest, addRest, select, draft, pause, end }

public struct LinkCommand: Equatable {
  public var op: LinkOp
  /// The account of the copy the sender followed: the phone applies a command only to a session of that owner.
  public var owner: String
  public var sessionId: String
  /// 1…1000000 for every op but `select`, which is never sequenced (a swipe goes by message only): nil.
  public var seq: Int?
  public var setKey: String?
  public var values: LinkValues?
  /// `skipRest` / `addRest`: the `endsAt` of the rest the sender saw (epoch ms, Int64 like `LinkRest.endsAt`).
  public var rest: Int64?
  /// `pause`: the target state (the watch's pause is a toggle).
  public var paused: Bool?
  /// `end`: Salvar no Saúde.
  public var saveToHealth: Bool?
  /// `log` only: when the set was logged on the sending device (epoch ms, Int64 like `rest`).
  public var at: Int64?
  /// `draft` only (part 2): the phone's version the edit was made on, and the watch's edit counter.
  public var base: LinkDraftBase?

  public init(op: LinkOp, owner: String, sessionId: String, seq: Int?, setKey: String? = nil, values: LinkValues? = nil,
              rest: Int64? = nil, paused: Bool? = nil, saveToHealth: Bool? = nil, at: Int64? = nil,
              base: LinkDraftBase? = nil) {
    self.op = op; self.owner = owner; self.sessionId = sessionId; self.seq = seq; self.setKey = setKey; self.values = values
    self.rest = rest; self.paused = paused; self.saveToHealth = saveToHealth; self.at = at; self.base = base
  }

  /// Each op carries exactly its own fields; the others are null. `select` and `draft` have no seq.
  var isWellFormed: Bool {
    guard (seq == nil) == (op == .select || op == .draft) else { return false }
    let has = [setKey != nil, values != nil, rest != nil, paused != nil, saveToHealth != nil, at != nil, base != nil]
    switch op {
    case .log: return has == [true, true, false, false, false, true, false]
    case .skipRest, .addRest: return has == [false, false, true, false, false, false, false]
    case .select: return has == [true, false, false, false, false, false, false]
    case .draft: return has == [true, true, false, false, false, false, true]
    case .pause: return has == [false, false, false, true, false, false, false]
    // Watch-led (phone → watch): the Health choice. Together (watch → phone, step 4 revision 4): the tap's time.
    case .end: return has == [false, false, false, false, true, false, false]
      || has == [false, false, false, false, false, true, false]
    }
  }
}

/// Together: the phone finished the session the watch follows.
public struct LinkEnd: Equatable {
  public var sessionId: String
  public var save: Bool
  public var endedAt: Date
  public init(sessionId: String, save: Bool, endedAt: Date) {
    self.sessionId = sessionId; self.save = save; self.endedAt = endedAt
  }
}

public enum LinkMessage: Equatable {
  case live(LinkLive)
  case cmd(LinkCommand)
  case end(LinkEnd)
  case status
  case idle(unsent: Int)

  public static let version = 2
  /// One link message is small; anything bigger is refused before it is decoded.
  public static let maxBytes = 16 * 1024

  /// What the watch receives (PROTOCOL §8): `live`, `end`, `status`, and `cmd` with a Watch-led op. Throws on
  /// anything else, `idle` and `select` included (only the phone receives those).
  public static func parse(_ json: String) throws -> LinkMessage {
    let data = Data(json.utf8)
    guard data.count <= maxBytes else { throw FreyaParseError.badValue("size") }
    // JSONDecoder reads 6.0 or 6e0 as an Int; the phone's parser doesn't. Only the set values may be decimals.
    guard let raw = try? JSONSerialization.jsonObject(with: data), wholeIntegers(raw, key: nil) else {
      throw FreyaParseError.badValue("number")
    }
    let m: LinkMessage
    do {
      m = try JSONDecoder().decode(Wire.self, from: data).message
    } catch let e as FreyaParseError {
      throw e
    } catch {
      throw FreyaParseError.notJSON
    }
    switch m {
    case .idle: throw FreyaParseError.badValue("kind")
    case .cmd(let c) where c.op == .select || c.op == .draft: throw FreyaParseError.badValue("op")
    default: return m
    }
  }

  private static let decimalKeys: Set<String> = ["reps", "weight", "rir"]

  /// Every number outside the set values is a whole JSON integer, as written (no `.0`, no exponent).
  private static func wholeIntegers(_ o: Any, key: String?) -> Bool {
    if let d = o as? [String: Any] { return d.allSatisfy { wholeIntegers($0.value, key: $0.key) } }
    if let a = o as? [Any] { return a.allSatisfy { wholeIntegers($0, key: key) } }
    if let n = o as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), CFNumberIsFloatType(n) {
      return key.map(decimalKeys.contains) ?? false
    }
    return true
  }

  /// A WatchConnectivity message (`["freya": "<json>"]`, also each reply).
  public static func parse(message: [String: Any]) throws -> LinkMessage {
    guard message.count == 1, let s = message["freya"] as? String else { throw FreyaParseError.badValue("freya") }
    return try parse(s)
  }

  public func json() throws -> String {
    let enc = JSONEncoder()
    enc.outputFormatting = [.sortedKeys]
    return String(decoding: try enc.encode(Wire(self)), as: UTF8.self)
  }

  /// For `sendMessage` and its reply.
  public var message: [String: Any] { ["freya": (try? json()) ?? ""] }
}

/// Phone → watch, by `transferUserInfo` under its own key `freya_ack` (switch review M5): the seqs of one session's
/// queued commands the phone has handled (applied, held in Revisar, or already had). WatchConnectivity counts a
/// transfer as delivered even when the phone failed to store it, so the watch keeps a closed session's commands until
/// this names them. Never a link message: an older watch ignores the key.
public struct LinkAck: Equatable {
  public static let key = "freya_ack"
  public static let maxSeqs = 500
  public var owner: String
  public var sessionId: String
  public var seqs: [Int]
  public init(owner: String, sessionId: String, seqs: [Int]) {
    self.owner = owner; self.sessionId = sessionId; self.seqs = seqs
  }

  public static func parse(_ json: String) throws -> LinkAck {
    let data = Data(json.utf8)
    guard data.count <= LinkMessage.maxBytes else { throw FreyaParseError.badValue("size") }
    guard let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw FreyaParseError.notJSON }
    // Whole JSON integers only (JSONDecoder would read 3.0 as 3).
    guard let seqs = raw["seqs"] as? [Any], seqs.allSatisfy({
      guard let n = $0 as? NSNumber else { return false }
      return CFGetTypeID(n) != CFBooleanGetTypeID() && !CFNumberIsFloatType(n)
    }) else { throw FreyaParseError.badValue("seqs") }
    do {
      return try JSONDecoder().decode(AckWire.self, from: data).ack
    } catch let e as FreyaParseError {
      throw e
    } catch {
      throw FreyaParseError.notJSON
    }
  }

  public func json() throws -> String {
    let enc = JSONEncoder()
    enc.outputFormatting = [.sortedKeys]
    return String(decoding: try enc.encode(AckWire(ack: self)), as: UTF8.self)
  }
}

private struct AckWire: Codable {
  let ack: LinkAck
  init(ack: LinkAck) { self.ack = ack }
  init(from d: Decoder) throws {
    let o = try StrictObject(d, required: ["v", "kind", "owner", "sessionId", "seqs"])
    guard try o.int("v") == LinkMessage.version else { throw FreyaParseError.badValue("v") }
    guard try o.str("kind", max: 10) == "ack" else { throw FreyaParseError.badValue("kind") }
    let owner = try o.str("owner", max: 40)
    guard FreyaID.isOwner(owner) else { throw FreyaParseError.badValue("owner") }
    let seqs = try o.obj("seqs", [Int].self)
    guard (1...LinkAck.maxSeqs).contains(seqs.count), Set(seqs).count == seqs.count,
          seqs.allSatisfy({ (1...1_000_000).contains($0) }) else { throw FreyaParseError.badValue("seqs") }
    ack = LinkAck(owner: owner, sessionId: try o.matching("sessionId", anyUUID), seqs: seqs)
  }
  func encode(to e: Encoder) throws {
    var w = StrictWriter(e)
    try w.put("v", LinkMessage.version); try w.put("kind", "ack"); try w.put("owner", ack.owner)
    try w.put("sessionId", ack.sessionId); try w.put("seqs", ack.seqs)
  }
}

/// Rest ends travel as whole milliseconds. One function turns the watch's `Date` into them, both when it builds a
/// `live` and when it checks a command's rest, so the two can't round differently. Int64, never Int: on arm64_32
/// `Int(…)` of an epoch in ms would trap.
public enum RestClock {
  public static func millis(_ d: Date) -> Int64 { Int64((d.timeIntervalSince1970 * 1000).rounded()) }
  /// Whether a command's `rest` names this rest.
  public static func matches(_ endsAt: Int64, _ d: Date) -> Bool { endsAt == millis(d) }
}

// MARK: - Strict wire format

private let anyUUID = #"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$"#
/// A copy's set (`<slotEntryId>:<n>`) or one of an exercise added on the phone (`x<id>:<n>`, part 2).
private let setKeyPattern = #"^x?[0-9]{1,10}:[0-9]{1,4}$"#
private let epochPattern = #"^[0-9a-f]{8,32}$"#
/// 2020-09-13 … 2100-01-01 in ms (Int64: past 2^31).
private let endsAtRange: ClosedRange<Int64> = 1_600_000_000_000...4_102_444_800_000

private extension StrictObject {
  func matching(_ k: String, _ pattern: String, max: Int = 40) throws -> String {
    let v = try str(k, max: max)
    guard v.range(of: pattern, options: .regularExpression) != nil else { throw FreyaParseError.badValue(k) }
    return v
  }
  func matchingOpt(_ k: String, _ pattern: String) throws -> String? {
    try c.decodeNil(forKey: AnyKey(k)) ? nil : try matching(k, pattern)
  }
  func ranged(_ k: String, _ r: ClosedRange<Int>) throws -> Int {
    let v = try int(k)
    guard r.contains(v) else { throw FreyaParseError.badValue(k) }
    return v
  }
  /// Epoch milliseconds: decoded as Int64 (an `Int` decode fails past 2^31 on arm64_32).
  func ranged(_ k: String, _ r: ClosedRange<Int64>) throws -> Int64 {
    let v = try c.decode(Int64.self, forKey: AnyKey(k))
    guard r.contains(v) else { throw FreyaParseError.badValue(k) }
    return v
  }
  func boolOpt(_ k: String) throws -> Bool? { try c.decodeNil(forKey: AnyKey(k)) ? nil : try bool(k) }
  func value(_ k: String) throws -> Double? {
    guard let v = try numOpt(k) else { return nil }
    guard (0...100_000).contains(v) else { throw FreyaParseError.badValue(k) }
    return v
  }
}

private struct WireValues: Codable {
  let v: LinkValues
  init(_ v: LinkValues) { self.v = v }
  init(from d: Decoder) throws {
    let o = try StrictObject(d, required: ["reps", "weight", "rir", "weightUnit"])
    let unit: Int? = try o.c.decodeNil(forKey: AnyKey("weightUnit")) ? nil : try o.ranged("weightUnit", Wire.ids)
    v = LinkValues(reps: try o.value("reps"), weight: try o.value("weight"), rir: try o.value("rir"), weightUnit: unit)
  }
  func encode(to e: Encoder) throws {
    var w = StrictWriter(e); try w.opt("reps", v.reps); try w.opt("weight", v.weight); try w.opt("rir", v.rir)
    try w.opt("weightUnit", v.weightUnit)
  }
}

private struct WireBase: Codable {
  let b: LinkDraftBase
  init(_ b: LinkDraftBase) { self.b = b }
  init(from d: Decoder) throws {
    let o = try StrictObject(d, required: ["epoch", "rev", "edit"])
    b = LinkDraftBase(epoch: try o.matching("epoch", epochPattern), rev: try o.ranged("rev", 0...1_000_000),
                      edit: try o.ranged("edit", 1...1_000_000))
  }
  func encode(to e: Encoder) throws {
    var w = StrictWriter(e); try w.put("epoch", b.epoch); try w.put("rev", b.rev); try w.put("edit", b.edit)
  }
}

private struct WireRest: Codable {
  let r: LinkRest
  init(_ r: LinkRest) { self.r = r }
  init(from d: Decoder) throws {
    let o = try StrictObject(d, required: ["endsAt", "total"])
    r = LinkRest(endsAt: try o.ranged("endsAt", endsAtRange), total: try o.ranged("total", 0...3600))
  }
  func encode(to e: Encoder) throws { var w = StrictWriter(e); try w.put("endsAt", r.endsAt); try w.put("total", r.total) }
}

private struct Wire: Codable {
  let message: LinkMessage
  init(_ m: LinkMessage) { message = m }

  static let liveKeys = ["v", "kind", "owner", "sessionId", "routineId", "dayId", "iteration", "setKey", "draft",
                         "canLog", "rest", "paused", "phase", "done", "lastSeq", "unsent", "workoutStart", "sentAt",
                         "exercise", "draftEpoch", "draftRev", "watchEdit", "doneValues"]
  static let cmdKeys = ["v", "kind", "op", "owner", "sessionId", "seq", "setKey", "values", "rest", "paused",
                        "saveToHealth", "at", "base"]
  static let ids = 1...Int(Int32.max)

  private struct Peek: Decodable { let kind: String }

  init(from d: Decoder) throws {
    let kind = try Peek(from: d).kind
    switch kind {
    case "live":
      let o = try StrictObject(d, required: Wire.liveKeys)
      try Wire.version(o)
      let owner = try o.str("owner", max: 40)
      guard FreyaID.isOwner(owner) else { throw FreyaParseError.badValue("owner") }
      guard let phase = LinkPhase(rawValue: try o.str("phase", max: 20)) else { throw FreyaParseError.badValue("phase") }
      let done = try o.obj("done", [String].self)
      guard done.count <= 500, Set(done).count == done.count,
            done.allSatisfy({ $0.range(of: setKeyPattern, options: .regularExpression) != nil }) else {
        throw FreyaParseError.badValue("done")
      }
      let doneValues = try o.obj("doneValues", [String: WireValues].self).mapValues(\.v)
      guard doneValues.count <= 100, doneValues.keys.allSatisfy(Set(done).contains) else {
        throw FreyaParseError.badValue("doneValues")
      }
      message = .live(LinkLive(
        owner: owner, sessionId: try o.matching("sessionId", anyUUID), routineId: try o.ranged("routineId", Wire.ids),
        dayId: try o.ranged("dayId", Wire.ids), iteration: try o.ranged("iteration", 1...10_000),
        setKey: try o.matchingOpt("setKey", setKeyPattern), draft: try o.objOpt("draft", WireValues.self)?.v,
        canLog: try o.bool("canLog"), rest: try o.objOpt("rest", WireRest.self)?.r, paused: try o.bool("paused"),
        phase: phase, done: done, lastSeq: try o.ranged("lastSeq", 0...1_000_000),
        unsent: try o.ranged("unsent", 0...100_000), workoutStart: try o.ranged("workoutStart", endsAtRange),
        sentAt: try o.ranged("sentAt", endsAtRange), exercise: try Wire.exercise(o),
        draftEpoch: try o.matchingOpt("draftEpoch", epochPattern), draftRev: try o.ranged("draftRev", 0...1_000_000),
        watchEdit: try o.ranged("watchEdit", 0...1_000_000), doneValues: doneValues))
    case "cmd":
      let o = try StrictObject(d, required: Wire.cmdKeys)
      try Wire.version(o)
      guard let op = LinkOp(rawValue: try o.str("op", max: 20)) else { throw FreyaParseError.badValue("op") }
      let restMs: Int64? = try o.c.decodeNil(forKey: AnyKey("rest")) ? nil : try o.ranged("rest", endsAtRange)
      let owner = try o.str("owner", max: 40)
      guard FreyaID.isOwner(owner) else { throw FreyaParseError.badValue("owner") }
      let seq: Int? = try o.c.decodeNil(forKey: AnyKey("seq")) ? nil : try o.ranged("seq", 1...1_000_000)
      let c = LinkCommand(op: op, owner: owner, sessionId: try o.matching("sessionId", anyUUID), seq: seq,
                          setKey: try o.matchingOpt("setKey", setKeyPattern),
                          values: try o.objOpt("values", WireValues.self)?.v, rest: restMs,
                          paused: try o.boolOpt("paused"), saveToHealth: try o.boolOpt("saveToHealth"),
                          at: try o.c.decodeNil(forKey: AnyKey("at")) ? nil : try o.ranged("at", endsAtRange),
                          base: try o.objOpt("base", WireBase.self)?.b)
      guard c.isWellFormed else { throw FreyaParseError.badValue("op") }
      message = .cmd(c)
    case "end":
      let o = try StrictObject(d, required: ["v", "kind", "sessionId", "save", "endedAt"])
      try Wire.version(o)
      message = .end(LinkEnd(sessionId: try o.matching("sessionId", anyUUID), save: try o.bool("save"),
                             endedAt: try o.date("endedAt")))
    case "status":
      let o = try StrictObject(d, required: ["v", "kind"])
      try Wire.version(o)
      message = .status
    case "idle":
      let o = try StrictObject(d, required: ["v", "kind", "unsent"])
      try Wire.version(o)
      message = .idle(unsent: try o.ranged("unsent", 0...100_000))
    default:
      throw FreyaParseError.badValue("kind")
    }
  }

  /// 1–120 Unicode scalars (as the phone counts runes), no control characters: a name for the screen.
  static func exercise(_ o: StrictObject) throws -> String? {
    guard let v = try o.strOpt("exercise", max: 120) else { return nil }
    // Control characters only (Cc, as the phone checks); a joiner inside an emoji is a name's own business.
    guard !v.isEmpty, v.unicodeScalars.count <= 120,
          !v.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else {
      throw FreyaParseError.badValue("exercise")
    }
    return v
  }

  static func version(_ o: StrictObject) throws {
    guard try o.int("v") == LinkMessage.version else { throw FreyaParseError.badValue("v") }
  }

  func encode(to e: Encoder) throws {
    var w = StrictWriter(e)
    try w.put("v", LinkMessage.version)
    switch message {
    case .live(let l):
      try w.put("kind", "live"); try w.put("owner", l.owner); try w.put("sessionId", l.sessionId)
      try w.put("routineId", l.routineId); try w.put("dayId", l.dayId); try w.put("iteration", l.iteration)
      try w.opt("setKey", l.setKey); try w.opt("draft", l.draft.map(WireValues.init)); try w.put("canLog", l.canLog)
      try w.opt("rest", l.rest.map(WireRest.init)); try w.put("paused", l.paused); try w.put("phase", l.phase.rawValue)
      try w.put("done", l.done); try w.put("lastSeq", l.lastSeq); try w.put("unsent", l.unsent)
      try w.put("workoutStart", l.workoutStart); try w.put("sentAt", l.sentAt); try w.opt("exercise", l.exercise)
      try w.opt("draftEpoch", l.draftEpoch); try w.put("draftRev", l.draftRev); try w.put("watchEdit", l.watchEdit)
      try w.put("doneValues", l.doneValues.mapValues(WireValues.init))
    case .cmd(let c):
      try w.put("kind", "cmd"); try w.put("op", c.op.rawValue); try w.put("owner", c.owner)
      try w.put("sessionId", c.sessionId); try w.opt("seq", c.seq); try w.opt("setKey", c.setKey); try w.opt("values", c.values.map(WireValues.init))
      try w.opt("rest", c.rest); try w.opt("paused", c.paused); try w.opt("saveToHealth", c.saveToHealth)
      try w.opt("at", c.at); try w.opt("base", c.base.map(WireBase.init))
    case .end(let x):
      try w.put("kind", "end"); try w.put("sessionId", x.sessionId); try w.put("save", x.save)
      try w.date("endedAt", x.endedAt)
    case .status: try w.put("kind", "status")
    case .idle(let unsent): try w.put("kind", "idle"); try w.put("unsent", unsent)
    }
  }
}
