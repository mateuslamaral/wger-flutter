// Sessão (plan §2.1.2; board 2, 4–6, 9–14, 17): vertical paged TabView with the Controls page first, one page per
// set; the rest page replaces the set it leads to; timed sets run a hold timer. Always-On (`isLuminanceReduced`):
// timer, `Série n de N` and HR only — no weight, no exercise or routine names; static rest ring.
import SwiftUI
import WatchKit

struct SessionView: View {
  @EnvironmentObject private var m: AppModel
  @State private var selection = 0

  var body: some View {
    if let s = m.shown {
      TabView(selection: $selection) {
        ControlsPage().tag(-1)
        ForEach(s.pages.indices, id: \.self) { i in
          SessionPage(index: i).tag(i)
        }
      }
      .tabViewStyle(.verticalPage)
      .onAppear { selection = m.debugShowControls ? -1 : s.index }
      .onChange(of: m.shown?.index) { _, new in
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
    if let s = m.shown {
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
    if let s = m.shown {
      ScrollView {
        VStack(spacing: Theme.stackSpacing) {
          SessionHeaderRow(s: s)
          Button { m.togglePause() } label: {
            s.isPaused
              ? Label(m.L.t("Retomar"), systemImage: "play.fill")
              : Label(m.L.t("Pausar"), systemImage: "pause.fill")
          }
          .freyaButton(.secondary)
          Button { m.lock() } label: { Label(m.L.t("Bloquear"), systemImage: "drop.fill") }
            .freyaButton(.secondary)
          // Design review fix 1: last, outline only (no primary style on a destructive action); it only asks.
          Button { m.askEnd() } label: { Label(m.L.t("Encerrar"), systemImage: "xmark") }
            .freyaButton(.destructive)
        }
      }
      .freyaMargins()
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
        // Diamonds as on the iPhone (E): small green done, larger crimson now, outline to do.
        case .done: Image(systemName: "diamond.fill").foregroundStyle(Theme.done).font(.footnote)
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

/// `2/4` with the set marks as ONE accessibility element (`Série 2 de 4, 1 concluída`); more than 5 sets: one mark (E).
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
        SetDots(dots: WatchLook.marks(dots))
        Text(WatchLook.count(pos.n, of: pos.of)).font(.body)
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
    if let s = m.shown {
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
              Text(m.L.t("Meta %@", SetFormat.planned(p, s.units, m.L)))
                .font(.footnote)
                .foregroundStyle(Theme.secondary)
            }
          }
          // Follow mode hides Registrar while the phone shows no set (FOLLOW-PLAN: no set key, no log button).
          if m.canLog { VStack(spacing: Theme.stackSpacing) {
            if timed && !dim {
              Button { m.select(index); m.startHold() } label: { IconLabel(systemImage: "play.fill", spoken: m.L.t("Começar")) }
                .freyaButton()
            } else {
              Button { m.select(index); m.log(draft) } label: { IconLabel(systemImage: "checkmark", spoken: m.L.t("Registrar")) }
                .freyaButton(dim ? .secondary : .primary)
                .opacity(dim ? Theme.dimOpacity : 1)
            }
            if !dim {
              Button { m.adjustingIndex = index } label: { Label(m.L.t("Ajustar"), systemImage: "slider.horizontal.3") }
                .freyaButton(.secondary)
            }
          }
          .padding(.top, 4) } else {
            Text(m.L.t("Treino no iPhone")).font(.footnote).foregroundStyle(Theme.secondary).padding(.top, 4)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .freyaMargins()
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
          Button { menu = true } label: { Image(systemName: "ellipsis").foregroundStyle(.white) }
            .tint(Theme.fill)
            .accessibilityLabel(m.L.t("Mais opções"))
        }
      }
      .confirmationDialog(p.exerciseName, isPresented: $menu) {
        Button(m.L.t("Pular exercício"), role: .destructive) { m.select(index); m.skipExercise() }
        // Design review fix 0: ending early without scrolling up to Controles; opens `Encerrar o treino?`.
        Button(m.L.t("Encerrar treino")) { m.askEnd() }
        Button(m.L.t("Voltar"), role: .cancel) {}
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
  @State private var menu = false

  // health runbooks/freya-phone-watch-interaction-REVIEW.md §4.4.1 (sketches v2 04, 05, 06). Ultra 49 mm: a 120 pt
  // ring (≈ 58 % of the width on every size), DESCANSO / countdown / série n de N inside it; the next exercise below
  // (2 lines, then "…"); one 36 pt button row. Always On: thin grey ring, the same three lines, nothing below (W-D
  // rule). Rest over: green ring, check, "Descanso terminado", `▶ Começar série n`; wrist down: label TERMINADO.
  // Inside the ring a line is dropped rather than shrunk when the text size leaves no room.
  private static let screen = WKInterfaceDevice.current().screenBounds.size
  private static let ring = (screen.width * 0.585).rounded()
  /// Small watches (40/41 mm): the next exercise gets one line, so the buttons stay on screen.
  private static let nameLines = screen.height < 220 ? 1 : 2
  @ScaledMetric(relativeTo: .footnote) private var labelSize: CGFloat = 13
  @ScaledMetric(relativeTo: .title) private var countdownSize: CGFloat = 40
  @ScaledMetric(relativeTo: .footnote) private var setSize: CGFloat = 14
  @ScaledMetric(relativeTo: .footnote) private var nameSize: CGFloat = 13
  @ScaledMetric(relativeTo: .headline) private var titleSize: CGFloat = 16

  var body: some View {
    if let s = m.shown {
      let next = s.pages[rest.nextIndex]
      let pos = SessionEngine.position(s, rest.nextIndex)
      let setLine = pos.map { WatchLook.count($0.n, of: $0.of) } ?? m.L.t("aquecimento")
      TimelineView(.periodic(from: m.now, by: 1)) { ctx in
        let now = m.demo ? m.now : ctx.date
        let remaining = max(0, rest.endsAt.timeIntervalSince(now))
        let over = remaining <= 0
        ScrollView {
          VStack(spacing: 2) {
            ring(over: over, remaining: remaining, now: now, setLine: setLine)
              .frame(width: Self.ring, height: Self.ring)
              .frame(maxWidth: .infinity)
            if !dim {
              Text(next.exerciseName)
                .font(.system(size: nameSize, weight: .semibold))
                .foregroundStyle(Theme.label)
                .multilineTextAlignment(.center)
                .lineLimit(Self.nameLines)
                .truncationMode(.tail)
                .frame(maxWidth: 159)
                .accessibilityLabel(m.L.t("A seguir: %@", next.exerciseName))
              buttons(over: over, pos: pos)
            }
          }
          .frame(maxWidth: .infinity)
          // Up into the empty part of the band below the clock, so the buttons need no scrolling.
          .padding(.top, -10)
        }
        .freyaMargins()
        // §4.4.1: the elapsed time sits at the top left in the system band, so the ring and buttons keep their room.
        // Total minutes (`63:00`), redrawn by this view's 1 s tick: with ⋯ at the right, an hour field would push the
        // system clock out of the band on 40 mm.
        .toolbar {
          ToolbarItem(placement: .topBarLeading) {
            let e = SessionEngine.elapsed(s, now: now)
            // Always On redraws this tick about once a minute: whole minutes there, so no frozen seconds.
            Text(dim ? m.L.t("%lld min", Int(e / 60)) : SetFormat.minutesClock(e))
              .font(.system(size: 14, weight: .semibold))
              .monospacedDigit()
              .foregroundStyle(Theme.secondaryText)
              .accessibilityLabel(m.L.t("%lld minutos", Int(e / 60)))
          }
          // Design review fix 0: the same ⋯ as a set page, so the workout can end from the rest. Not in Always On
          // (a tap wakes the screen first): there it would push the system clock out of the band on 40 mm.
          if !dim {
            ToolbarItem(placement: .topBarTrailing) {
              Button { menu = true } label: { Image(systemName: "ellipsis").foregroundStyle(.white) }
                .tint(Theme.fill)
                .accessibilityLabel(m.L.t("Mais opções"))
            }
          }
        }
      }
      // Outside the 1 s TimelineView, so the dialog isn't rebuilt every tick.
      .confirmationDialog(next.exerciseName, isPresented: $menu) {
        Button(m.L.t("Encerrar treino")) { m.askEnd() }
        Button(m.L.t("Voltar"), role: .cancel) {}
      }
    }
  }

  @ViewBuilder
  private func ring(over: Bool, remaining: TimeInterval, now: Date, setLine: String) -> some View {
    let stroke: CGFloat = dim ? 3 : 8
    let color: Color = over ? Theme.done : (dim ? Theme.aodRing : Theme.crimsonText)
    ZStack {
      Circle().inset(by: stroke / 2).stroke(dim ? Theme.aodTrack : Theme.fill, lineWidth: stroke)
      Circle()
        .inset(by: stroke / 2)
        .trim(from: 0, to: over ? 1 : CGFloat(remaining / Double(max(1, rest.total))))
        .stroke(color, style: StrokeStyle(lineWidth: stroke, lineCap: .round))
        .rotationEffect(.degrees(-90))
        .shadow(color: dim ? .clear : color.opacity(0.55), radius: 5)
      if over && !dim {
        VStack(spacing: 4) {
          Image(systemName: "checkmark")
            .font(.system(size: 24, weight: .heavy))
            .foregroundStyle(Theme.done)
            .accessibilityHidden(true)
          // One word per line, never broken inside a word; with no room the check alone says it.
          ViewThatFits(in: .horizontal) {
            overTitle
            EmptyView()
          }
        }
        .frame(maxWidth: Self.ring - 24)
        // Read even when the title didn't fit and only the (hidden) check shows.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(m.L.t("Descanso terminado"))
      } else {
        // Drop a line rather than shrink it (§4.4.1): all three, then label + countdown, then the countdown alone.
        ViewThatFits {
          inner(over: over, remaining: remaining, now: now, label: true, set: setLine)
          inner(over: over, remaining: remaining, now: now, label: true, set: nil)
          inner(over: over, remaining: remaining, now: now, label: false, set: nil)
        }
        // The room inside the ring's band (inner radius = ring/2 - 8), not its bounding square.
        .frame(width: Self.ring * 0.74, height: Self.ring * 0.7)
        .accessibilityElement(children: .combine)
      }
    }
  }

  /// "Descanso" / "terminado": the first word on its own line (sketch 05), each line whole.
  private var overTitle: some View {
    let title = m.L.t("Descanso terminado")
    let parts = title.split(separator: " ", maxSplits: 1).map(String.init)
    return VStack(spacing: 0) {
      ForEach(parts, id: \.self) { Text($0).lineLimit(1).fixedSize() }
    }
    .font(.system(size: min(titleSize, Self.ring * 0.14), weight: .bold))
    .foregroundStyle(Theme.label)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(title)
  }

  /// `série 2 de 3` for VoiceOver where the ring shows `2/3`.
  private var setSpoken: String? {
    guard let s = m.shown else { return nil }
    return SessionEngine.position(s, rest.nextIndex).map { m.L.t("série %lld de %lld", $0.n, $0.of) }
  }

  private func inner(over: Bool, remaining: TimeInterval, now: Date, label: Bool, set: String?) -> some View {
    VStack(spacing: 0) {
      if label {
        Text(over ? m.L.t("TERMINADO") : m.L.t("DESCANSO"))
          .font(.system(size: labelSize, weight: .heavy))
          .tracking(1)
          .foregroundStyle(dim ? Theme.aodText : (over ? Theme.done : Theme.crimsonText))
          .lineLimit(1)
      }
      Group {
        if over || m.demo {
          Text(SessionHeader.clock(remaining.rounded(.up)))
        } else {
          Text(timerInterval: now...rest.endsAt, countsDown: true)
        }
      }
      // Larger text grows it up to what the ring holds (a third of its width), never over the ring.
      .font(.system(size: min(countdownSize, Self.ring * 0.33), weight: dim ? .semibold : .heavy, design: .rounded))
      .monospacedDigit()
      .foregroundStyle(dim ? Theme.aodText : Theme.label)
      .lineLimit(1)
      .fixedSize()
      if let set {
        Text(set)
          .font(.system(size: setSize, weight: .semibold))
          .foregroundStyle(dim ? Theme.aodText : Theme.secondaryText)
          .lineLimit(1)
          .accessibilityLabel(setSpoken ?? set)
      }
    }
    .fixedSize()
  }

  @ViewBuilder
  private func buttons(over: Bool, pos: (n: Int, of: Int)?) -> some View {
    if over {
      Button { m.skipRest() } label: { IconLabel(systemImage: "play.fill", spoken: m.L.t("Começar")) }
        .buttonStyle(RestButtonStyle(kind: .go))
    } else {
      HStack(spacing: 6) {
        Button { m.addRest() } label: { Text(m.L.t("+30 s")) }
          .buttonStyle(RestButtonStyle(kind: .secondary))
          .frame(width: 53)
        Button { m.skipRest() } label: { IconLabel(systemImage: "forward.fill", spoken: m.L.t("Pular")) }
          .buttonStyle(RestButtonStyle(kind: .primary))
      }
    }
  }
}

/// The rest screens' 36 pt buttons (§4.4.1): the iPhone's shape and colors (design review A), 16 pt bold; no glow and
/// no taller button here, or a long name would push them off a 42 mm screen. `go` = green with dark text.
struct RestButtonStyle: ButtonStyle {
  var kind: FreyaButtonKind

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 16, weight: .bold))
      .lineLimit(1)
      .minimumScaleFactor(0.8)
      .labelStyle(.titleAndIcon)
      .foregroundStyle(FreyaButtonBackground.foreground(kind, dim: false))
      .frame(maxWidth: .infinity, minHeight: 36)
      .background { FreyaButtonBackground(kind: kind, dim: false, glow: false) }
      .opacity(configuration.isPressed ? 0.7 : 1)
      .contentShape(RoundedRectangle(cornerRadius: Theme.buttonRadius, style: .continuous))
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
    if let s = m.shown {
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
        Button { m.finishHold() } label: { IconLabel(systemImage: "stop.fill", spoken: m.L.t("Parar")) }
          .freyaButton()
          .padding(.top, 4)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      }
      .freyaMargins()
      .task(id: hold.start) {
        guard let target, !m.demo else { return }
        let wait = hold.start.addingTimeInterval(target).timeIntervalSinceNow
        if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
        guard !Task.isCancelled, m.shown?.hold == hold else { return }
        m.finishHold(at: hold.start.addingTimeInterval(target))
      }
    }
  }
}
