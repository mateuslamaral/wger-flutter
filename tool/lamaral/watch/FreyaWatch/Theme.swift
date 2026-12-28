// Visual tokens from the approved board (Direction A, v2) and the screens critical review: dark, crimson accent,
// 19 pt bold button labels, outlined secondary buttons, ≥ 8 pt between stacked buttons, nothing below .footnote.
import SwiftUI
import os

enum Theme {
  /// Board crimson #C8102E (white label 5.88:1 at 19 pt bold = large text).
  static let crimson = Color(red: 200 / 255, green: 16 / 255, blue: 46 / 255)
  /// Brighter crimson for text/icons on black (#FF3358, destructive label).
  static let crimsonText = Color(red: 1, green: 51 / 255, blue: 88 / 255)
  /// Secondary button fill (#241B1E) and its outline (lighter than #3A2C30, review item 4).
  static let fill = Color(red: 36 / 255, green: 27 / 255, blue: 30 / 255)
  static let outline = Color(red: 112 / 255, green: 96 / 255, blue: 101 / 255)
  /// Secondary text (#C2BDBE).
  static let secondary = Color(red: 194 / 255, green: 189 / 255, blue: 190 / 255)
  static let done = Color(red: 48 / 255, green: 209 / 255, blue: 88 / 255)
  // Rest screens v2 (interaction review §4.4.1)
  static let label = Color(red: 247 / 255, green: 243 / 255, blue: 243 / 255)  // #F7F3F3
  static let secondaryText = Color(red: 188 / 255, green: 179 / 255, blue: 181 / 255)  // #BCB3B5
  static let goText = Color(red: 4 / 255, green: 20 / 255, blue: 10 / 255)  // #04140A on #30D158
  static let aodRing = Color(red: 120 / 255, green: 110 / 255, blue: 112 / 255)  // #786E70
  static let aodTrack = Color(red: 26 / 255, green: 20 / 255, blue: 22 / 255)  // #1A1416
  static let aodText = Color(red: 176 / 255, green: 166 / 255, blue: 168 / 255)  // #B0A6A8
  static let buttonFont = Font.system(size: 19, weight: .bold)
  static let buttonHeight: CGFloat = 46
  static let stackSpacing: CGFloat = 8
  /// Always-On: dimmed text keeps ≥ 60 % of the label colour.
  static let dimOpacity = 0.62
}

/// `go`: the green "Começar série" after a rest (sketch 05).
enum FreyaButtonKind { case primary, secondary, destructive, go }

struct FreyaButtonStyle: ButtonStyle {
  var kind: FreyaButtonKind = .primary
  @Environment(\.isLuminanceReduced) private var dim

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(Theme.buttonFont)
      .lineLimit(1)
      .minimumScaleFactor(0.8)
      .foregroundStyle(kind == .destructive ? Theme.crimsonText : (kind == .go && !dim ? .black : .white))
      .frame(maxWidth: .infinity, minHeight: Theme.buttonHeight)
      .background {
        Capsule().fill(dim ? .black : (kind == .primary ? Theme.crimson : (kind == .go ? Theme.done : Theme.fill)))
      }
      .overlay {
        if (kind != .primary && kind != .go) || dim { Capsule().strokeBorder(Theme.outline, lineWidth: 1.5) }
      }
      .opacity(configuration.isPressed ? 0.7 : (dim ? Theme.dimOpacity : 1))
      .contentShape(Capsule())
  }
}

extension View {
  func freyaButton(_ kind: FreyaButtonKind = .primary) -> some View { buttonStyle(FreyaButtonStyle(kind: kind)) }
}

/// Bundle-backed Localizer for FreyaWatchCore (compiled Localizable.xcstrings, incl. plural variants).
struct BundleLocalizer: Localizer {
  let lang: Lang = (Bundle.main.preferredLocalizations.first ?? "pt").hasPrefix("en") ? .en : .pt
  func format(_ key: String, _ args: [CVarArg]) -> String {
    let pattern = Bundle.main.localizedString(forKey: key, value: key, table: nil)
    return args.isEmpty ? pattern : String(format: pattern, locale: Locale.current, arguments: args)
  }
}

/// Logging rule (PROTOCOL §7, W-F9): ids, kinds, counts and fixed codes only, never names/reps/weights.
enum Log {
  static let logger = Logger(subsystem: "org.lamaral.wger.watchkitapp", category: "freya")
  static func code(_ code: StaticString) { logger.info("\(code.description, privacy: .public)") }
  static func count(_ code: StaticString, _ n: Int) { logger.info("\(code.description, privacy: .public) n=\(n, privacy: .public)") }
  static func error(_ code: StaticString) { logger.error("\(code.description, privacy: .public)") }
}
