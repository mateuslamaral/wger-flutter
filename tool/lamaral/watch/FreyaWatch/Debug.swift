// DEBUG only: fixture scenarios for SwiftUI previews and simulator screenshots.
// Launch: `-FreyaFixture copy_basic -FreyaScreen <screen> [-FreyaDim 1]` (sample data from
// test/lamaral/watch/fixtures, bundled in Debug builds only; Release excludes the file).
#if DEBUG
import SwiftUI

enum DebugScreen: String, CaseIterable {
  case hoje, outro, set, adjust, rest, restdone, controls, end, summary, hold, superset, warmup, bodyweight
  case aod, aodrest, firstuse, loggedout, mismatch, restday, recovered, hrdenied, stale, pending, review
  // Following the iPhone (switch PR pictures, review U2).
  case followwait, followalone, acompanhar, followset, followsummary, phoneended, healthfailed
}

extension AppModel {
  /// `-FreyaLongNames 1`: the routine's longest real exercise name in place of "Supino reto" (layout checks).
  static func longNames(_ json: String) -> String {
    guard UserDefaults.standard.bool(forKey: "FreyaLongNames") else { return json }
    return json.replacingOccurrences(of: "\"Supino reto\"", with: "\"24 - Crucifixo Inverso Máquina Pegada Pronada\"")
  }

  static func fixtureCopy(_ name: String = "copy_basic") -> WatchCopy? {
    guard let url = Bundle.main.url(forResource: name, withExtension: "json"),
          let s = try? String(contentsOf: url, encoding: .utf8),
          case .copy(var c)? = try? Inbound.parse(Self.longNames(s)) else { return nil }
    // Sample days7 starts on the fixture's date: shift it so days7[0] is today (Hoje picks today by local date).
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: c.zone) ?? .current
    for i in c.days7.indices {
      c.days7[i].date = ComplicationTimeline.dayString(cal.date(byAdding: .day, value: i, to: Date())!, cal)
    }
    return c
  }

  /// Returns true when a fixture launch argument was given (then nothing real is started).
  func applyDebugLaunchArguments() -> Bool {
    let d = UserDefaults.standard
    guard let fixture = d.string(forKey: "FreyaFixture") else { return false }
    apply(DebugScreen(rawValue: d.string(forKey: "FreyaScreen") ?? "hoje") ?? .hoje, fixture: fixture)
    debugDim = d.bool(forKey: "FreyaDim")
    return true
  }

  func apply(_ screen: DebugScreen, fixture: String = "copy_basic") {
    guard let copy = Self.fixtureCopy(fixture) else { return }
    let now = Date()
    var data = WatchData()
    data.copy = copy
    data.meta.lastAckAt = now.addingTimeInterval(-26 * 3600)
    var queue = EventQueue()
    var session: SessionState?
    demoHeartRate = 128
    demoAverageHeartRate = 132
    demoNow = now

    func started(minutesAgo: Double) -> SessionState {
      try! SessionEngine.start(copy: copy, dayId: 11, now: now.addingTimeInterval(-minutesAgo * 60), ids: ids.next).0
    }
    /// Logs pages up to (not including) `upTo`, the first working set as 10 × 62,5, then rests/skips.
    func logged(upTo: Int, minutesAgo: Double = 12) -> SessionState {
      var s = started(minutesAgo: minutesAgo)
      var t = now.addingTimeInterval(-minutesAgo * 60 + 30)
      while s.index < upTo, s.phase == .active {
        let v = s.page.key == "102:1" ? SetValues(reps: 10, weight: 62.5, rir: 2) : SessionEngine.draft(s, at: s.index)
        SessionEngine.log(&s, values: v, now: t, ids: ids.next)
        SessionEngine.skipRest(&s)
        t = t.addingTimeInterval(40)
      }
      return s
    }

    switch screen {
    case .hoje, .outro: break
    case .set: session = logged(upTo: 2)
    case .adjust: session = logged(upTo: 2); adjustingIndex = 2
    case .rest, .aodrest, .restdone:
      var s = logged(upTo: 1)
      SessionEngine.log(&s, values: SetValues(reps: 10, weight: 62.5, rir: 2),
                        now: now.addingTimeInterval(screen == .restdone ? -95 : -15), ids: ids.next)
      session = s
    case .controls: session = logged(upTo: 2); debugShowControls = true
    case .end:
      var s = logged(upTo: 11, minutesAgo: 46)
      SessionEngine.askEnd(&s)
      session = s
    case .summary:
      var s = logged(upTo: 11, minutesAgo: 48)
      _ = SessionEngine.end(&s, now: now)
      session = s
    case .hold:
      var s = logged(upTo: 8, minutesAgo: 31)
      SessionEngine.startHold(&s, now: now.addingTimeInterval(-12))
      session = s
    case .superset: session = logged(upTo: 4, minutesAgo: 26)
    case .warmup: session = logged(upTo: 0, minutesAgo: 2)
    case .bodyweight:
      var s = logged(upTo: 8, minutesAgo: 22)
      SessionEngine.select(&s, index: 9)
      session = s
    case .aod: session = logged(upTo: 2)
    case .firstuse: data = WatchData()
    case .loggedout: data = WatchData(); data.meta.wiped = true
    case .mismatch:
      var other = SessionEngine.event(.sessionOpen, started(minutesAgo: 1), log: nil, now: now)
      other.owner = "9@aaaaaaaa"
      _ = try? queue.enqueue(other, ownerName: "Ana", now: now)
      var c2 = copy
      c2.owner = "8@3f2a9c1e"
      data.copy = c2
    case .restday:
      data.copy?.today = try? JSONDecoder().decode(TodayRef.self, from: Data(#"{"dayId":12,"iteration":2}"#.utf8))
      var s = started(minutesAgo: 30)
      for _ in 0..<3 {
        let e = SessionEngine.log(&s, values: SessionEngine.draft(s, at: s.index), now: now, ids: ids.next)
        SessionEngine.skipRest(&s)
        _ = try? queue.enqueue(e, ownerName: copy.ownerName, now: now)
      }
    case .recovered:
      var s = logged(upTo: 3, minutesAgo: 18)
      s.recovered = true
      session = s
    case .hrdenied: demoHRDenied = true
    case .stale: data.copy?.updatedAt = now.addingTimeInterval(-5 * 86400)
    case .pending:
      var s = started(minutesAgo: 30)
      for _ in 0..<3 {
        let e = SessionEngine.log(&s, values: SessionEngine.draft(s, at: s.index), now: now, ids: ids.next)
        SessionEngine.skipRest(&s)
        _ = try? queue.enqueue(e, ownerName: copy.ownerName, now: now)
      }
    case .review: data.meta.review = 1; data.copy?.updatedAt = now.addingTimeInterval(-5 * 86400)
    case .followwait, .followalone, .acompanhar, .followset, .followsummary, .phoneended, .healthfailed: break
    }
    setDemo(data: data, queue: queue, session: session)
    applyFollow(screen, copy: copy, now: now)
  }

  /// The follow screens: a led start waiting (10 s, then 40 s: Treinar só no relógio), Hoje's offer while the phone's
  /// gym mode runs, a followed set, the summary after Encerrar or after the phone's end (saving, no choice) and a
  /// failed Health save.
  private func applyFollow(_ screen: DebugScreen, copy: WatchCopy, now: Date) {
    func ms(_ d: Date) -> Int64 { Int64((d.timeIntervalSince1970 * 1000).rounded()) }
    let live = LinkLive(owner: copy.owner, sessionId: "0190f000-0000-7000-8000-000000000001", routineId: 3, dayId: 11,
                        iteration: 1, setKey: "102:2", draft: LinkValues(reps: 10, weight: 62.5, rir: nil, weightUnit: 1),
                        canLog: true, rest: nil, paused: false, phase: .active, done: ["101:1", "101:2", "102:1"],
                        lastSeq: 0, workoutStart: ms(now.addingTimeInterval(-14 * 60)), sentAt: ms(now),
                        exercise: "Supino reto")
    var f = FollowData()
    switch screen {
    case .followwait: _ = f.ledStart(now: now.addingTimeInterval(-10))
    case .followalone: _ = f.ledStart(now: now.addingTimeInterval(-40))
    case .acompanhar: setDemoFollow(f, contextLive: live); return
    case .phoneended:
      _ = f.ledStart(now: now.addingTimeInterval(-14 * 60))
      _ = f.receive(live, copy: copy, now: now)
      _ = f.end(LinkEnd(sessionId: live.sessionId, save: false, endedAt: now), now: now)  // Sem salvar, with sets
    case .followset, .followsummary, .healthfailed:
      _ = f.ledStart(now: now.addingTimeInterval(-14 * 60))
      _ = f.receive(live, copy: copy, now: now)
      if screen != .followset { _ = try? f.encerrar(now: now, outstanding: []) }
      if screen == .healthfailed { f.saving(); _ = f.saveFailed(denied: false) }
    default: return
    }
    setDemoFollow(f, contextLive: nil)
  }
}

/// Preview host: a fresh model in fixture mode for one screen.
/// DEBUG screenshot board: the four complication families (idle | running | dimmed) rendered with the widget's own
/// `ComplicationView` from the sample snapshot, at the Ultra 49 mm slot sizes. In an app the corner's curved
/// `widgetLabel` and the accessory background do not render: the corner label is drawn flat under the centre here.
/// Launch: `-FreyaFixture copy_basic -FreyaComplications idle|running|dimmed|dimmed-idle`.
struct ComplicationBoard: View {
  let mode: String
  private let L = BundleLocalizer()

  private var entry: ComplicationEntry {
    let copy = AppModel.fixtureCopy() ?? AppModel.fixtureCopy("copy_basic")!
    var snap = ComplicationSnapshot.make(copy: copy, queue: EventQueue(), running: nil)
    if mode == "running" || mode == "dimmed" { snap.session = .init(start: Date().addingTimeInterval(-754), dayName: copy.days[0].name) }
    return ComplicationTimeline.build(snap, now: Date(), tz: .current).entries[0]
  }

  var body: some View {
    let e = entry
    let dim = mode.hasPrefix("dimmed")
    VStack(alignment: .leading, spacing: 8) {
      ComplicationView(entry: e, family: .accessoryRectangular, forceDimmed: dim)
        .frame(width: 186, height: 86).padding(6)
        .background(RoundedRectangle(cornerRadius: 14).strokeBorder(.gray.opacity(0.5)))
      HStack(alignment: .top, spacing: 18) {
        ComplicationView(entry: e, family: .accessoryCircular, forceDimmed: dim).frame(width: 50, height: 50)
        VStack(spacing: 2) {
          ComplicationView(entry: e, family: .accessoryCorner, forceDimmed: dim).frame(width: 44, height: 32)
          Text(verbatim: ComplicationText.cornerLabel(e, dimmed: dim, L).text).font(.footnote)
            .foregroundStyle(Theme.secondary)
        }
      }
      ComplicationView(entry: e, family: .accessoryInline, forceDimmed: dim).font(.footnote).lineLimit(1)
    }
    .opacity(dim ? Theme.dimOpacity : 1)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .padding(.top, 24)
  }
}

struct PreviewScreen: View {
  @StateObject private var model: AppModel
  init(_ screen: DebugScreen, dim: Bool = false) {
    let m = AppModel()
    m.apply(screen)
    m.debugDim = dim
    _model = StateObject(wrappedValue: m)
  }
  var body: some View {
    RootView().environmentObject(model)
  }
}

#Preview("Hoje") { PreviewScreen(.hoje) }
#Preview("Hoje · rotina antiga + revisar") { PreviewScreen(.review) }
#Preview("Hoje · sem FC") { PreviewScreen(.hrdenied) }
#Preview("Dia de descanso + pendentes") { PreviewScreen(.restday) }
#Preview("Primeiro uso") { PreviewScreen(.firstuse) }
#Preview("Depois do logout") { PreviewScreen(.loggedout) }
#Preview("Outra conta") { PreviewScreen(.mismatch) }
#Preview("Série") { PreviewScreen(.set) }
#Preview("Série · pulso abaixado") { PreviewScreen(.aod, dim: true) }
#Preview("Ajustar") { PreviewScreen(.adjust) }
#Preview("Descanso") { PreviewScreen(.rest) }
#Preview("Descanso · pulso abaixado") { PreviewScreen(.aodrest, dim: true) }
#Preview("Descanso acabou") { PreviewScreen(.restdone) }
#Preview("Controles") { PreviewScreen(.controls) }
#Preview("Encerrar agora?") { PreviewScreen(.end) }
#Preview("Resumo") { PreviewScreen(.summary) }
#Preview("Por tempo") { PreviewScreen(.hold) }
#Preview("Peso corporal") { PreviewScreen(.bodyweight) }
#Preview("Superset") { PreviewScreen(.superset) }
#Preview("Aquecimento") { PreviewScreen(.warmup) }
#Preview("Treino retomado") { PreviewScreen(.recovered) }
#endif
