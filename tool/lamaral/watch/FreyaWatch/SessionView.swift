// Sessão (plan §2.1.2; board 2, 4–6, 9–14, 17): vertical paged TabView with the Controls page first, one page per
// set; the rest page replaces the set it leads to; timed sets run a hold timer. Always-On (`isLuminanceReduced`):
// timer, `Série n de N` and HR only — no weight, no exercise or routine names; static rest ring.
import SwiftUI

struct SessionView: View {
  @EnvironmentObject private var m: AppModel
  @State private var selection = 0

  var body: some View {
    if let s = m.session {
      TabView(selection: $selection) {
        ControlsPage().tag(-1)
        ForEach(s.pages.indices, id: \.self) { i in
          SessionPage(index: i).tag(i)
        }
      }
      .tabViewStyle(.verticalPage)
      .onAppear { selection = m.debugShowControls ? -1 : s.index }
      .onChange(of: m.session?.index) { _, new in
        if let new, selection != new { selection = new }
      }
      .onChange(of: selection) { _, new in
        if new >= 0 { m.select(new) }
      }
    }
  }
}

/// Session header helpers: elapsed clock (pauses excluded) and the header row.
@MainActor
struct SessionHeader {
  static func elapsedText(_ m: AppModel, _ s: SessionState) -> Text {
    let e = SessionEngine.elapsed(s, now: m.now)
    if s.isPaused || s.phase == .ended || m.demo { return Text(clock(e)) }
    return Text(timerInterval: m.now.addingTimeInterval(-e)...Date.distantFuture, countsDown: false)
  }

  /// VoiceOver: `128 batimentos por minuto, 12 minutos` (no symbol names read out).
  static func accessibility(_ m: AppModel, _ s: SessionState, elapsed: Bool) -> String {
    let hr = m.heartRate.map { m.L.t("%lld batimentos por minuto", Int($0.rounded())) }
      ?? m.L.t("Frequência cardíaca indisponível")
    guard elapsed else { return hr }
    return "\(hr), \(m.L.t("%lld minutos", Int(SessionEngine.elapsed(s, now: m.now) / 60)))"
  }

  static func clock(_ t: TimeInterval) -> String {
    let s = Int(t)
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
  }
}

/// `♥ 128 bpm · 12:04` as the first content row (not the navigation title, which runs under the ⋯ button):
/// crimson SF Symbol heart, `— bpm` without a sample; one VoiceOver element.
struct SessionHeaderRow: View {
  @EnvironmentObject private var m: AppModel
  let s: SessionState
  var elapsed = true
  var body: some View {
    HStack(spacing: 4) {
      Image(systemName: "heart.fill").foregroundStyle(Theme.crimsonText)
      Text(m.heartRate.map { m.L.t("%lld bpm", Int($0.rounded())) } ?? m.L.t("— bpm"))
      if elapsed {
        Text("·")
        SessionHeader.elapsedText(m, s)
      }
    }
    .font(.footnote.weight(.semibold))
    .monospacedDigit()
    .lineLimit(1)
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(SessionHeader.accessibility(m, s, elapsed: elapsed))
  }
}

struct SessionPage: View {
  @EnvironmentObject private var m: AppModel
  let index: Int

  var body: some View {
    if let s = m.session {
      if let r = s.rest, r.nextIndex == index {
        RestView(rest: r)
      } else if let h = s.hold, h.key == s.pages[index].key {
        HoldView(index: index, hold: h)
      } else {
        SetPageView(index: index)
      }
    }
  }
}

// MARK: - Controls

struct ControlsPage: View {
  @EnvironmentObject private var m: AppModel
  var body: some View {
    if let s = m.session {
      ScrollView {
        VStack(spacing: Theme.stackSpacing) {
          SessionHeaderRow(s: s)
          Button { m.askEnd() } label: { Label(m.L.t("Encerrar"), systemImage: "xmark") }
            .freyaButton()
          Button { m.togglePause() } label: {
            s.isPaused
              ? Label(m.L.t("Retomar"), systemImage: "play.fill")
              : Label(m.L.t("Pausar"), systemImage: "pause.fill")
          }
          .freyaButton(.secondary)
          Button { m.lock() } label: { Label(m.L.t("Bloquear"), systemImage: "drop.fill") }
            .freyaButton(.secondary)
        }
      }
    }
  }
}

// MARK: - Set page

struct SetDots: View {
  let dots: [DotState]
  var body: some View {
    HStack(spacing: 3) {
      ForEach(dots.indices, id: \.self) { i in
        switch dots[i] {
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.done).font(.footnote)
        case .current: Image(systemName: "diamond.fill").foregroundStyle(Theme.crimsonText).font(.body)
        case .todo: Image(systemName: "diamond").foregroundStyle(Theme.secondary).font(.footnote)
        }
      }
    }
  }
}

struct Tag: View {
  let text: String
  let icon: String
  var body: some View {
    Label(text, systemImage: icon)
      .font(.footnote.weight(.semibold))
      .padding(.horizontal, 8)
      .padding(.vertical, 2)
      .background(Capsule().fill(Theme.fill))
      .overlay(Capsule().strokeBorder(Theme.crimson.opacity(0.7), lineWidth: 1))
      .foregroundStyle(.white)
  }
}

/// `Série 2 de 4` with the shape dots as ONE accessibility element (`Série 2 de 4, 1 concluída`).
struct SetCounter: View {
  @EnvironmentObject private var m: AppModel
  let s: SessionState
  let index: Int
  var body: some View {
    if let pos = SessionEngine.position(s, index) {
      let dots = SessionEngine.dots(s, index)
      let done = dots.filter { $0 == .done }.count
      let label = m.L.t("Série %lld de %lld", pos.n, pos.of)
      HStack(spacing: 6) {
        SetDots(dots: dots)
        Text(label).font(.body)
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("\(label), \(m.L.t("%lld concluída(s)", done))")
    } else {
      Text(m.L.t("Não conta nas séries")).font(.footnote).foregroundStyle(Theme.secondary)
    }
  }
}

struct BigSet: View {
  let display: SetDisplay
  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 3) {
      Text(display.main)
        .font(.system(size: 40, weight: .bold, design: .rounded))
        .lineLimit(1)
        .minimumScaleFactor(0.45)
      if let u = display.unit, !u.isEmpty {
        Text(u).font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
      }
    }
    .accessibilityElement(children: .combine)
  }
}

struct SetPageView: View {
  @EnvironmentObject private var m: AppModel
  @Environment(\.isLuminanceReduced) private var systemDim
  private var dim: Bool { systemDim || m.debugDim }
  let index: Int
  @State private var menu = false

  var body: some View {
    if let s = m.session {
      let p = s.pages[index]
      let draft = SessionEngine.draft(s, at: index)
      let isPlan = SessionEngine.draftIsPlan(s, at: index)
      let timed = SessionEngine.isTimed(s, at: index)
      ScrollView {
        VStack(alignment: .leading, spacing: 4) {
          SessionHeaderRow(s: s, elapsed: !dim)
          if s.recovered && index == s.index { Tag(text: m.L.t("Treino retomado"), icon: "arrow.counterclockwise") }
          if !dim {
            if p.isWarmup { Tag(text: m.L.t("Aquecimento"), icon: "flame.fill") }
            if let ss = SessionEngine.supersetPosition(s, index) {
              Tag(text: m.L.t("Superset · %lld de %lld", ss.k, ss.of), icon: "link")
            }
            Text(p.exerciseName)
              .font(.title3.bold())
              .lineLimit(2)
              .minimumScaleFactor(0.8)
          }
          SetCounter(s: s, index: index)
          if dim {
            SessionHeader.elapsedText(m, s)
              .font(.system(size: 40, weight: .bold, design: .rounded))
              .foregroundStyle(.white.opacity(Theme.dimOpacity))
            Text(m.L.t("Tempo de treino")).font(.footnote).foregroundStyle(Theme.secondary.opacity(Theme.dimOpacity))
          } else {
            BigSet(display: SetFormat.display(draft, p, s.units, m.L, showRange: isPlan))
            let detail = [SetFormat.display(draft, p, s.units, m.L, showRange: isPlan).caption, SetFormat.target(p, m.L)]
              .compactMap { $0 }.filter { !$0.isEmpty }
            if !detail.isEmpty {
              Text(detail.joined(separator: " · ")).font(.footnote).foregroundStyle(Theme.secondary)
            }
            if let next = SessionEngine.nextInRound(s, index) {
              Text(m.L.t("Depois: %@", next.exerciseName)).font(.footnote).foregroundStyle(Theme.secondary)
            }
            if !isPlan {
              Text(m.L.t("Previsto: %@", SetFormat.planned(p, s.units, m.L)))
                .font(.footnote)
                .foregroundStyle(Theme.secondary)
            }
          }
          VStack(spacing: Theme.stackSpacing) {
            if timed && !dim {
              Button { m.select(index); m.startHold() } label: { Label(m.L.t("Iniciar"), systemImage: "timer") }
                .freyaButton()
            } else {
              Button { m.select(index); m.log(draft) } label: { Label(m.L.t("Registrar"), systemImage: "checkmark") }
                .freyaButton(dim ? .secondary : .primary)
                .opacity(dim ? Theme.dimOpacity : 1)
            }
            if !dim {
              Button { m.adjustingIndex = index } label: { Label(m.L.t("Ajustar"), systemImage: "slider.horizontal.3") }
                .freyaButton(.secondary)
            }
          }
          .padding(.top, 4)
        }
      }
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
          Button { menu = true } label: { Image(systemName: "ellipsis").foregroundStyle(.white) }
            .tint(Theme.fill)
            .accessibilityLabel(m.L.t("Mais opções"))
        }
      }
      .confirmationDialog(p.exerciseName, isPresented: $menu) {
        Button(m.L.t("Pular exercício"), role: .destructive) { m.select(index); m.skipExercise() }
        Button(m.L.t("Cancelar"), role: .cancel) {}
      }
      .navigationDestination(isPresented: Binding(get: { m.adjustingIndex == index },
                                                  set: { if !$0 { m.adjustingIndex = nil } })) {
        AdjustView(index: index)
      }
    }
  }
}

// MARK: - Rest

struct RestView: View {
  @EnvironmentObject private var m: AppModel
  @Environment(\.isLuminanceReduced) private var systemDim
  private var dim: Bool { systemDim || m.debugDim }
  let rest: RestState

  var body: some View {
    if let s = m.session {
      let next = s.pages[rest.nextIndex]
      let pos = SessionEngine.position(s, rest.nextIndex)
      let setLine = pos.map { m.L.t("Série %lld de %lld", $0.n, $0.of) } ?? m.L.t("Aquecimento")
      TimelineView(.periodic(from: m.now, by: 1)) { ctx in
        let now = m.demo ? m.now : ctx.date
        let remaining = max(0, rest.endsAt.timeIntervalSince(now))
        let over = remaining <= 0
        ScrollView {
        VStack(spacing: 3) {
          ZStack {
            Circle().stroke(Theme.fill, lineWidth: 7)
            Circle()
              .trim(from: 0, to: dim || over ? 1 : CGFloat(remaining / Double(max(1, rest.total))))
              .stroke(dim ? Theme.outline : Theme.crimson, style: StrokeStyle(lineWidth: 7, lineCap: .round))
              .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
              Group {
                if over || m.demo {
                  Text(SessionHeader.clock(remaining.rounded(.up)))
                } else {
                  Text(timerInterval: now...rest.endsAt, countsDown: true)
                }
              }
              .font(.system(size: 26, weight: .bold, design: .rounded))
              .monospacedDigit()
              .multilineTextAlignment(.center)
              Text(m.L.t("de %@", SessionHeader.clock(TimeInterval(rest.total))))
                .font(.footnote)
                .foregroundStyle(Theme.secondary)
            }
          }
          .frame(width: 74, height: 74)
          .accessibilityElement(children: .combine)
          if dim {
            Text(m.L.t("Próxima: %@", setLine))
              .font(.footnote)
              .foregroundStyle(Theme.secondary.opacity(Theme.dimOpacity))
          } else {
            Text(m.L.t("Próxima: %@", next.exerciseName)).font(.footnote.bold()).lineLimit(1)
            if over {
              Text("\(setLine) · \(SetFormat.values(SessionEngine.draft(s, at: rest.nextIndex), next, s.units, m.L))")
                .font(.footnote).foregroundStyle(Theme.secondary).lineLimit(1).minimumScaleFactor(0.8)
            } else {
              Text(setLine).font(.footnote).foregroundStyle(Theme.secondary)
              if let last = s.logs[rest.lastKey], let lp = s.pages.first(where: { $0.key == rest.lastKey }) {
                Text(m.L.t("Última: %@", SetFormat.values(SetValues(reps: last.repetitions, weight: last.weight), lp, s.units, m.L)))
                  .font(.footnote).foregroundStyle(Theme.secondary).lineLimit(1).minimumScaleFactor(0.8)
              }
            }
            if over {
              Button { m.skipRest() } label: { Text(m.L.t("Próxima série")) }
                .freyaButton()
                .padding(.top, 2)
            } else {
              HStack(spacing: Theme.stackSpacing) {
                Button { m.addRest() } label: { Text(m.L.t("+30 s")) }.freyaButton(.secondary)
                Button { m.skipRest() } label: { Text(m.L.t("Pular")) }.freyaButton()
              }
              .padding(.top, 2)
            }
          }
        }
        .frame(maxWidth: .infinity)
        }
        .navigationTitle(over ? m.L.t("Descanso acabou") : m.L.t("Descanso"))
      }
    }
  }
}

// MARK: - Hold timer (Seconds / Minutes sets)

struct HoldView: View {
  @EnvironmentObject private var m: AppModel
  @Environment(\.isLuminanceReduced) private var systemDim
  private var dim: Bool { systemDim || m.debugDim }
  let index: Int
  let hold: HoldState

  var body: some View {
    if let s = m.session {
      let p = s.pages[index]
      let target = SessionEngine.holdTarget(s, at: index)
      ScrollView {
      VStack(alignment: .leading, spacing: 4) {
        SessionHeaderRow(s: s, elapsed: !dim)
        if !dim { Text(p.exerciseName).font(.title3.bold()).lineLimit(1) }
        SetCounter(s: s, index: index)
        Group {
          if m.demo {
            Text(SessionHeader.clock(m.now.timeIntervalSince(hold.start)))
          } else {
            Text(timerInterval: hold.start...Date.distantFuture, countsDown: false)
          }
        }
        .font(.system(size: 40, weight: .bold, design: .rounded))
        .monospacedDigit()
        if let target {
          Text(m.L.t("de %@", SessionHeader.clock(target))).font(.footnote).foregroundStyle(Theme.secondary)
        }
        Button { m.finishHold() } label: { Label(m.L.t("Parar"), systemImage: "stop.fill") }
          .freyaButton()
          .padding(.top, 4)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      }
      .task(id: hold.start) {
        guard let target, !m.demo else { return }
        let wait = hold.start.addingTimeInterval(target).timeIntervalSinceNow
        if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
        guard !Task.isCancelled, m.session?.hold == hold else { return }
        m.finishHold(at: hold.start.addingTimeInterval(target))
      }
    }
  }
}
