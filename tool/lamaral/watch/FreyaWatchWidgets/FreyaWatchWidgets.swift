// Freya complications (plan v5 §2.2, security review W-F6): kind `FreyaWatchToday`, four accessory families.
// Reads ONLY the weight-free snapshot in the watch App Group (strict decode); the timeline and texts come from
// FreyaWatchCore (host-tested). Reloaded by the app at foreground and at session start/end; a 7-midnight timeline
// rolls the day over without the phone. Tap opens the app (no in-widget buttons).
import SwiftUI
import WidgetKit

@main
struct FreyaWatchWidgets: WidgetBundle {
  var body: some Widget { FreyaTodayWidget() }
}

struct FreyaEntry: TimelineEntry {
  let date: Date
  let entry: ComplicationEntry
  /// Previews / DEBUG board only: render the dimmed layout without Always-On.
  var forceDimmed = false
  var relevance: TimelineEntryRelevance? {
    entry.relevance.map { TimelineEntryRelevance(score: $0.score, duration: $0.duration) }
  }
}

struct FreyaTodayProvider: TimelineProvider {
  /// Gallery placeholder: sample count, no names (the system may show it anywhere).
  func placeholder(in context: Context) -> FreyaEntry {
    FreyaEntry(date: .now, entry: ComplicationEntry(date: .now, kind: .idle, isRest: true, week: Week(done: 2, target: 4)))
  }

  func getSnapshot(in context: Context, completion: @escaping (FreyaEntry) -> Void) {
    if context.isPreview { completion(placeholder(in: context)); return }
    completion(timeline(now: .now).entries.first ?? placeholder(in: context))
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<FreyaEntry>) -> Void) {
    let t = timeline(now: .now)
    completion(Timeline(entries: t.entries, policy: .after(t.reloadAfter)))
  }

  private func timeline(now: Date) -> (entries: [FreyaEntry], reloadAfter: Date) {
    let built = ComplicationTimeline.build(Self.loadSnapshot(), now: now, tz: .current)
    return (built.entries.map { FreyaEntry(date: $0.date, entry: $0) }, built.reloadAfter)
  }

  static func loadSnapshot() -> ComplicationSnapshot? {
    guard let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: ComplicationSnapshot.appGroup)
    else { return nil }
    let url = dir.appendingPathComponent("freya_watch", isDirectory: true).appendingPathComponent(ComplicationSnapshot.fileName)
    guard let data = try? Data(contentsOf: url) else { return nil }
    guard let snap = ComplicationSnapshot.decode(data) else { Log.error("widget.snapshot.invalid"); return nil }
    return snap
  }
}

struct FreyaTodayWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: ComplicationTimeline.kind, provider: FreyaTodayProvider()) { e in
      FreyaWidgetEntryView(entry: e)
    }
    .configurationDisplayName(LocalizedStringResource("Treino de hoje"))
    .description(LocalizedStringResource("Treino de hoje e treinos da semana"))
    .supportedFamilies([.accessoryRectangular, .accessoryCircular, .accessoryCorner, .accessoryInline])
  }
}

struct FreyaWidgetEntryView: View {
  let entry: FreyaEntry
  @Environment(\.widgetFamily) private var family
  var body: some View {
    ComplicationView(entry: entry.entry, family: family, forceDimmed: entry.forceDimmed)
  }
}

// MARK: - Previews: every family × idle / running / dimmed (+ rest day, no snapshot). Tinted: Xcode's face picker.

#if DEBUG
enum PreviewEntries {
  static let week = Week(done: 2, target: 4)
  static let idle = FreyaEntry(date: .now, entry: ComplicationEntry(date: .now, kind: .idle, dayName: "Treino A", week: week))
  static let rest = FreyaEntry(date: .now, entry: ComplicationEntry(date: .now, kind: .idle, isRest: true, week: week))
  static let running = FreyaEntry(date: .now, entry: ComplicationEntry(
    date: .now, kind: .running, dayName: "Treino A", week: week, start: .now.addingTimeInterval(-754)))
  static let idleDim = FreyaEntry(date: .now, entry: idle.entry, forceDimmed: true)
  static let runningDim = FreyaEntry(date: .now, entry: running.entry, forceDimmed: true)
  static let empty = FreyaEntry(date: .now, entry: ComplicationEntry(date: .now, kind: .empty))
}

#Preview("Retangular", as: .accessoryRectangular) { FreyaTodayWidget() } timeline: {
  PreviewEntries.idle; PreviewEntries.running; PreviewEntries.idleDim; PreviewEntries.runningDim
  PreviewEntries.rest; PreviewEntries.empty
}
#Preview("Circular", as: .accessoryCircular) { FreyaTodayWidget() } timeline: {
  PreviewEntries.idle; PreviewEntries.running; PreviewEntries.idleDim; PreviewEntries.runningDim
  PreviewEntries.rest; PreviewEntries.empty
}
#Preview("Canto", as: .accessoryCorner) { FreyaTodayWidget() } timeline: {
  PreviewEntries.idle; PreviewEntries.running; PreviewEntries.idleDim; PreviewEntries.runningDim
  PreviewEntries.rest; PreviewEntries.empty
}
#Preview("Em linha", as: .accessoryInline) { FreyaTodayWidget() } timeline: {
  PreviewEntries.idle; PreviewEntries.running; PreviewEntries.idleDim; PreviewEntries.runningDim
  PreviewEntries.rest; PreviewEntries.empty
}
#endif
