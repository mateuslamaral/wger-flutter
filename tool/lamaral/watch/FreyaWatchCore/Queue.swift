// Event queue (plan §3.3 "Watch side"): kept until the phone acks a server-confirmed (id, rev); un-acked events are
// re-sent after 24 h. Persisted as JSON with temp file + atomic rename (stage-1 deviation from SQLite, see report).
import Foundation

public struct QueueEntry: Codable, Equatable {
  public var id: String
  public var kind: EventKind
  public var rev: Int
  public var json: String
  public var queuedAt: Date
  public var sentAt: Date
}

public struct EventQueue: Codable, Equatable {
  public var entries: [QueueEntry] = []
  /// Owner of the queued events and its display name (owner-mismatch message).
  public var owner: String?
  public var ownerName: String?

  public init() {}

  public var isEmpty: Bool { entries.isEmpty }
  /// Sets not yet confirmed (`3 séries ainda não sincronizadas`).
  public var pendingLogs: Int { entries.filter { $0.kind == .logUpsert }.count }
  /// Sessions finished on the watch and not confirmed (added to `N/M treinos`).
  public var unconfirmedClosedSessions: Int { entries.filter { $0.kind == .sessionClose }.count }

  /// Start dates of the sessions closed here and not yet confirmed (D6: counted in the week they started).
  public var closedSessionStarts: [Date] {
    entries.filter { $0.kind == .sessionClose }
      .compactMap { try? JSONDecoder().decode(WatchEvent.self, from: Data($0.json.utf8)).session.start }
  }

  /// Adds (or supersedes, same id with a rev at least as high) an event; the caller sends it right away.
  @discardableResult
  public mutating func enqueue(_ e: WatchEvent, ownerName: String?, now: Date) throws -> QueueEntry {
    let entry = QueueEntry(id: e.id, kind: e.kind, rev: e.rev, json: try e.json(), queuedAt: now, sentAt: now)
    if let i = entries.firstIndex(where: { $0.id == e.id }) {
      if entries[i].rev <= e.rev { entries[i] = entry }
    } else {
      entries.append(entry)
    }
    owner = e.owner
    if let ownerName { self.ownerName = ownerName }
    return entry
  }

  /// Deletes entries whose id is acked with `rev >= queued rev`; unknown ids are ignored. Returns how many.
  @discardableResult
  public mutating func applyAcks(_ acks: [Ack]) -> Int {
    var best: [String: Int] = [:]
    for a in acks { best[a.id] = max(best[a.id] ?? Int.min, a.rev) }
    let before = entries.count
    entries.removeAll { e in best[e.id].map { $0 >= e.rev } ?? false }
    if entries.isEmpty { owner = nil; ownerName = nil }
    return before - entries.count
  }

  public static let resendInterval: TimeInterval = 24 * 3600

  /// Entries last sent ≥ 24 h ago; marks them sent at `now`.
  public mutating func dueForResend(now: Date, interval: TimeInterval = resendInterval) -> [QueueEntry] {
    var out: [QueueEntry] = []
    for i in entries.indices where now.timeIntervalSince(entries[i].sentAt) >= interval {
      entries[i].sentAt = now
      out.append(entries[i])
    }
    return out
  }

  /// Entries whose JSON is not among WatchConnectivity's outstanding transfers: re-transferred after activation
  /// (an event created before activation was only queued here).
  public func notOutstanding(_ outstanding: Set<String>) -> [QueueEntry] {
    entries.filter { !outstanding.contains($0.json) }
  }

  public mutating func removeAll() { entries = []; owner = nil; ownerName = nil }
}

// MARK: - Files

public enum FileProtection: Equatable {
  /// Routine copy (weights, app only).
  case complete
  /// Queue, session state, complication snapshot (written wrist-down / while locked).
  case untilFirstUnlock
}

/// Small JSON file store: temp file in the same directory + atomic rename; data-protection class on watchOS/iOS.
public struct FileStore {
  public let directory: URL

  /// W-F1: the directory (app store, App Group snapshot dir) is excluded from iCloud/Finder backups.
  public init(directory: URL) throws {
    self.directory = directory
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    var u = directory
    var rv = URLResourceValues()
    rv.isExcludedFromBackup = true
    try u.setResourceValues(rv)
  }

  public func url(_ name: String) -> URL { directory.appendingPathComponent(name) }

  public func write(_ data: Data, to name: String, protection: FileProtection) throws {
    let dest = url(name)
    let tmp = directory.appendingPathComponent(".\(name).\(UUID().uuidString).tmp")
    var opts: Data.WritingOptions = [.withoutOverwriting]
    #if os(watchOS) || os(iOS)
    opts.insert(protection == .complete ? .completeFileProtection : .completeFileProtectionUntilFirstUserAuthentication)
    #endif
    try data.write(to: tmp, options: opts)
    guard rename(tmp.path, dest.path) == 0 else {
      try? FileManager.default.removeItem(at: tmp)
      throw CocoaError(.fileWriteUnknown)
    }
  }

  public func save<T: Encodable>(_ value: T, to name: String, protection: FileProtection) throws {
    let enc = JSONEncoder()
    enc.outputFormatting = [.sortedKeys]
    enc.dateEncodingStrategy = .millisecondsSince1970
    try write(try enc.encode(value), to: name, protection: protection)
  }

  public func load<T: Decodable>(_ t: T.Type, from name: String) -> T? {
    guard let data = try? Data(contentsOf: url(name)) else { return nil }
    let dec = JSONDecoder()
    dec.dateDecodingStrategy = .millisecondsSince1970
    return try? dec.decode(T.self, from: data)
  }

  public func data(_ name: String) -> Data? { try? Data(contentsOf: url(name)) }

  public func exists(_ name: String) -> Bool { FileManager.default.fileExists(atPath: url(name).path) }

  public func delete(_ name: String) { try? FileManager.default.removeItem(at: url(name)) }
}

/// The queue with its file and an injectable clock (24 h resend is tested with a fake clock).
public final class QueueStore {
  public static let fileName = "queue.json"
  public private(set) var queue: EventQueue
  let store: FileStore
  let clock: () -> Date

  public init(store: FileStore, clock: @escaping () -> Date = Date.init) {
    self.store = store
    self.clock = clock
    queue = store.load(EventQueue.self, from: QueueStore.fileName) ?? EventQueue()
  }

  func persist() throws {
    if queue.isEmpty { store.delete(QueueStore.fileName); return }
    try store.save(queue, to: QueueStore.fileName, protection: .untilFirstUnlock)
  }

  @discardableResult
  public func enqueue(_ e: WatchEvent, ownerName: String?) throws -> QueueEntry {
    let entry = try queue.enqueue(e, ownerName: ownerName, now: clock())
    try persist()
    return entry
  }

  @discardableResult
  public func applyAcks(_ acks: [Ack]) throws -> Int {
    let n = queue.applyAcks(acks)
    if n > 0 { try persist() }
    return n
  }

  public func dueForResend() throws -> [QueueEntry] {
    let due = queue.dueForResend(now: clock())
    if !due.isEmpty { try persist() }
    return due
  }

  /// Any other change (inbound acks, wipes) applied to the queue, then persisted.
  public func mutate<R>(_ body: (inout EventQueue) -> R) throws -> R {
    let before = queue
    let r = body(&queue)
    if queue != before { try persist() }
    return r
  }

  /// Wipe: `all` deletes the queue; `routine` keeps it.
  public func wipe(_ scope: WipeScope) throws {
    guard WipePlan(scope).deleteQueue else { return }
    queue.removeAll()
    try persist()
  }
}

// MARK: - UUID v7

/// RFC 9562 UUID v7: 48-bit Unix ms, 12-bit counter in rand_a (monotonic within a ms and across clock steps
/// backwards), 62 random bits.
public final class UUIDv7Generator {
  private var lastMs: UInt64 = 0
  private var counter: UInt16 = 0
  private let lock = NSLock()
  private let clock: () -> Date
  private var rng: () -> UInt64

  public init(clock: @escaping () -> Date = Date.init,
              rng: @escaping () -> UInt64 = { UInt64.random(in: .min ... .max) }) {
    self.clock = clock
    self.rng = rng
  }

  public func next() -> String {
    lock.lock(); defer { lock.unlock() }
    var ms = UInt64(max(0, (clock().timeIntervalSince1970 * 1000).rounded(.down)))
    if ms <= lastMs {
      ms = lastMs
      if counter >= 0xFFF { ms += 1; counter = UInt16(rng() & 0x3FF) } else { counter += 1 }
    } else {
      counter = UInt16(rng() & 0x3FF)  // leave headroom for increments within the ms
    }
    lastMs = ms
    let r = rng()
    var b = [UInt8](repeating: 0, count: 16)
    for i in 0..<6 { b[i] = UInt8((ms >> (8 * (5 - UInt64(i)))) & 0xFF) }
    b[6] = 0x70 | UInt8((counter >> 8) & 0x0F)
    b[7] = UInt8(counter & 0xFF)
    b[8] = 0x80 | UInt8(r & 0x3F)
    for i in 9..<16 { b[i] = UInt8((r >> (8 * UInt64(i - 8))) & 0xFF) }
    let hex = b.map { String(format: "%02x", $0) }.joined()
    let h = Array(hex)
    return [String(h[0..<8]), String(h[8..<12]), String(h[12..<16]), String(h[16..<20]), String(h[20..<32])]
      .joined(separator: "-")
  }
}
