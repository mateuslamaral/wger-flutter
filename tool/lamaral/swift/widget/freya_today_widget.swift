/// Freya widget: timeline provider, views and the widget itself (plan §4.2, §6.3, §8). Extension only. iOS 17+
/// (AppIntentConfiguration, containerBackground); FreyaTodayWidgets.all is the single availability gate, listed in
/// FreyaWidgets.all by a tagged line. Privacy: day name, exercises and weight are .privacySensitive(); when the
/// system removes the container background (StandBy and similar) the day name, the exercise list and the weight are
/// hidden outright (FreyaTodayLogic.visibility). No force unwraps on data: a crash here would also take down the rest Live Activity.
import AppIntents

struct FreyaTodayEntry: TimelineEntry {
  let date: Date
  let model: FreyaTodayModel
}

/// Placeholder / gallery / preview data: never the person's own.
enum FreyaTodayFixture {
  static func snapshot(
    now: Date, kind: String = "train", daysState: String = "hydrated", fetchedDaysAgo: Int = 0,
    weight: Bool = false
  ) -> FreyaWidgetSnapshot {
    let cal = FreyaTodayLogic.calendar(zone: nil)
    let today = FreyaTodayLogic.dayKey(now, calendar: cal)
    let monday = FreyaTodayLogic.dayKey(FreyaTodayLogic.weekStart(of: now, calendar: cal), calendar: cal)
    let next = FreyaTodayLogic.dayKey(
      cal.date(byAdding: .day, value: 7, to: FreyaTodayLogic.weekStart(of: now, calendar: cal)) ?? now,
      calendar: cal)
    let fetched = Int(now.timeIntervalSince1970) - fetchedDaysAgo * 86_400
    return FreyaWidgetSnapshot(
      v: FreyaWidgetShared.version, writtenAt: Int(now.timeIntervalSince1970), owner: "00000000", zone: "",
      locale: "pt", routineStatus: "active",
      routine: .init(id: 1, name: "Programa", start: "2000-01-01", end: "2999-12-31"),
      daysState: daysState, daysFetchedAt: daysState == "hydrated" ? fetched : nil,
      days: daysState == "hydrated"
        ? [
          .init(
            date: today, kind: kind, dayId: 1, name: kind == "train" ? "Treino A" : "Descanso",
            exercises: kind == "train" ? ["Supino reto", "Agachamento livre", "Remada curvada"] : [], more: 0)
        ] : [],
      week: .init(
        start: monday, sessionDates: [monday], targets: [.init(start: monday, m: 4), .init(start: next, m: 4)]),
      weight: weight ? .init(value: 82.4, unit: "kg", date: today) : nil)
  }
}

@available(iOS 17.0, *)
struct FreyaTodayIntentProvider: AppIntentTimelineProvider {
  static func load() -> FreyaWidgetSnapshot? {
    guard let url = FreyaWidgetShared.fileURL else { return nil }
    return FreyaTodayLogic.decode(try? Data(contentsOf: url))
  }

  func placeholder(in context: Context) -> FreyaTodayEntry {
    let now = Date()
    return FreyaTodayEntry(
      date: now, model: FreyaTodayLogic.model(FreyaTodayFixture.snapshot(now: now), at: now, showWeight: false))
  }

  /// The gallery shows the real file if there is one, else the fixture.
  func snapshot(for configuration: FreyaTodayIntent, in context: Context) async -> FreyaTodayEntry {
    let now = Date()
    let s = Self.load() ?? FreyaTodayFixture.snapshot(now: now)
    return FreyaTodayEntry(
      date: now, model: FreyaTodayLogic.model(s, at: now, showWeight: configuration.showWeight))
  }

  /// One entry now and one per owner-zone midnight for 7 days; re-read the file after the last one.
  func timeline(for configuration: FreyaTodayIntent, in context: Context) async -> Timeline<FreyaTodayEntry> {
    let s = Self.load()
    let cal = FreyaTodayLogic.calendar(zone: s?.zone)
    let entries = FreyaTodayLogic.entryDates(now: Date(), calendar: cal).map {
      FreyaTodayEntry(date: $0, model: FreyaTodayLogic.model(s, at: $0, showWeight: configuration.showWeight))
    }
    return Timeline(entries: entries, policy: .atEnd)
  }
}

/// M dots, N of them filled (at most 7).
struct FreyaWeekDots: View {
  let done: Int
  let target: Int

  var body: some View {
    HStack(spacing: 2) {
      ForEach(0..<min(max(target, 0), 7), id: \.self) { i in
        Circle()
          .fill(i < done ? Color.accentColor : Color.secondary.opacity(0.35))
          .frame(width: 6, height: 6)
      }
    }
    .accessibilityHidden(true)
  }
}

/// The week line: dots + "2/4 treinos (esta semana)". Not privacy-sensitive (a count, kept when redacted).
struct FreyaWeekRow: View {
  let model: FreyaTodayModel
  let small: Bool

  var body: some View {
    HStack(spacing: 4) {
      if let t = model.weekTarget, t > 0 { FreyaWeekDots(done: model.weekDone, target: t) }
      Text(model.strings.week(done: model.weekDone, target: model.weekTarget, small: small))
        .font(.caption2)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
  }
}

/// The weight block, only rendered when this widget's "Mostrar peso" is on.
struct FreyaWeightBlock: View {
  let model: FreyaTodayModel
  let compact: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 1) {
      if !compact {
        Text(model.strings.weightTitle).font(.caption2.bold()).foregroundStyle(.secondary)
      }
      if let w = model.weight {
        HStack(spacing: 3) {
          if compact { Image(systemName: "scalemass").font(.caption) }
          Text(model.strings.weight(w)).font(.headline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
        }
        .privacySensitive()
        if let age = model.weightAge {
          Text(age).font(.caption2).foregroundStyle(.secondary).lineLimit(1).privacySensitive()
        }
      } else if model.weightMissing {
        Text(model.strings.weightOpen).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
      }
    }
  }
}

/// Day name + exercises (train), or the state's fixed text; plus the "Atualizado há N dias" hint.
struct FreyaTodayBody: View {
  let model: FreyaTodayModel
  let maxExercises: Int
  /// False where the container background is removed (StandBy): exercises are hidden outright.
  let showDetails: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      if model.state == .train {
        if showDetails, maxExercises > 0 {
          let shown = Array(model.exercises.prefix(maxExercises))
          let extra = model.exercises.count - shown.count + model.more
          VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(shown.enumerated()), id: \.offset) { i, name in
              HStack(spacing: 4) {
                Text(name).lineLimit(1)
                if i == shown.count - 1, extra > 0 {
                  Spacer(minLength: 0)
                  Text(model.strings.more(extra)).foregroundStyle(.secondary)
                }
              }
            }
          }
          .font(.caption)
          .privacySensitive()
        }
      } else if let text = model.body {
        Text(text).font(.subheadline).lineLimit(3).minimumScaleFactor(0.8)
      }
      if let hint = model.hintDays {
        Text(model.strings.updated(days: hint)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
      }
    }
  }
}

struct FreyaTodayDayName: View {
  let model: FreyaTodayModel
  let visible: Bool

  var body: some View {
    if visible, let name = model.dayName {
      Text(name).font(.headline).lineLimit(1).minimumScaleFactor(0.8).privacySensitive()
    }
  }
}

struct FreyaOptionalLink<Content: View>: View {
  let url: URL?
  @ViewBuilder let content: () -> Content

  var body: some View {
    if let url { Link(destination: url, label: content) } else { content() }
  }
}

@available(iOS 17.0, *)
struct FreyaTodaySmallView: View {
  @Environment(\.showsWidgetContainerBackground) private var showsBackground
  let model: FreyaTodayModel

  var body: some View {
    let vis = FreyaTodayLogic.visibility(model, showsBackground: showsBackground)
    VStack(alignment: .leading, spacing: 3) {
      Text(model.header).font(.caption2.bold()).foregroundStyle(.secondary).lineLimit(1)
      FreyaTodayDayName(model: model, visible: vis.dayName)
      FreyaTodayBody(model: model, maxExercises: model.showWeight ? 0 : 4, showDetails: vis.exercises)
      if vis.weight { FreyaWeightBlock(model: model, compact: true) }
      Spacer(minLength: 0)
      FreyaWeekRow(model: model, small: true)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    // Small widgets ignore Link: one URL for the whole widget (none → the system just opens the app).
    .widgetURL(FreyaTodayLogic.routineURL(model.routineId))
  }
}

@available(iOS 17.0, *)
struct FreyaTodayMediumView: View {
  @Environment(\.showsWidgetContainerBackground) private var showsBackground
  let model: FreyaTodayModel

  var body: some View {
    let vis = FreyaTodayLogic.visibility(model, showsBackground: showsBackground)
    HStack(alignment: .top, spacing: 10) {
      VStack(alignment: .leading, spacing: 3) {
        FreyaOptionalLink(url: FreyaTodayLogic.routineURL(model.routineId)) {
          VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
              Text(model.header).font(.caption2.bold()).foregroundStyle(.secondary).lineLimit(1)
                .layoutPriority(1)
              if vis.dayName, let name = model.dayName {
                Text("· \(name)").font(.caption2.bold()).lineLimit(1).privacySensitive()
              }
            }
            FreyaTodayBody(model: model, maxExercises: 5, showDetails: vis.exercises)
          }
          .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        Spacer(minLength: 0)
        Link(destination: FreyaTodayLogic.weekURL) { FreyaWeekRow(model: model, small: false) }
      }
      if vis.weight {
        Divider()
        Link(destination: FreyaTodayLogic.weightURL) {
          FreyaWeightBlock(model: model, compact: false).frame(width: 92, alignment: .topLeading)
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}

@available(iOS 17.0, *)
struct FreyaTodayView: View {
  @Environment(\.widgetFamily) private var family
  let model: FreyaTodayModel

  var body: some View {
    switch family {
    case .systemMedium: FreyaTodayMediumView(model: model)
    default: FreyaTodaySmallView(model: model)
    }
  }
}

@available(iOS 17.0, *)
struct FreyaTodayWidget: Widget {
  var body: some WidgetConfiguration {
    AppIntentConfiguration(
      kind: FreyaWidgetShared.kind, intent: FreyaTodayIntent.self, provider: FreyaTodayIntentProvider()
    ) { entry in
      FreyaTodayView(model: entry.model).containerBackground(.background, for: .widget)
    }
    .configurationDisplayName("Freya")
    .description("Treino de hoje e treinos da semana.")
    .supportedFamilies([.systemSmall, .systemMedium])
    .disfavoredLocations([.iPhoneWidgetsOnMac], for: [.systemSmall, .systemMedium])
  }
}

/// The single iOS 17 gate (plan §6.1): on iOS 16.x the bundle simply has no Freya widget.
enum FreyaTodayWidgets {
  @MainActor @WidgetBundleBuilder
  static var all: some Widget {
    if #available(iOS 17.0, *) { FreyaTodayWidget() }
  }
}

#if DEBUG
  @available(iOS 17.0, *)
  enum FreyaTodayPreview {
    static func entry(_ s: FreyaWidgetSnapshot?, showWeight: Bool = false) -> FreyaTodayEntry {
      let now = Date()
      return FreyaTodayEntry(date: now, model: FreyaTodayLogic.model(s, at: now, showWeight: showWeight))
    }

    static let now = Date()
  }

  @available(iOS 17.0, *)
  #Preview("Small", as: .systemSmall) {
    FreyaTodayWidget()
  } timeline: {
    FreyaTodayPreview.entry(FreyaTodayFixture.snapshot(now: FreyaTodayPreview.now))
    FreyaTodayPreview.entry(FreyaTodayFixture.snapshot(now: FreyaTodayPreview.now, kind: "rest"))
    FreyaTodayPreview.entry(FreyaTodayFixture.snapshot(now: FreyaTodayPreview.now, daysState: "pending"))
    FreyaTodayPreview.entry(FreyaTodayFixture.snapshot(now: FreyaTodayPreview.now, fetchedDaysAgo: 8))
    FreyaTodayPreview.entry(FreyaTodayFixture.snapshot(now: FreyaTodayPreview.now, weight: true), showWeight: true)
    FreyaTodayPreview.entry(nil)
  }

  @available(iOS 17.0, *)
  #Preview("Medium", as: .systemMedium) {
    FreyaTodayWidget()
  } timeline: {
    FreyaTodayPreview.entry(FreyaTodayFixture.snapshot(now: FreyaTodayPreview.now))
    FreyaTodayPreview.entry(FreyaTodayFixture.snapshot(now: FreyaTodayPreview.now, weight: true), showWeight: true)
    FreyaTodayPreview.entry(FreyaTodayFixture.snapshot(now: FreyaTodayPreview.now, fetchedDaysAgo: 3))
  }
#endif
