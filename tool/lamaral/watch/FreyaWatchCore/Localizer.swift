// Localisation seam for FreyaWatchCore. The app uses the compiled Localizable.xcstrings through the bundle
// (BundleLocalizer in the app target); the host tests read the same Localizable.xcstrings file with
// XCStringsLocalizer, so the tested texts are the shipped texts. Keys are the PT-BR source strings.
import Foundation

public enum Lang: String, Codable { case pt, en }

public protocol Localizer {
  var lang: Lang { get }
  /// Look up `key` and format it with `args` (`%lld` for Int, `%@` for String). Plural variants pick the form
  /// from the first Int argument.
  func format(_ key: String, _ args: [CVarArg]) -> String
}

public extension Localizer {
  func t(_ key: String, _ args: CVarArg...) -> String { format(key, args) }
  func num(_ x: Double) -> String { NumberText.format(x, lang) }
}

public enum NumberText {
  /// Up to 2 decimals, trailing zeros dropped, decimal comma in PT (`62,5`), point in EN. Whole numbers go through
  /// Int64 (`Int` is 32 bits on arm64_32 Watches); one too large for it, or not finite, is printed without a trap.
  public static func format(_ x: Double, _ lang: Lang) -> String {
    let r = (x * 100).rounded() / 100
    var s: String
    if r == r.rounded(), abs(r) < 1e15 { s = String(Int64(r)) } else {
      s = String(format: "%.2f", r)
      while s.hasSuffix("0") { s.removeLast() }
      if s.hasSuffix(".") { s.removeLast() }
    }
    if s == "-0" { s = "0" }
    return lang == .pt ? s.replacingOccurrences(of: ".", with: ",") : s
  }
}

public enum Plural {
  /// CLDR cardinal "one": pt(-BR) i = 0..1; en n = 1.
  public static func isOne(_ n: Int, _ lang: Lang) -> Bool { lang == .pt ? (n == 0 || n == 1) : n == 1 }
}

/// Reads an Xcode String Catalog (`.xcstrings`, JSON). Source language strings without a localization use the key.
public struct XCStringsLocalizer: Localizer {
  public let lang: Lang
  private let strings: [String: Any]
  private let sourceLanguage: String

  public init(data: Data, lang: Lang) throws {
    guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
          let strings = root["strings"] as? [String: Any] else { throw FreyaParseError.notJSON }
    self.strings = strings
    self.sourceLanguage = root["sourceLanguage"] as? String ?? "pt-BR"
    self.lang = lang
  }

  public var keys: [String] { Array(strings.keys) }

  private var locCode: String { lang == .pt ? "pt-BR" : "en" }

  /// The raw (unformatted) value for `key`, honouring plural variants for `count`.
  public func raw(_ key: String, count: Int?) -> String? {
    guard let entry = strings[key] as? [String: Any] else { return nil }
    let locs = entry["localizations"] as? [String: Any] ?? [:]
    guard let loc = locs[locCode] as? [String: Any] else { return locCode == sourceLanguage ? key : nil }
    if let unit = loc["stringUnit"] as? [String: Any], let v = unit["value"] as? String { return v }
    if let vars = loc["variations"] as? [String: Any], let plural = vars["plural"] as? [String: Any] {
      let form = (count.map { Plural.isOne($0, lang) } ?? false) ? "one" : "other"
      let pick = (plural[form] ?? plural["other"]) as? [String: Any]
      return (pick?["stringUnit"] as? [String: Any])?["value"] as? String
    }
    return nil
  }

  public func format(_ key: String, _ args: [CVarArg]) -> String {
    let count = args.first.flatMap { $0 as? Int }
    let pattern = raw(key, count: count) ?? key
    return args.isEmpty ? pattern : String(format: pattern, arguments: args)
  }
}
