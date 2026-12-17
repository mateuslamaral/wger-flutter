// Complication views (shared by the widget extension and, for the DEBUG screenshot board, the app).
// Dimmed = Always-On (`isLuminanceReduced`) or locked (`redactionReasons` has `.privacy`): `Treino · 2/4` + timer
// only. Every text with a day name is `.privacySensitive()`. Ring/gauge are `widgetAccentable` for tinted faces.
import SwiftUI
import WidgetKit

struct ComplicationView: View {
  let entry: ComplicationEntry
  let family: WidgetFamily
  var forceDimmed = false
  @Environment(\.isLuminanceReduced) private var luminanceReduced
  @Environment(\.redactionReasons) private var redaction
  private let L = BundleLocalizer()

  private var dimmed: Bool { forceDimmed || luminanceReduced || redaction.contains(.privacy) }
  private var running: Date? { entry.kind == .running ? entry.start : nil }

  var body: some View {
    content.containerBackground(for: .widget) { Theme.fill }
  }

  @ViewBuilder private var content: some View {
    switch family {
    case .accessoryRectangular: rectangular
    case .accessoryCircular: circular
    case .accessoryCorner: corner
    default: inline
    }
  }

  private var rectangular: some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(Array(ComplicationText.rectangular(entry, dimmed: dimmed, L).enumerated()), id: \.offset) { i, line in
        lineText(line)
          .font(i == 0 ? .headline : .body)
          .foregroundStyle(i == 0 && !dimmed ? Theme.crimsonText : .primary)
          .widgetAccentable(i == 0)
          .lineLimit(1)
      }
      if let start = running {
        Text(start, style: .timer).font(.body.monospacedDigit()).lineLimit(1)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  @ViewBuilder private var circular: some View {
    if let start = running {
      ZStack {
        AccessoryWidgetBackground()
        Text(start, style: .timer)
          .font(.system(size: 13, weight: .semibold).monospacedDigit())
          .multilineTextAlignment(.center)
          .minimumScaleFactor(0.6)
          .padding(4)
      }
    } else {
      Gauge(value: ComplicationText.fraction(entry.week)) {
        Image(systemName: "dumbbell.fill")
      } currentValueLabel: {
        Text(ComplicationText.count(entry.week)).monospacedDigit()
      }
      .gaugeStyle(.accessoryCircularCapacity)
      .tint(Theme.crimsonText)
      .widgetAccentable()
    }
  }

  private var corner: some View {
    Group {
      if let start = running {
        Text(start, style: .timer).font(.system(size: 14, weight: .semibold).monospacedDigit())
          .multilineTextAlignment(.center)
      } else {
        Text(ComplicationText.count(entry.week)).font(.system(size: 20, weight: .semibold).monospacedDigit())
          .widgetAccentable()
      }
    }
    .widgetCurvesContent()
    .widgetLabel { lineText(ComplicationText.cornerLabel(entry, dimmed: dimmed, L)) }
  }

  @ViewBuilder private var inline: some View {
    let line = ComplicationText.inline(entry, dimmed: dimmed, L)
    if let start = running {
      Text("\(line.text) · \(Text(start, style: .timer))").privacySensitive(line.sensitive)
    } else {
      lineText(line)
    }
  }

  private func lineText(_ line: ComplicationLine) -> some View {
    Text(verbatim: line.text).privacySensitive(line.sensitive)
  }
}
