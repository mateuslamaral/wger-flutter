/// Freya whole-workout Live Activity views (plan §8). Extension only. Weight (`detail` / `nextDetail`) is read
/// ONLY by FreyaExpandedBottom — the expanded Dynamic Island (decision E2; checks/live_activity.sh S-4). Every
/// string is built in Dart (PT-BR / EN); Swift adds only SF Symbol names and "2/4"-style integer pairs.
@available(iOS 16.2, *)
struct FreyaWorkoutWidget: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: FreyaWorkoutAttributes.self) { context in
      FreyaLockRoot(context: context)
        .activityBackgroundTint(Color.black.opacity(0.85))
        .activitySystemActionForegroundColor(.white)
        .widgetURL(freyaDeepLink(context.attributes))
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.leading) { FreyaPhaseIcon(context: context, size: 44) }
        DynamicIslandExpandedRegion(.trailing) {
          FreyaTimer(context: context).font(.title2.monospacedDigit()).frame(maxWidth: 96)
        }
        DynamicIslandExpandedRegion(.center) {
          Text(FreyaText.headline(context)).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
        }
        DynamicIslandExpandedRegion(.bottom) { FreyaExpandedBottom(context: context) }
      } compactLeading: {
        FreyaPhaseIcon(context: context, size: 22)
      } compactTrailing: {
        FreyaCompactTrailing(context: context).frame(maxWidth: 52)
      } minimal: {
        FreyaMinimal(context: context)
      }
      .keylineTint(.red)
      .widgetURL(freyaDeepLink(context.attributes))
    }
    .freyaSmallFamilyIfAvailable()
  }
}

@available(iOS 16.2, *)
extension WidgetConfiguration {
  /// Smart Stack / Watch `.small` (iOS 18+) behind an availability gate (SE-0360), so the extension keeps 16.2.
  @MainActor func freyaSmallFamilyIfAvailable() -> some WidgetConfiguration {
    if #available(iOS 18.0, *) {
      return self.supplementalActivityFamilies([.small])
    } else {
      return self
    }
  }
}

@available(iOS 16.2, *)
func freyaDeepLink(_ a: FreyaWorkoutAttributes) -> URL? {
  guard let link = a.deepLink else { return nil }
  return URL(string: link)
}

/// Freya crimson, rest-over orange, finished green.
@available(iOS 16.2, *)
enum FreyaColors {
  static let accent = Color(red: 0.86, green: 0.08, blue: 0.24)
  static let over = Color.orange
  static let done = Color.green
}

/// Maps `isStale` onto the view phase and picks the lock-safe lines. Never reads `detail` / `nextDetail`.
@available(iOS 16.2, *)
enum FreyaText {
  typealias Context = ActivityViewContext<FreyaWorkoutAttributes>

  /// resting + stale (the rest end passed while the app was asleep) → restOver.
  static func effectivePhase(_ c: Context) -> FreyaWorkoutPhase {
    c.state.phase == .resting && c.isStale ? .restOver : c.state.phase
  }

  /// The stale footer ("Sem atualização há 45 min") for phases whose staleDate is a "no news" date.
  static func showsStaleFooter(_ c: Context) -> Bool {
    guard c.isStale else { return false }
    switch c.state.phase {
    case .working, .general, .restOver, .countUp: return true
    case .resting, .finished: return false
    }
  }

  static func headline(_ c: Context) -> String {
    switch effectivePhase(c) {
    case .restOver: return c.state.restOverText
    default: return c.state.title
    }
  }

  /// Second line: the set, the next set, or the progress.
  static func line1(_ c: Context) -> String {
    let s = c.state
    switch effectivePhase(c) {
    case .working: return s.setLine
    case .resting, .countUp: return s.nextLine ?? ""
    case .restOver: return s.phase == .restOver ? (s.title == s.restOverText ? "" : s.title) : (s.nextTitle ?? "")
    case .general, .finished: return s.progressText
    }
  }

  /// Third line (rest over only): the next set's "Série 3 de 4 · 10 rep.".
  static func line2(_ c: Context) -> String? {
    let s = c.state
    guard effectivePhase(c) == .restOver else { return nil }
    let line = s.phase == .restOver ? s.setLine : (s.nextSetLine ?? "")
    return line.isEmpty ? nil : line
  }

  /// "2/4" (set of the exercise), else "7/18" (sets of the workout).
  static func shortCount(_ c: Context) -> String {
    let s = c.state
    if effectivePhase(c) != .finished, let n = s.setNo, let t = s.setCount { return "\(n)/\(t)" }
    return "\(s.doneSets)/\(s.totalSets)"
  }
}

@available(iOS 16.2, *)
struct FreyaLockRoot: View {
  let context: ActivityViewContext<FreyaWorkoutAttributes>

  var body: some View {
    if #available(iOS 18.0, *) {
      FreyaFamilyRouter(context: context)
    } else {
      FreyaLockView(context: context)
    }
  }
}

@available(iOS 18.0, *)
struct FreyaFamilyRouter: View {
  let context: ActivityViewContext<FreyaWorkoutAttributes>
  @Environment(\.activityFamily) private var family

  var body: some View {
    if family == .small {
      FreyaSmallView(context: context)
    } else {
      FreyaLockView(context: context)
    }
  }
}

/// Lock Screen, StandBy, banner (≤ 160 pt). No weight.
@available(iOS 16.2, *)
struct FreyaLockView: View {
  let context: ActivityViewContext<FreyaWorkoutAttributes>

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .top, spacing: 12) {
        FreyaPhaseIcon(context: context, size: 40)
        VStack(alignment: .leading, spacing: 2) {
          HStack(alignment: .firstTextBaseline) {
            Text(FreyaText.headline(context)).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 8)
            FreyaTimer(context: context).font(.title3.monospacedDigit()).multilineTextAlignment(.trailing)
              .frame(maxWidth: 110, alignment: .trailing)
          }
          let l1 = FreyaText.line1(context)
          if !l1.isEmpty {
            Text(l1).font(.subheadline).lineLimit(1).minimumScaleFactor(0.8)
          }
          if let l2 = FreyaText.line2(context) {
            Text(l2).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
          }
        }
      }
      if FreyaText.showsStaleFooter(context) {
        FreyaStaleFooter(context: context)
      } else {
        HStack(spacing: 8) {
          FreyaProgressBar(context: context)
          Text(context.state.progressText).font(.caption).lineLimit(1).minimumScaleFactor(0.8)
          if FreyaText.effectivePhase(context) == .resting {
            Image(systemName: "stopwatch").font(.caption2)
            Text(context.state.workoutStart, style: .timer).font(.caption.monospacedDigit())
              .frame(maxWidth: 56, alignment: .trailing)
          }
        }
      }
    }
    .foregroundStyle(.white)
    .padding()
  }
}

/// Watch Smart Stack / CarPlay `.small` (iOS 18+): two to three lines, no weight.
@available(iOS 18.0, *)
struct FreyaSmallView: View {
  let context: ActivityViewContext<FreyaWorkoutAttributes>

  var body: some View {
    let phase = FreyaText.effectivePhase(context)
    VStack(alignment: .leading, spacing: 2) {
      HStack(spacing: 6) {
        FreyaPhaseIcon(context: context, size: 20)
        if phase == .restOver {
          Text(context.state.restOverText).font(.caption).lineLimit(1).minimumScaleFactor(0.8)
        } else if phase == .working {
          Text(FreyaText.shortCount(context)).font(.headline.monospacedDigit())
        } else {
          FreyaTimer(context: context).font(.headline.monospacedDigit())
        }
      }
      switch phase {
      case .resting, .countUp:
        Text(context.state.nextLine ?? context.state.progressText)
          .font(.caption).lineLimit(1).minimumScaleFactor(0.8)
        if let set = context.state.nextSetLine {
          Text(set).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
      case .restOver:
        Text(FreyaText.line1(context)).font(.caption).lineLimit(1).minimumScaleFactor(0.8)
        HStack {
          Text(FreyaText.line2(context) ?? "").font(.caption2).lineLimit(1)
          FreyaTimer(context: context).font(.caption2.monospacedDigit())
        }
      case .working:
        Text(context.state.title).font(.caption).lineLimit(1).minimumScaleFactor(0.8)
        Text(context.state.setLine).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
      case .general, .finished:
        Text(context.state.title).font(.caption).lineLimit(1).minimumScaleFactor(0.8)
        Text(context.state.progressText).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
      }
    }
  }
}

@available(iOS 16.2, *)
struct FreyaPhaseIcon: View {
  let context: ActivityViewContext<FreyaWorkoutAttributes>
  let size: CGFloat
  @Environment(\.isLuminanceReduced) private var reduced

  var body: some View {
    let s = context.state
    switch FreyaText.effectivePhase(context) {
    case .resting:
      if let start = s.restStart, let end = s.restEnd, start <= end {
        ProgressView(timerInterval: start...end, countsDown: true) {
          EmptyView()
        } currentValueLabel: {
          EmptyView()
        }
        .progressViewStyle(.circular)
        .tint(reduced ? .secondary : FreyaColors.accent)
        .frame(width: size, height: size)
      } else {
        symbol("timer", .white)
      }
    case .countUp: symbol("timer", .white)
    case .restOver: symbol("dumbbell.fill", FreyaColors.over)
    case .finished: symbol("checkmark.circle.fill", FreyaColors.done)
    case .working, .general: symbol("dumbbell.fill", .white)
    }
  }

  private func symbol(_ name: String, _ color: Color) -> some View {
    Image(systemName: name)
      .font(.system(size: size * 0.55, weight: .semibold))
      .foregroundStyle(reduced ? Color.secondary : color)
      .frame(width: size, height: size)
  }
}

/// System-driven timers (they keep running while the app is suspended).
@available(iOS 16.2, *)
struct FreyaTimer: View {
  let context: ActivityViewContext<FreyaWorkoutAttributes>

  var body: some View {
    let s = context.state
    switch FreyaText.effectivePhase(context) {
    case .resting:
      if let start = s.restStart, let end = s.restEnd, start <= end {
        Text(timerInterval: start...end, countsDown: true)
      }
    case .countUp:
      if let start = s.restStart {
        HStack(spacing: 0) {
          Text("+")
          Text(start, style: .timer)
        }
      }
    case .restOver:
      if let end = s.restEnd {
        HStack(spacing: 0) {
          Text("+")
          Text(end, style: .timer)
        }
        .foregroundStyle(FreyaColors.over)
      }
    case .working, .general:
      Text(s.workoutStart, style: .timer)
    case .finished:
      EmptyView()
    }
  }
}

@available(iOS 16.2, *)
struct FreyaCompactTrailing: View {
  let context: ActivityViewContext<FreyaWorkoutAttributes>

  var body: some View {
    switch FreyaText.effectivePhase(context) {
    case .resting, .countUp, .restOver:
      FreyaTimer(context: context).monospacedDigit()
    case .working, .general, .finished:
      Text(FreyaText.shortCount(context)).monospacedDigit()
    }
  }
}

@available(iOS 16.2, *)
struct FreyaMinimal: View {
  let context: ActivityViewContext<FreyaWorkoutAttributes>

  var body: some View {
    FreyaPhaseIcon(context: context, size: 22)
  }
}

/// THE ONLY reader of `detail` / `nextDetail` (weight). Shown in the expanded Dynamic Island, which needs an
/// unlocked phone (decision E2).
@available(iOS 16.2, *)
struct FreyaExpandedBottom: View {
  let context: ActivityViewContext<FreyaWorkoutAttributes>

  var body: some View {
    let s = context.state
    let phase = FreyaText.effectivePhase(context)
    let weightLine: String? = {
      switch phase {
      case .working: return s.detail
      case .restOver: return s.phase == .restOver ? s.detail : s.nextDetail
      case .resting, .countUp: return s.nextDetail
      case .general, .finished: return nil
      }
    }()
    VStack(alignment: .leading, spacing: 4) {
      let l1 = FreyaText.line1(context)
      if !l1.isEmpty {
        Text(l1).font(.subheadline).lineLimit(1).minimumScaleFactor(0.8)
      }
      if let l2 = FreyaText.line2(context) {
        Text(l2).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
      }
      HStack {
        if let w = weightLine, !w.isEmpty {
          // privacySensitive: redacted wherever the system hides sensitive content (e.g. iPhone Mirroring's menu
          // bar activity while the iPhone is locked); the backstop to "expanded only" (decision E2)
          Text(w).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8).privacySensitive()
        }
        Spacer(minLength: 8)
        Text(s.progressText).font(.caption).foregroundStyle(.secondary).lineLimit(1)
      }
      FreyaProgressBar(context: context)
    }
  }
}

@available(iOS 16.2, *)
struct FreyaProgressBar: View {
  let context: ActivityViewContext<FreyaWorkoutAttributes>
  @Environment(\.isLuminanceReduced) private var reduced

  var body: some View {
    let s = context.state
    ProgressView(value: Double(min(s.doneSets, max(s.totalSets, 1))), total: Double(max(s.totalSets, 1)))
      .progressViewStyle(.linear)
      .tint(reduced ? .secondary : (s.phase == .finished ? FreyaColors.done : FreyaColors.accent))
  }
}

@available(iOS 16.2, *)
struct FreyaStaleFooter: View {
  let context: ActivityViewContext<FreyaWorkoutAttributes>

  var body: some View {
    HStack(spacing: 6) {
      Image(systemName: "clock.badge.exclamationmark").font(.caption2)
      Text(context.state.staleText).font(.caption).lineLimit(1).minimumScaleFactor(0.8)
    }
    .foregroundStyle(.secondary)
  }
}

#if DEBUG
  @available(iOS 17.0, *)
  extension FreyaWorkoutAttributes {
    /// Fake data only ("Supino reto", 60 kg), never real logs.
    static var preview: FreyaWorkoutAttributes {
      FreyaWorkoutAttributes(
        FreyaWorkoutStatic(
          routineId: 12, dayId: 34, iteration: 2, sessionKey: "r12:d34:i2",
          deepLink: "wger://freya/gym/12/34/2"))
    }
  }

  @available(iOS 17.0, *)
  extension FreyaWorkoutContentState {
    static func preview(_ phase: FreyaWorkoutPhase) -> FreyaWorkoutContentState {
      let now = Date()
      let resting = phase == .resting || phase == .countUp || phase == .restOver
      return FreyaWorkoutContentState(
        v: 1, phase: phase,
        title: phase == .finished
          ? "Treino concluído"
          : (phase == .general ? "Treino em andamento" : (resting && phase != .restOver ? "Descanso" : "Supino reto")),
        setLine: phase == .general ? "7/18 séries" : "Série 3 de 4 · 10 rep.", setNo: 3, setCount: 4,
        detail: "10 × 60 kg", nextTitle: resting ? "Supino reto" : nil,
        nextSetLine: resting ? "Série 3 de 4 · 10 rep." : nil,
        nextLine: resting ? "A seguir: Supino reto · Série 3 de 4 · 10 rep." : nil,
        nextDetail: resting ? "10 × 60 kg" : nil,
        restStart: resting ? now.addingTimeInterval(-30) : nil,
        restEnd: phase == .resting ? now.addingTimeInterval(60) : (phase == .restOver ? now.addingTimeInterval(-42) : nil),
        workoutStart: now.addingTimeInterval(-24 * 60), doneSets: phase == .finished ? 18 : 7, totalSets: 18,
        progressText: phase == .finished ? "18/18 séries · 52 min" : "7/18 séries", restLabel: "Descanso",
        restOverText: "O descanso acabou", staleText: "Sem atualização há 45 min")
    }
  }

  @available(iOS 17.0, *)
  #Preview("Lock", as: .content, using: FreyaWorkoutAttributes.preview) {
    FreyaWorkoutWidget()
  } contentStates: {
    FreyaWorkoutContentState.preview(.general)
    FreyaWorkoutContentState.preview(.working)
    FreyaWorkoutContentState.preview(.resting)
    FreyaWorkoutContentState.preview(.countUp)
    FreyaWorkoutContentState.preview(.restOver)
    FreyaWorkoutContentState.preview(.finished)
  }

  @available(iOS 17.0, *)
  #Preview("Compact", as: .dynamicIsland(.compact), using: FreyaWorkoutAttributes.preview) {
    FreyaWorkoutWidget()
  } contentStates: {
    FreyaWorkoutContentState.preview(.working)
    FreyaWorkoutContentState.preview(.resting)
    FreyaWorkoutContentState.preview(.restOver)
  }

  @available(iOS 17.0, *)
  #Preview("Expanded", as: .dynamicIsland(.expanded), using: FreyaWorkoutAttributes.preview) {
    FreyaWorkoutWidget()
  } contentStates: {
    FreyaWorkoutContentState.preview(.working)
    FreyaWorkoutContentState.preview(.resting)
  }

  @available(iOS 17.0, *)
  #Preview("Minimal", as: .dynamicIsland(.minimal), using: FreyaWorkoutAttributes.preview) {
    FreyaWorkoutWidget()
  } contentStates: {
    FreyaWorkoutContentState.preview(.resting)
    FreyaWorkoutContentState.preview(.finished)
  }
#endif
