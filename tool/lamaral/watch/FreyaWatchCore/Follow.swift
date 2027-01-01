// Follow mode (Together, step 4): the watch shows the phone's gym mode and sends its taps as commands; the phone is
// the only writer. tool/lamaral/watch/FOLLOW-PLAN.md (revision 4) and PROTOCOL.md §8. Pure value types and
// decisions, host-tested (test/lamaral/watch/swift/follow_test.swift); AppModel persists `FollowData` as
// `follow.json` before every send and drives HealthKit and WatchConnectivity from the effects returned here.
// Follow mode never builds a `WatchEvent` and never touches `EventQueue`: a followed set exists only as a command.
import Foundation

public enum FollowPhase: Codable, Equatable {
  /// Following the phone's `live`s.
  case following
  /// No reply or not reachable: the watch counts rest by itself and keeps its commands for later.
  case dropped
  /// Encerrar on the watch: the workout ended on both (the `end` command waits for the phone); the summary is shown
  /// (Salvar / Não salvar), nothing saved yet.
  case stopped(endedAt: Date)
  /// Saving or discarding the Health workout; cleared only once that succeeded (never a second save).
  case ending(save: Bool, endedAt: Date)
}

/// A command waiting for the phone: kept until a `live` covers it (open session) or, for a closed session, until its
/// queued transfer finished. Only a full wipe deletes it otherwise.
public struct FollowPending: Codable, Equatable {
  public var owner: String
  public var sessionId: String
  public var seq: Int
  public var json: String
  /// When its last `transferUserInfo` was queued (the 24 h resend).
  public var queuedAt: Date
  /// Its transfer finished without an error. Not proof the phone stored it (M5): a closed session's command waits for
  /// the phone's ack (`confirm`).
  public var delivered = false
  /// When it was first queued (nil in a `follow.json` from before M5: `queuedAt` then). A closed session's delivered
  /// command no ack named is given up 7 days after it.
  public var since: Date?
  /// The watch's `end` (Encerrar): while it waits, the watch never follows that session again.
  public var isEnd = false
  public init(owner: String, sessionId: String, seq: Int, json: String, queuedAt: Date, isEnd: Bool = false) {
    self.owner = owner; self.sessionId = sessionId; self.seq = seq; self.json = json; self.queuedAt = queuedAt
    self.isEnd = isEnd; self.since = queuedAt
  }
}

/// A watch edit of the shown set (part 2) not yet included in a phone `live`.
public struct FollowEdit: Codable, Equatable {
  public var values: LinkValues
  public var edit: Int
  /// The phone's version it was made on.
  public var epoch: String
  public var rev: Int
  /// The message failed or no `live` came back: asked again with `status` when the phone is reachable.
  public var unanswered = false
  /// Sent again once after such a `status`.
  public var resent = false
  /// What the set showed before the first of these edits (the phone's numbers: an edit needs its draft), shown again
  /// when the phone drops the edit.
  public var before: LinkValues?
}

/// The phone's version of a set: its link's epoch and the set's rev (`live.draftEpoch`, `live.draftRev`).
public struct FollowVersion: Codable, Equatable {
  public var epoch: String
  public var rev: Int
}

/// What a waiting edit was made on: the phone's version of its set as the watch last saw it (nil: never seen with
/// an epoch), and the numbers the set showed before the edit.
public struct FollowWaitBase: Codable, Equatable {
  public var version: FollowVersion?
  public var before: LinkValues
}

/// The phone's version of the shown set and the watch's edits (part 2, `FollowState.draft`).
public struct FollowDraft: Codable, Equatable {
  /// From the newest `live`: its epoch and rev, the set they name, and the watch edit it included.
  public var epoch: String?
  public var rev = 0
  public var key: String?
  public var watchEdit = 0
  /// The newest `live` carried a draft for its set: the phone takes an edit of it (only then can the watch edit it).
  public var open = false
  /// The watch's edit counter per set (continues from `live.watchEdit`, so a new edit is never taken for an old one).
  public var counters: [String: Int] = [:]
  /// Edits not yet included, by set (only the shown set keeps one).
  public var pending: [String: FollowEdit] = [:]
  /// Edits made while the phone took none of their set (no draft for it: an overview, a rest, another set), by set:
  /// shown here and kept until a `live` carries a draft for the set (then sent, `sendWaiting`) or the set is logged.
  /// Optional: state saved before it decodes.
  public var waiting: [String: LinkValues]?
  /// The phone's numbers of the newest `live`'s set when an edit of it waits: the `before` of that edit once sent.
  public var waitingBefore: LinkValues?
  /// Per waiting edit, what it was made on: a `live` with another version of the set (the phone changed it since, or
  /// restarted) drops it, as it drops a sent edit.
  public var waitingBase: [String: FollowWaitBase]?
  /// The phone's version of each set as the newest `live` naming it had it.
  public var seen: [String: FollowVersion]?
  public init() {}

  mutating func dropWaiting(_ key: String) {
    waiting?[key] = nil
    waitingBase?[key] = nil
  }
}

/// One followed session as the watch knows it.
public struct FollowState: Codable, Equatable {
  public var owner: String
  public var sessionId: String
  public var routineId: Int
  public var dayId: Int
  public var iteration: Int
  /// The phone's workout start.
  public var workoutStart: Date
  /// Where this Health workout starts: the phone's start, or where an earlier saved part of the session ended.
  public var healthStart: Date
  /// The newest `sentAt` accepted (whole ms, phone clock).
  public var lastSentAt: Int64
  /// The phone's last applied seq, as its newest accepted `live` said.
  public var phoneSeq: Int
  /// The highest seq this watch sent in this session.
  public var highestSent = 0
  /// Any `live` of this session (accepted or not).
  public var lastContact: Date
  /// Any tap on a follow screen.
  public var lastUse: Date
  public var phase: FollowPhase = .following
  /// What the screens show: pages from the copy's day (or the phone's one set), the current set and the rest.
  public var view: SessionState
  /// The set the watch may log now; nil (the phone shows no set) hides the log button.
  public var setKey: String?
  /// Rest ends the watch has heard of (whole ms): taps and alerts once per rest.
  public var knownRests: [Int64] = []
  /// A set was logged in this Health workout, on either device (a split or a wipe saves only then).
  public var anySet = false
  /// The 20 min check asked the phone (`status`) and is waiting for its answer.
  public var statusAskedAt: Date?
  /// The Health save of `ending` was started (`finishWorkout` called). A relaunch that finds no HealthKit session
  /// then knows it finished: it never saves a second workout.
  public var saveStarted = false
  /// The Health save of `ending` failed: "O Saúde não salvou o treino" shows (Tentar de novo / Não salvar). Nothing
  /// retries or discards it alone.
  public var saveFailed = false
  /// Part 2: the phone's version of the shown set and the watch's edits. Nil until the first part 2 `live`.
  public var draft: FollowDraft?
  /// Part 2: a swipe or an edit didn't reach the phone: `status` when it is reachable again.
  public var statusOwed: Bool?

  /// The end the watch picks itself (timeouts, a split, a wipe, Encerrar): the later of the last contact and the
  /// last use.
  public var endTime: Date { max(lastContact, lastUse) }
  public var isActive: Bool { phase == .following || phase == .dropped }
}

/// Per session id, what outlives one follow: when it ended (on either device), where an already saved part ended,
/// and the highest seq this watch sent in it. Kept for 2 days.
public struct FollowBook: Codable, Equatable {
  /// The end's time. A `live` built after it (by `sentAt`) is the phone reopening that workout: it is followed again.
  public var ended: [String: Date] = [:]
  public var savedUntil: [String: Date] = [:]
  /// Never reset when the session is followed again: a seq the phone may still hold is never sent twice.
  public var highestSeq: [String: SeqMark] = [:]
  public init() {}

  public struct SeqMark: Codable, Equatable {
    public var seq: Int
    public var at: Date
  }

  public func seq(_ sessionId: String) -> Int { highestSeq[sessionId]?.seq ?? 0 }

  mutating func noteSeq(_ sessionId: String, _ seq: Int, at: Date) {
    highestSeq[sessionId] = SeqMark(seq: max(self.seq(sessionId), seq), at: at)
  }

  mutating func prune(now: Date) {
    let keep = { (d: Date) in now.timeIntervalSince(d) < 2 * 86_400 }
    ended = ended.filter { keep($0.value) }
    savedUntil = savedUntil.filter { keep($0.value) }
    highestSeq = highestSeq.filter { keep($0.value.at) }
  }
}

public enum FollowWaitScreen: Equatable {
  /// "Aguardando o iPhone…"
  case waiting
  /// Still waiting, and "Só no relógio" is offered (from 30 s).
  case offerAlone
  /// 3 min with no usable `live` and no tap: end the HealthKit session unsaved, back to Hoje.
  case giveUp
}

public enum LedStartAction: Equatable {
  /// Start the HealthKit session now (no builder collection yet) and wait for a `live`. `askStatus`: the start waited
  /// its turn (behind a save or the summary), so the phone's `live`s may be too old: ask it.
  case startHealthKit(askStatus: Bool)
  /// A followed workout or a waiting one is already there: bring it forward.
  case bringForward
  /// A workout is ending: this start runs once the save finished.
  case waitTurn
}

/// What a `live` did. `taps` and `alertAt` are for AppModel to play and schedule.
public enum LiveEffect: Equatable {
  case ignored
  /// Not newer than the last accepted one (by `sentAt`): only the timers moved.
  case stale
  /// Its `lastSeq` doesn't cover this watch's commands: timers moved, these are sent again; set and rest kept.
  case behind(resend: [FollowPending])
  case accepted(tap: WatchHaptic?, alertAt: Int64?)
  /// The first usable `live` after a led start (or Acompanhar): start the Health workout's collection there.
  case began(healthStart: Date)
  /// A new session id from the phone: the current Health workout ends (saved only if it had a set), a new one starts.
  case switched(saveOld: Bool, oldStart: Date, oldEnd: Date, healthStart: Date)
}

public enum FollowEndEffect: Equatable {
  case ignored
  /// Save or discard the Health workout, ending at `endedAt`, then call `finished`.
  case finish(save: Bool, endedAt: Date)
  /// A wipe during "Aguardando o iPhone": end the led start's HealthKit session unsaved.
  case stopWaiting
}

/// How a pending end reaches Health (`FollowData.endRoute`).
public enum FollowEndRoute: Equatable {
  /// Finish the HealthKit session (save or discard).
  case healthKit
  /// Recovery may still bring the session back: it runs the end.
  case wait
  /// No session, never saved: save from the recorded start, without heart rate.
  case withoutSession
  /// No session and nothing to do: a save had started (it finished before a crash), or it is a discard. Clear it,
  /// never save again.
  case clear
}

/// A switch's old part whose Health save failed: kept, the same question as a failed end.
public struct FollowHeldPart: Codable, Equatable {
  public var start: Date
  public var endedAt: Date
  /// Where the new session's Health workout starts once this is settled.
  public var nextStart: Date
}

public enum FollowPartEffect: Equatable {
  /// Kept: the question shows.
  case hold
  /// Try the old part's save again, then start the new part at `nextStart`.
  case retry(endedAt: Date, nextStart: Date)
  /// Discard the old part, then start the new part.
  case discardThenStart(nextStart: Date)
}

public enum FollowTimeout: Equatable {
  case none
  /// 20 min with no contact and no use: ask the phone (it is reachable). No answer asks nothing on the watch: it
  /// keeps going until the phone's `end` comes or the 60 min save.
  case askStatus
  /// 60 min: save, ending at the later of the last contact and the last use.
  case autoSave(endedAt: Date)
}

/// Encerrar on the watch while following: one plan, so a different decision edits this and its test, not the
/// screens. Mateus (revision 4): it ends the whole workout, on both.
public struct FollowStop: Equatable {
  /// The watch's Health workout is saved at once, ending at `endedAt` (the tap).
  public var stopWatch: Bool
  /// The phone gets `end` (a sequenced command after every waiting set).
  public var tellPhone: Bool
  /// The waiting commands stay and keep going to the phone.
  public var keepCommands: Bool
  public var endedAt: Date
  /// The `end` command (nil when `tellPhone` is false).
  public var json: String?
}

public struct FollowData: Codable, Equatable {
  public var current: FollowState?
  /// A led start's HealthKit session runs and no usable `live` came yet.
  public var waitingSince: Date?
  /// A led start that arrived while a workout was ending.
  public var ledStartPending = false
  public var book = FollowBook()
  public var outbox: [FollowPending] = []
  /// A switch's old part whose save failed (see `FollowHeldPart`).
  public var heldPart: FollowHeldPart?
  /// A switch's old part being saved now; a relaunch decides what it becomes (`recoverPart`).
  public var partSaving: FollowHeldPart?
  /// A workout was discarded because Health permission is off: say so once ("O Saúde não tem permissão…").
  public var healthDeniedNotice = false
  public init() {}

  public static let fileName = "follow.json"
  public static let offerAlone: TimeInterval = 30
  public static let waitLimit: TimeInterval = 180
  /// The age (by `sentAt`) of a `live` a led start may use.
  public static let ledStartAge: TimeInterval = 120
  /// The age (by `sentAt`) of a `live` Acompanhar may use.
  public static let acompanharAge: TimeInterval = 20 * 60
  public static let statusAfter: TimeInterval = 20 * 60
  public static let saveAfter: TimeInterval = 60 * 60
  public static let resendAfter: TimeInterval = 24 * 3600
  /// A rest is known (alert, tap) only when it ends more than this ahead.
  public static let restLead: TimeInterval = 2

  /// Waiting commands count in the unsent report (`QueueReport`, `live`/`idle` `unsent`).
  public var unsentCount: Int { outbox.count }
  /// The followed workout runs on the watch (start requests bring it forward).
  public var isFollowing: Bool { current != nil || waitingSince != nil }

  // MARK: starting

  /// `handle(_ workoutConfiguration:)` with the led marker.
  public mutating func ledStart(now: Date, waited: Bool = false) -> LedStartAction {
    switch current?.phase {
    case .ending?, .stopped?: ledStartPending = true; return .waitTurn
    default: break
    }
    if current != nil || waitingSince != nil { return .bringForward }
    waitingSince = now
    return .startHealthKit(askStatus: waited)
  }

  public func waitScreen(now: Date) -> FollowWaitScreen? {
    guard let since = waitingSince, current == nil else { return nil }
    let waited = now.timeIntervalSince(since)
    if waited >= FollowData.waitLimit { return .giveUp }
    return waited >= FollowData.offerAlone ? .offerAlone : .waiting
  }

  /// "Só no relógio" (tapped) or the 3 min limit: the wait is over.
  public mutating func stopWaiting() { waitingSince = nil }

  static func sent(_ l: LinkLive) -> Date { Date(timeIntervalSince1970: TimeInterval(l.sentAt) / 1000) }

  /// A `live` this watch may follow: this copy's owner, not over, at most `maxAge` old by its `sentAt` (never by its
  /// arrival). A session that ended is followed again only by a `live` built after its end (the phone reopened it),
  /// and never while the watch's own `end` for it waits.
  public func usable(_ l: LinkLive, copyOwner: String?, now: Date, maxAge: TimeInterval) -> Bool {
    guard let owner = copyOwner, owner == l.owner, l.phase != .ended else { return false }
    if let e = book.ended[l.sessionId], FollowData.sent(l) <= e { return false }
    if outbox.contains(where: { $0.isEnd && !$0.delivered && $0.sessionId == l.sessionId }) { return false }
    let age = now.timeIntervalSince(FollowData.sent(l))
    return age <= maxAge && age >= -maxAge
  }

  /// Hoje's "Treino no iPhone · Acompanhar": the context's `live`, when usable and nothing runs here.
  public func acompanharOffer(_ l: LinkLive?, copyOwner: String?, now: Date, sessionRunning: Bool) -> Bool {
    guard let l, !sessionRunning, !isFollowing else { return false }
    return usable(l, copyOwner: copyOwner, now: now, maxAge: FollowData.acompanharAge)
  }

  /// Acompanhar tapped with this `live` (the phone's fresh answer to `status` when it came, else the context's).
  public mutating func acompanhar(_ l: LinkLive, copy: WatchCopy?, now: Date) -> LiveEffect {
    guard current == nil, let copy,
          usable(l, copyOwner: copy.owner, now: now, maxAge: FollowData.acompanharAge)
    else { return .ignored }
    waitingSince = nil
    let s = FollowData.begin(l, copy: copy, now: now, book: book)
    current = s
    return .began(healthStart: s.healthStart)
  }

  static func begin(_ l: LinkLive, copy: WatchCopy, now: Date, book: FollowBook) -> FollowState {
    let start = Date(timeIntervalSince1970: TimeInterval(l.workoutStart) / 1000)
    let health = max(start, book.savedUntil[l.sessionId] ?? start)
    var s = FollowState(owner: l.owner, sessionId: l.sessionId, routineId: l.routineId, dayId: l.dayId,
                        iteration: l.iteration, workoutStart: start, healthStart: health, lastSentAt: 0,
                        phoneSeq: l.lastSeq, highestSent: 0,
                        lastContact: min(now, sent(l)), lastUse: now,
                        view: FollowView.empty(l, copy: copy, start: health))
    _ = FollowData.apply(l, to: &s, copy: copy, now: now)
    return s
  }

  // MARK: the phone's live

  /// A `live` by message, reply or context. `copy`: the watch's routine copy (owner, pages).
  public mutating func receive(_ l: LinkLive, copy: WatchCopy?, now: Date) -> LiveEffect {
    book.prune(now: now)
    guard let copy, copy.owner == l.owner else { return .ignored }
    let owner = copy.owner
    if var s = current {
      if s.sessionId == l.sessionId {
        if case .ending = s.phase { return .ignored }
        if case .stopped = s.phase { return .ignored }
        // Any live of the session restarts the timers, accepted or not (review point 10), counted from when the phone
        // built it: a context `live` read again at launch is old contact, not contact now.
        s.lastContact = max(s.lastContact, min(now, FollowData.sent(l)))
        defer { current = s }
        guard l.sentAt > s.lastSentAt else { return .stale }
        // A fresh answer: the phone is there, so no 20 min question is open.
        s.statusAskedAt = nil
        guard l.lastSeq >= s.highestSent else {
          return .behind(resend: outbox.filter { $0.sessionId == s.sessionId && $0.seq > l.lastSeq })
        }
        let effect = FollowData.apply(l, to: &s, copy: copy, now: now)
        cover(sessionId: s.sessionId, upTo: l.lastSeq)
        return effect
      }
      // Another session id while following: the phone picked a new one (a restart lost the saved id).
      guard s.isActive, usable(l, copyOwner: owner, now: now, maxAge: FollowData.acompanharAge) else {
        return .ignored
      }
      // An earlier switch's old part is still being saved or waits for its answer: this one waits (a later live
      // brings it again).
      guard heldPart == nil, partSaving == nil else { return .ignored }
      let saveOld = s.anySet, oldStart = s.healthStart, oldEnd = s.endTime
      if saveOld { book.savedUntil[s.sessionId] = oldEnd }
      let n = FollowData.begin(l, copy: copy, now: now, book: book)
      current = n
      partSaving = FollowHeldPart(start: oldStart, endedAt: oldEnd, nextStart: n.healthStart)
      return .switched(saveOld: saveOld, oldStart: oldStart, oldEnd: oldEnd, healthStart: n.healthStart)
    }
    guard waitingSince != nil,
          usable(l, copyOwner: owner, now: now, maxAge: FollowData.ledStartAge) else { return .ignored }
    waitingSince = nil
    let s = FollowData.begin(l, copy: copy, now: now, book: book)
    current = s
    return .began(healthStart: s.healthStart)
  }

  /// Applies an accepted `live` to the state and returns the taps it brings.
  static func apply(_ l: LinkLive, to s: inout FollowState, copy: WatchCopy, now: Date) -> LiveEffect {
    let doneBefore = Set(s.view.logs.keys)
    s.lastSentAt = l.sentAt
    s.phoneSeq = l.lastSeq
    s.routineId = l.routineId
    s.dayId = l.dayId
    s.iteration = l.iteration
    s.phase = .following
    s.setKey = l.setKey
    s.view = FollowView.update(s.view, live: l, copy: copy, now: now)
    FollowData.applyDraft(l, to: &s)
    if !l.done.isEmpty { s.anySet = true }
    var alert: Int64?
    if let r = l.rest, !s.knownRests.contains(r.endsAt),
       Date(timeIntervalSince1970: TimeInterval(r.endsAt) / 1000).timeIntervalSince(now) > FollowData.restLead {
      s.knownRests = Array((s.knownRests + [r.endsAt]).suffix(50))
      alert = r.endsAt
    }
    let newlyDone = !Set(l.done).subtracting(doneBefore).isEmpty
    let tap: WatchHaptic? = alert != nil ? .restStart : (newlyDone ? .logged : nil)
    return .accepted(tap: tap, alertAt: alert)
  }

  // MARK: the phone's end and the timers

  public mutating func end(_ e: LinkEnd, now: Date) -> FollowEndEffect {
    book.ended[e.sessionId] = max(book.ended[e.sessionId] ?? e.endedAt, e.endedAt)
    // The workout is over on the phone: the watch's own `end` for it has nothing left to do (its sets stay).
    outbox.removeAll { $0.isEnd && $0.sessionId == e.sessionId }
    guard var s = current, s.sessionId == e.sessionId else { return .ignored }
    switch s.phase {
    case .ending: return .ignored  // one save at a time
    case .stopped:
      // The watch ended it (Encerrar): its summary decides Health, the phone's echo saves nothing.
      return .ignored
    case .following, .dropped:
      // Ended on the phone: no question here, also when the watch was out of reach or asleep meanwhile. "Sem
      // salvar" there skips the end page's notes, never the sets: a workout with a set is saved to Health anyway.
      let save = e.save || s.anySet
      s.phase = .ending(save: save, endedAt: e.endedAt)
      if save { book.savedUntil[s.sessionId] = e.endedAt }
      current = s
      return .finish(save: save, endedAt: e.endedAt)
    }
  }

  /// The save or discard finished. On failure it stays `ending` and is retried (never cleared on a failure).
  /// Returns true when a led start was waiting its turn.
  public mutating func finished(ok: Bool) -> Bool {
    guard ok, let s = current else { return false }
    switch s.phase {
    case .ending: break
    default: return false
    }
    book.noteSeq(s.sessionId, s.highestSent, at: s.endTime)
    current = nil
    let pending = ledStartPending
    ledStartPending = false
    return pending
  }

  /// The Health save is about to start: recorded before `finishWorkout`, so a relaunch never saves twice.
  public mutating func saving() {
    guard case .ending? = current?.phase else { return }
    current?.saveStarted = true
  }

  /// The Health save failed. The workout is kept and the question shows (Tentar de novo / Não salvar); only when
  /// Health permission is off (`denied`) is it discarded alone, and then the watch says so.
  public mutating func saveFailed(denied: Bool) -> FollowEndEffect {
    guard var s = current, case .ending(let save, let at) = s.phase else { return .ignored }
    s.saveStarted = false
    if save && denied {
      s.phase = .ending(save: false, endedAt: at)
      s.saveFailed = false
      healthDeniedNotice = true
      current = s
      return .finish(save: false, endedAt: at)
    }
    s.saveFailed = true
    current = s
    return .ignored
  }

  /// "Tentar de novo".
  public mutating func retrySave() -> FollowEndEffect {
    guard var s = current, case .ending(true, let at) = s.phase, s.saveFailed else { return .ignored }
    s.saveFailed = false
    current = s
    return .finish(save: true, endedAt: at)
  }

  /// The end to carry out without a tap (a check, a relaunch, recovery): never one whose save failed, which waits for
  /// the question's answer.
  public var autoEnd: (save: Bool, endedAt: Date)? {
    guard let s = current, !s.saveFailed, heldPart == nil else { return nil }
    return pendingEnd
  }

  /// How the pending end reaches Health. With no HealthKit session it never saves once a save had started.
  public func endRoute(hasSession: Bool, recovering: Bool) -> FollowEndRoute {
    guard let s = current, case .ending(let save, _) = s.phase else { return .clear }
    // A switch's old part still holds the HealthKit session: this end waits for its answer.
    if heldPart != nil { return .wait }
    if hasSession { return .healthKit }
    if recovering { return .wait }
    if s.saveStarted || !save { return .clear }
    return .withoutSession
  }

  // MARK: a switch's old part

  /// The old part's save failed on a switch: kept and asked, like a failed end; discarded alone only without
  /// permission.
  public mutating func partSaveFailed(start: Date, endedAt: Date, nextStart: Date, denied: Bool) -> FollowPartEffect {
    if denied {
      healthDeniedNotice = true
      partSaving = nil
      return .discardThenStart(nextStart: nextStart)
    }
    heldPart = FollowHeldPart(start: start, endedAt: endedAt, nextStart: nextStart)
    partSaving = nil
    return .hold
  }

  /// The question's answer for a held part: Tentar de novo (`retry`) or Não salvar.
  public mutating func answerPart(retry: Bool) -> FollowPartEffect? {
    guard let p = heldPart else { return nil }
    if retry { return .retry(endedAt: p.endedAt, nextStart: p.nextStart) }
    heldPart = nil
    return .discardThenStart(nextStart: p.nextStart)
  }

  public mutating func partSaved() {
    heldPart = nil
    partSaving = nil
  }

  /// A relaunch while a switch's old part was being saved. A recovered HealthKit session is that old part, not
  /// saved yet: kept and asked. Without one, the save finished or the session is lost: never saved again.
  public mutating func recoverPart(hkRecovered: Bool) {
    guard let p = partSaving else { return }
    partSaving = nil
    if hkRecovered { heldPart = p }
  }

  /// The end still to carry out (relaunch, recovery, a retry after a failed save).
  public var pendingEnd: (save: Bool, endedAt: Date)? {
    if case .ending(let save, let at)? = current?.phase { return (save, at) }
    return nil
  }

  public func timeout(now: Date, reachable: Bool) -> FollowTimeout {
    guard let s = current, s.isActive else { return .none }
    let quiet = now.timeIntervalSince(s.endTime)
    if quiet >= FollowData.saveAfter { return .autoSave(endedAt: s.endTime) }
    guard quiet >= FollowData.statusAfter, reachable, s.statusAskedAt == nil else { return .none }
    return .askStatus
  }

  public mutating func askedStatus(now: Date) { current?.statusAskedAt = now }

  /// Any tap on a follow screen.
  public mutating func use(now: Date) {
    guard current != nil else { return }
    current?.lastUse = now
    current?.statusAskedAt = nil
  }

  /// The 60 min save.
  public mutating func endHere(save: Bool, endedAt: Date) -> FollowEndEffect {
    guard var s = current, s.isActive else { return .ignored }
    s.phase = .ending(save: save, endedAt: endedAt)
    if save { book.savedUntil[s.sessionId] = endedAt }
    current = s
    return .finish(save: save, endedAt: endedAt)
  }

  // MARK: Encerrar on the watch

  public static func encerrar(now: Date) -> FollowStop {
    FollowStop(stopWatch: true, tellPhone: true, keepCommands: true, endedAt: now, json: nil)
  }

  /// "Encerrar o treino?" is asked only while sets are left: in the followed day, or the phone's set on screen when it
  /// isn't done (an exercise added on the phone has no page here).
  public var encerrarAsks: Bool {
    guard let s = current else { return false }
    let v = s.view
    if let key = s.setKey, v.logs[key] == nil { return true }
    return v.pages.contains { v.logs[$0.key] == nil }
  }

  /// Encerrar: the workout ends on both (Mateus, Dec 31: "Encerrar on the Watch ends that workout, full stop"). The
  /// watch saves its Health workout at once, ending at the tap, with no choice after it; the phone gets `end` with
  /// the next seq, so it comes after every waiting set; the watch doesn't follow this session again. `.stopped` (the
  /// summary's choice of earlier revisions) is never entered any more.
  public mutating func encerrar(now: Date, outstanding: [Int]) throws -> FollowStop? {
    guard var s = current, s.isActive else { return nil }
    var plan = FollowData.encerrar(now: now)
    if plan.tellPhone, let seq = nextSeq(outstanding: outstanding) {
      let c = LinkCommand(op: .end, owner: s.owner, sessionId: s.sessionId, seq: seq, at: RestClock.millis(now))
      let json = try LinkMessage.cmd(c).json()
      plan.json = json
      s.highestSent = seq
      book.noteSeq(s.sessionId, seq, at: now)
      outbox.append(FollowPending(owner: s.owner, sessionId: s.sessionId, seq: seq, json: json, queuedAt: now,
                                  isEnd: true))
    }
    book.ended[s.sessionId] = plan.endedAt
    if plan.stopWatch {
      s.phase = .ending(save: true, endedAt: plan.endedAt)
      book.savedUntil[s.sessionId] = plan.endedAt
    }
    s.view.phase = .active
    current = s
    if !plan.keepCommands { outbox.removeAll { $0.sessionId == s.sessionId && !$0.isEnd } }
    return plan
  }

  /// At load: a summary an earlier build left waiting for Salvar no Saúde / Não salvar (`.stopped`) has no buttons any
  /// more, so it becomes Encerrar's save at the tap; launch recovery then runs it like any pending end.
  public mutating func upgradeStopped() {
    guard var s = current, case .stopped(let at) = s.phase else { return }
    s.phase = .ending(save: true, endedAt: at)
    book.savedUntil[s.sessionId] = at
    current = s
  }

  /// "Não salvar" of "O Saúde não salvou o treino": replaces a save that is failing (never one in flight: AppModel
  /// runs one save at a time). A followed workout never asks Salvar no Saúde / Não salvar otherwise.
  public mutating func endStopped(save: Bool) -> FollowEndEffect {
    guard var s = current else { return .ignored }
    if case .ending(true, let at) = s.phase, !save {
      s.phase = .ending(save: false, endedAt: at)
      s.saveStarted = false
      s.saveFailed = false
      current = s
      return .finish(save: false, endedAt: at)
    }
    guard case .stopped(let at) = s.phase else { return .ignored }
    s.phase = .ending(save: save, endedAt: at)
    if save { book.savedUntil[s.sessionId] = at }
    current = s
    return .finish(save: save, endedAt: at)
  }

  // MARK: link drop

  public mutating func dropped() { if current?.phase == .following { current?.phase = .dropped } }

  // MARK: commands (watch → phone)

  /// The next seq: past this watch's own, the phone's count, and any of this session's still in flight
  /// (`outstanding`: the seqs WatchConnectivity still holds for this session).
  public func nextSeq(outstanding: [Int]) -> Int? {
    guard let s = current else { return nil }
    let mine = outbox.filter { $0.sessionId == s.sessionId }.map(\.seq).max() ?? 0
    let before = book.seq(s.sessionId)
    return max(s.highestSent, s.phoneSeq, mine, before, outstanding.max() ?? 0) + 1
  }

  /// Whether the log button shows.
  public var canLog: Bool {
    guard let s = current, s.isActive else { return false }
    return s.setKey != nil
  }

  /// Registrar: the command (queued in the outbox) and the tap. Nil when nothing can be logged.
  public mutating func log(_ values: SetValues, now: Date, outstanding: [Int]) throws -> (String, WatchHaptic)? {
    guard canLog, var s = current, let key = s.setKey, let seq = nextSeq(outstanding: outstanding),
          let i = s.view.pages.firstIndex(where: { $0.key == key }) else { return nil }
    let c = LinkCommand(op: .log, owner: s.owner, sessionId: s.sessionId, seq: seq, setKey: key,
                        values: LinkValues(reps: values.reps, weight: values.weight, rir: values.rir,
                                           weightUnit: s.view.pages[i].weightUnitId),
                        at: RestClock.millis(now))
    let json = try LinkMessage.cmd(c).json()
    s.view.index = i
    _ = SessionEngine.log(&s.view, values: values, now: now, ids: { FollowView.displayId })
    s.setKey = s.view.phase == .active && s.view.logs[s.view.page.key] == nil ? s.view.page.key : nil
    if let r = s.view.rest {
      let ms = RestClock.millis(r.endsAt)
      if !s.knownRests.contains(ms) { s.knownRests = Array((s.knownRests + [ms]).suffix(50)) }
    }
    s.view.phase = .active
    s.highestSent = seq
    book.noteSeq(s.sessionId, seq, at: now)
    s.anySet = true
    s.lastUse = now
    current = s
    s.draft?.pending[key] = nil
    s.draft?.dropWaiting(key)  // the log carries its values
    current = s
    outbox.append(FollowPending(owner: s.owner, sessionId: s.sessionId, seq: seq, json: json, queuedAt: now))
    return (json, s.view.rest != nil ? .restStart : .logged)
  }

  /// Pular / +30 s: applied here first, then the command naming the rest it acted on.
  public mutating func restCommand(_ op: LinkOp, now: Date, outstanding: [Int]) throws -> String? {
    guard op == .skipRest || op == .addRest, var s = current, s.isActive, let r = s.view.rest,
          let seq = nextSeq(outstanding: outstanding) else { return nil }
    let named = RestClock.millis(r.endsAt)
    let c = LinkCommand(op: op, owner: s.owner, sessionId: s.sessionId, seq: seq, rest: named)
    let json = try LinkMessage.cmd(c).json()
    if op == .skipRest {
      SessionEngine.skipRest(&s.view)
      s.setKey = s.view.logs[s.view.page.key] == nil ? s.view.page.key : s.setKey
    } else {
      SessionEngine.addRest(&s.view, now: now)
      if let n = s.view.rest {
        let ms = RestClock.millis(n.endsAt)
        if !s.knownRests.contains(ms) { s.knownRests = Array((s.knownRests + [ms]).suffix(50)) }
      }
    }
    s.highestSent = seq
    book.noteSeq(s.sessionId, seq, at: now)
    s.lastUse = now
    current = s
    outbox.append(FollowPending(owner: s.owner, sessionId: s.sessionId, seq: seq, json: json, queuedAt: now))
    return json
  }

  /// A swipe: shown here at once; sent (no seq, never queued) only while the phone is reachable.
  public mutating func select(index: Int, now: Date, reachable: Bool) throws -> String? {
    guard var s = current, s.isActive, s.view.pages.indices.contains(index) else { return nil }
    SessionEngine.select(&s.view, index: index)
    let key = s.view.pages[index].key
    s.setKey = key
    s.lastUse = now
    if !reachable { s.statusOwed = true }  // part 2: the phone's `live` puts the watch back on its set
    current = s
    guard reachable else { return nil }
    return try LinkMessage.cmd(LinkCommand(op: .select, owner: s.owner, sessionId: s.sessionId, seq: nil,
                                           setKey: key)).json()
  }

  // MARK: same set, same values (part 2)

  /// A `live` of another session while an earlier switch's old part is held or being saved: that switch waits, so
  /// the answer is `idle` (not this follow's `live`, which would make the phone count the watch busy and stop).
  public func switchWaits(_ l: LinkLive) -> Bool {
    guard let s = current, s.isActive, s.sessionId != l.sessionId else { return false }
    return heldPart != nil || partSaving != nil
  }

  /// A swipe or an edit didn't reach the phone.
  public mutating func sendFailed() { current?.statusOwed = true }

  /// The phone is reachable again (or a swipe failed earlier): true when the watch should ask `status`.
  public mutating func reachableAgain() -> Bool {
    guard var s = current, s.isActive else { return false }
    let owed = s.statusOwed == true || s.draft?.pending.values.contains(where: \.unanswered) == true
    s.statusOwed = nil
    current = s
    return owed
  }

  /// Ajustar opened on this page: true when the phone takes no edit of its set now (its draft is another set's, or
  /// there is none: an overview, a rest), so the watch asks it to go there (`select`) and an edit can reach it.
  public func phoneTakesNoEdit(index: Int) -> Bool {
    guard let s = current, s.isActive, s.view.pages.indices.contains(index) else { return false }
    let key = s.view.pages[index].key
    guard s.view.logs[key] == nil else { return false }
    return !(s.draft?.open == true && s.draft?.key == key)
  }

  /// An edit of the shown set (Ajustar, the Crown): shown here at once and sent by message (`cmd draft`, no seq,
  /// never queued). While the phone takes no edit of the set (no draft for it) the edit waits here instead
  /// (`FollowDraft.waiting`) and nil comes back; nil too when the set is done or not on the watch.
  public mutating func edit(_ values: SetValues, now: Date) throws -> String? {
    guard var s = current, s.isActive, let key = s.setKey, s.view.logs[key] == nil,
          let i = s.view.pages.firstIndex(where: { $0.key == key }) else { return nil }
    let p = s.view.pages[i]
    let v = LinkValues(reps: values.reps, weight: values.weight, rir: values.rir, weightUnit: p.weightUnitId)
    var d = s.draft ?? FollowDraft()
    guard d.key == key, d.open, let epoch = d.epoch else {
      if d.waitingBase?[key] == nil {
        // A version seen before the phone's link restarted (another epoch) says nothing now: rev 0 of the current one.
        let known = d.seen?[key].flatMap { $0.epoch == d.epoch ? $0 : nil }
        let base = FollowWaitBase(version: known ?? d.epoch.map { FollowVersion(epoch: $0, rev: 0) },
                                  before: LinkValues(reps: p.reps, weight: p.weight, rir: p.rir, weightUnit: p.weightUnitId))
        d.waitingBase = (d.waitingBase ?? [:]).merging([key: base]) { $1 }
      }
      d.waiting = (d.waiting ?? [:]).merging([key: v]) { $1 }
      s.draft = d
      FollowView.show(v, key: key, in: &s.view)
      s.lastUse = now
      current = s
      return nil
    }
    let n = min(1_000_000, (d.counters[key] ?? 0) + 1)  // `applyDraft` keeps it at or above `live.watchEdit`
    d.counters[key] = n
    var e = FollowEdit(values: v, edit: n, epoch: epoch, rev: d.rev)
    e.before = d.pending[key]?.before ?? d.waitingBefore
      ?? LinkValues(reps: p.reps, weight: p.weight, rir: p.rir, weightUnit: p.weightUnitId)
    d.pending[key] = e
    d.dropWaiting(key)
    d.waitingBefore = nil
    s.draft = d
    FollowView.show(v, key: key, in: &s.view)
    s.lastUse = now
    current = s
    return try FollowData.draftJSON(s, key: key, edit: d.pending[key]!)
  }

  /// The edit's message failed, or no `live` came back.
  public mutating func editUnanswered(key: String) {
    current?.draft?.pending[key]?.unanswered = true
    current?.statusOwed = true
  }

  /// After a `status` answer: the newest unanswered edit of the shown set, sent again once. Only one made on the
  /// phone's current version is still pending (`applyDraft` dropped the others).
  public mutating func resendEdit() throws -> String? {
    guard var s = current, s.isActive, let key = s.setKey, var e = s.draft?.pending[key], e.unanswered, !e.resent
    else { return nil }
    e.resent = true
    e.unanswered = false
    s.draft?.pending[key] = e
    current = s
    return try FollowData.draftJSON(s, key: key, edit: e)
  }

  /// After a `live`: the shown set's waiting edit, now that the phone takes one (its draft is open), sent as an edit
  /// of that version. Nil when none waits.
  public mutating func sendWaiting(now: Date) throws -> String? {
    guard let s = current, let key = s.setKey, let w = s.draft?.waiting?[key], s.draft?.open == true,
          s.draft?.key == key else { return nil }
    return try edit(SetValues(reps: w.reps, weight: w.weight, rir: w.rir), now: now)
  }

  static func draftJSON(_ s: FollowState, key: String, edit e: FollowEdit) throws -> String {
    try LinkMessage.cmd(LinkCommand(op: .draft, owner: s.owner, sessionId: s.sessionId, seq: nil, setKey: key,
                                    values: e.values,
                                    base: LinkDraftBase(epoch: e.epoch, rev: e.rev, edit: e.edit))).json()
  }

  /// A `live`'s version of the shown set against the watch's edits: an edit it includes (`watchEdit`), or one made
  /// on another version (the phone changed the set, or restarted), is dropped and the phone's values show; one it
  /// doesn't include yet keeps showing. Edits of other sets are dropped (only the shown set is edited).
  static func applyDraft(_ l: LinkLive, to s: inout FollowState) {
    var d = s.draft ?? FollowDraft()
    d.epoch = l.draftEpoch
    d.rev = l.draftRev
    d.key = l.setKey
    d.watchEdit = l.watchEdit
    d.open = l.setKey != nil && l.draft != nil
    if let key = l.setKey { d.counters[key] = max(d.counters[key] ?? 0, l.watchEdit) }
    if let key = l.setKey, let ep = l.draftEpoch {
      let version = FollowVersion(epoch: ep, rev: l.draftRev)
      // A waiting edit made on an older version of the set (the phone changed it since, or restarted): the phone's
      // numbers win, as over a sent edit; without a draft, those it showed before the edit.
      if let b = d.waitingBase?[key], b.version != version {
        if l.draft == nil, s.view.logs[key] == nil { FollowView.show(b.before, key: key, in: &s.view) }
        d.dropWaiting(key)
      }
      d.seen = (d.seen ?? [:]).merging([key: version]) { $1 }
    }
    // No draft for the set: the phone doesn't take an edit of it now (an overview, a rest), so one it hasn't taken
    // in is dropped and the set shows what it did before, never a value the phone doesn't have.
    if !d.open, let key = l.setKey, let e = d.pending[key], e.edit > l.watchEdit, s.view.logs[key] == nil,
       let b = e.before {
      FollowView.show(b, key: key, in: &s.view)
    }
    d.pending = d.pending.filter { k, e in
      d.open && k == l.setKey && e.epoch == l.draftEpoch && e.rev == l.draftRev && e.edit > l.watchEdit
    }
    if let key = l.setKey, let e = d.pending[key], s.view.logs[key] == nil { FollowView.show(e.values, key: key, in: &s.view) }
    // Waiting edits: a logged set's goes (on either device); the rest keep showing over the phone's numbers. The
    // phone's numbers of the set it now takes an edit of are what that edit replaces (`sendWaiting`).
    for key in (d.waiting ?? [:]).keys where s.view.logs[key] != nil { d.dropWaiting(key) }
    d.waitingBefore = nil
    for (key, v) in d.waiting ?? [:] {
      if d.open, key == l.setKey, let i = s.view.pages.firstIndex(where: { $0.key == key }) {
        let p = s.view.pages[i]
        d.waitingBefore = LinkValues(reps: p.reps, weight: p.weight, rir: p.rir, weightUnit: p.weightUnitId)
      }
      FollowView.show(v, key: key, in: &s.view)
    }
    s.draft = d
  }

  // MARK: the outbox

  /// A `live` covered these: the phone applied them.
  mutating func cover(sessionId: String, upTo seq: Int) {
    outbox.removeAll { $0.sessionId == sessionId && $0.seq <= seq }
  }

  /// `didFinish userInfoTransfer` for this command string: delivered, which is not stored (M5). It stays until the
  /// phone's ack names it, or a `live` covers it while its session is open.
  public mutating func transferFinished(json: String, ok: Bool) {
    guard ok, let i = outbox.firstIndex(where: { $0.json == json }) else { return }
    outbox[i].delivered = true
  }

  /// The phone's ack (M5): drops exactly the named commands of that account's session, delivered or not. Returns how
  /// many went.
  @discardableResult
  public mutating func confirm(_ a: LinkAck) -> Int {
    let before = outbox.count
    let seqs = Set(a.seqs)
    outbox.removeAll { $0.owner == a.owner && $0.sessionId == a.sessionId && seqs.contains($0.seq) }
    return before - outbox.count
  }

  /// A closed session's delivered command no ack named is given up this long after it was first queued (the phone
  /// queued it again every day meanwhile).
  public static let keepUnconfirmed: TimeInterval = 7 * 24 * 3600

  /// Commands to queue again, more than 24 h after they were last queued and not held by WatchConnectivity: those
  /// not delivered, and a closed session's delivered ones no ack named yet (the phone may have failed to store them;
  /// it ignores a seq it already handled). A closed session's delivered command is given up after `keepUnconfirmed`.
  public mutating func dueForResend(now: Date, outstanding: Set<String>) -> [String] {
    let open = current.flatMap { $0.isActive ? $0.sessionId : nil }
    outbox.removeAll {
      $0.delivered && $0.sessionId != open && now.timeIntervalSince($0.since ?? $0.queuedAt) >= FollowData.keepUnconfirmed
    }
    var due: [String] = []
    for i in outbox.indices where (!outbox[i].delivered || outbox[i].sessionId != open)
      && !outstanding.contains(outbox[i].json)
      && now.timeIntervalSince(outbox[i].queuedAt) >= FollowData.resendAfter {
      outbox[i].queuedAt = now
      due.append(outbox[i].json)
    }
    return due
  }

  /// The open session's commands no `live` covered yet (sent again by message when the link returns).
  public var uncovered: [FollowPending] {
    guard let s = current, s.isActive else { return [] }
    return outbox.filter { $0.sessionId == s.sessionId }
  }

  // MARK: wipe

  /// A wipe from the phone. `plan`: what `WatchData.receive` decided. A full wipe deletes the waiting commands and
  /// discards the workout. One that isn't full (an expired login), or a `Desligar relógio` wipe that showed fewer sets
  /// than wait here, keeps the commands and stops following, saving the workout if a set was logged in it.
  public mutating func wipe(_ plan: WipePlan, now: Date) -> FollowEndEffect {
    let wasWaiting = current == nil && waitingSince != nil
    waitingSince = nil
    ledStartPending = false
    if plan.deleteQueue { outbox.removeAll() }
    guard var s = current else { return wasWaiting ? .stopWaiting : .ignored }
    if case .ending = s.phase { return .ignored }
    let save = !plan.endSessionDiscarding && s.anySet
    let at: Date
    if case .stopped(let e) = s.phase { at = e } else { at = s.endTime }
    s.phase = .ending(save: save, endedAt: at)
    if save { book.savedUntil[s.sessionId] = at }
    current = s
    return .finish(save: save, endedAt: at)
  }
}

// MARK: - The display state

enum FollowView {
  /// The display state's record and log ids. They never leave the watch, and the phone's session id may not be a
  /// UUID v7, which the saved `SessionState` requires: one fixed v7 id stands in for all of them.
  static let displayId = "00000000-0000-7000-8000-000000000000"

  /// The pages before the first `live` is applied.
  /// The copy's day for this `live`, when the copy has it (same routine).
  static func day(_ l: LinkLive, _ copy: WatchCopy) -> Day? {
    copy.routine?.id == l.routineId ? copy.day(l.dayId) : nil
  }

  static func empty(_ l: LinkLive, copy: WatchCopy, start: Date) -> SessionState {
    let rec = SessionRecord(id: displayId, routineId: l.routineId, dayId: l.dayId, iteration: l.iteration,
                            start: start, rev: 1)
    let d = day(l, copy)
    return SessionState(owner: l.owner, dayName: d?.name ?? "", session: rec, pages: d?.pages ?? [],
                        units: copy.units, plateStep: copy.plateStep)
  }

  /// A page for a set the copy doesn't have (stale copy): the phone's set alone, with its draft.
  static func phonePage(_ l: LinkLive, key: String) -> Page {
    let parts = key.split(separator: ":")
    let slotEntry = Int(parts.first ?? "") ?? 0, n = Int(parts.last ?? "") ?? 1
    let v = key == l.setKey ? l.draft : l.doneValues[key]
    return Page(key: key, slotEntryId: slotEntry, slotIndex: 0, isSuperset: false, type: "normal", exerciseId: 0,
                exerciseName: key == l.setKey ? (l.exercise ?? "") : "", setNr: n, setsTotal: n, reps: v?.reps,
                repsMax: nil, repsUnitId: 1, weight: v?.weight, weightMax: nil, weightUnitId: v?.weightUnit ?? 1,
                rir: v?.rir, rirMax: nil, rpe: nil, restSeconds: nil)
  }

  /// Shows values on a set's page (the phone's numbers, or a watch edit).
  static func show(_ v: LinkValues, key: String, in s: inout SessionState) {
    guard let i = s.pages.firstIndex(where: { $0.key == key }) else { return }
    s.pages[i].reps = v.reps; s.pages[i].weight = v.weight; s.pages[i].rir = v.rir
    if let u = v.weightUnit { s.pages[i].weightUnitId = u }
    s.phoneNumbers = (s.phoneNumbers ?? []).union([key])
  }

  static func update(_ old: SessionState, live l: LinkLive, copy: WatchCopy, now: Date) -> SessionState {
    var v = old
    let hasDay = day(l, copy) != nil
    if v.session.routineId != l.routineId || v.session.dayId != l.dayId || (v.pages.isEmpty && hasDay) {
      let fresh = empty(l, copy: copy, start: old.session.start)
      v.pages = fresh.pages
      v.dayName = fresh.dayName
      v.session.routineId = l.routineId
      v.session.dayId = l.dayId
      v.session.iteration = l.iteration
      v.index = 0
      v.logs = v.logs.filter { k, _ in v.pages.contains { $0.key == k } }
    }
    // Sets the copy lacks (a stale copy, an exercise added on the phone): the phone's sets alone.
    for key in [l.setKey].compactMap({ $0 }) + l.done where !v.pages.contains(where: { $0.key == key }) {
      v.pages.append(phonePage(l, key: key))
    }
    // A set undone on the phone leaves `done`. (A `live` behind the watch's own sends is never applied, so a set the
    // watch logged is in `done` of every `live` that gets here.)
    for key in v.logs.keys where !l.done.contains(key) { v.logs[key] = nil }
    for key in l.done {
      guard let p = v.pages.first(where: { $0.key == key }) else { continue }
      let dv = l.doneValues[key]
      if v.logs[key] != nil && dv == nil { continue }
      if let dv, let old = v.logs[key], old.repetitions == dv.reps, old.weight == dv.weight, old.rir == dv.rir,
         old.weightUnitId == (dv.weightUnit ?? old.weightUnitId) { continue }
      // The phone's logged values when it sent them, else the plan's.
      v.logs[key] = LogRecord(id: displayId, sessionId: displayId, pageKey: key, slotEntryId: p.slotEntryId,
                              exerciseId: p.exerciseId, routineId: l.routineId, iteration: l.iteration,
                              repetitions: dv == nil ? p.reps : dv?.reps, repetitionsTarget: p.reps,
                              repetitionsUnitId: p.repsUnitId, weight: dv == nil ? p.weight : dv?.weight,
                              weightTarget: p.weight, weightUnitId: dv?.weightUnit ?? p.weightUnitId,
                              rir: dv == nil ? p.rir : dv?.rir, rirTarget: p.rir, date: v.logs[key]?.date ?? now,
                              rev: (v.logs[key]?.rev ?? 0) + 1)
    }
    if let key = l.setKey, let i = v.pages.firstIndex(where: { $0.key == key }) {
      v.index = i
      if let d = l.draft, v.logs[key] == nil { show(d, key: key, in: &v) }
      if let name = l.exercise { v.pages[i].exerciseName = name }
    }
    if let r = l.rest {
      let end = Date(timeIntervalSince1970: TimeInterval(r.endsAt) / 1000)
      v.rest = end > now ? RestState(endsAt: end, total: r.total, nextIndex: v.index,
                                     lastKey: l.done.last ?? "") : nil
    } else {
      v.rest = nil
    }
    // "Encerrar o treino?" stays until it is answered; its set count follows the new `done`.
    v.phase = old.phase == .endPrompt ? .endPrompt : .active
    v.hold = nil
    v.recovered = false
    return v
  }
}

// MARK: - Start and recovery with follow mode

extension StartRequest {
  /// The Action button, Hoje and a repeated phone start: a followed (or waiting) workout comes forward, never a
  /// second one.
  public static func decide(session: SessionState?, home: HomeState, following: Bool) -> StartDecision {
    following ? .bringForward : decide(session: session, home: home)
  }
}

public enum FollowRecoveryAction: Equatable {
  /// HealthKit came back with follow state: keep following (or carry out the pending end).
  case resume
  /// No HealthKit session after the grace period: start one at the follow's Health start.
  case restart(at: Date)
  /// A pending end with no session to recover: save it from the recorded start (no heart rate) or just clear.
  case endWithoutSession(save: Bool, endedAt: Date)
  /// A pending end whose save had started and whose session is gone: it finished before the crash. Clear it, never
  /// save again.
  case clearEnded
  case waitGrace
  case nothing
}

public enum FollowRecovery {
  public static func decide(_ f: FollowData, hkRecovered: Bool, system: Bool, afterGrace: Bool) -> FollowRecoveryAction {
    guard let s = f.current else {
      if f.waitingSince != nil { return hkRecovered ? .resume : .nothing }
      return .nothing
    }
    if hkRecovered { return .resume }
    if system { return .nothing }
    guard afterGrace else { return .waitGrace }
    // A held old part waits for its answer: no new session (its answer would act on it), and Tentar de novo saves
    // from the part's own start.
    if f.heldPart != nil { return .nothing }
    if case .ending(let save, let at) = s.phase {
      return s.saveStarted ? .clearEnded : .endWithoutSession(save: save, endedAt: at)
    }
    if case .stopped = s.phase { return .nothing }
    return .restart(at: s.healthStart)
  }
}
