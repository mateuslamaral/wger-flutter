// Set types (plan §2.1.6, W-D15): unit kinds, set texts, Ajustar fields and Digital Crown bounds/steps.
import Foundation

public enum RepsKind: String, Codable, Equatable {
  case reps, failure, maxReps, seconds, minutes, meters, kilometers, miles, other
  public var isCount: Bool { self == .reps || self == .failure || self == .maxReps || self == .other }
  public var isTime: Bool { self == .seconds || self == .minutes }
  public var isDistance: Bool { self == .meters || self == .kilometers || self == .miles }
  /// Short unit symbol after a number (not localised).
  public var symbol: String? {
    switch self {
    case .seconds: return "s"
    case .minutes: return "min"
    case .meters: return "m"
    case .kilometers: return "km"
    case .miles: return "mi"
    default: return nil
    }
  }
}

public enum WeightKind: String, Codable, Equatable {
  case kg, lb, bodyweight, plates, kmh, mph, other
  public var isSpeed: Bool { self == .kmh || self == .mph }
}

public struct UnitPair: Equatable {
  public var reps: RepsKind
  public var repsName: String
  public var weight: WeightKind
  public var weightName: String
  public init(reps: RepsKind, repsName: String = "", weight: WeightKind, weightName: String = "") {
    self.reps = reps; self.repsName = repsName; self.weight = weight; self.weightName = weightName
  }
}

public extension Units {
  /// Unit kinds by id from the copy's unit list; an unknown id or type renders as `other` with its name.
  func pair(repsUnitId: Int, weightUnitId: Int) -> UnitPair {
    let r = reps.first { $0.id == repsUnitId }
    let w = weight.first { $0.id == weightUnitId }
    return UnitPair(reps: r.flatMap { RepsKind(rawValue: $0.type) } ?? .other, repsName: r?.name ?? "",
                    weight: w.flatMap { WeightKind(rawValue: $0.type) } ?? .other, weightName: w?.name ?? "")
  }
  func pair(for page: Page) -> UnitPair { pair(repsUnitId: page.repsUnitId, weightUnitId: page.weightUnitId) }
}

/// Values of one set as logged or being adjusted (reps in the reps unit, weight in the weight unit).
public struct SetValues: Codable, Equatable {
  public var reps: Double?
  public var weight: Double?
  public var rir: Double?
  public init(reps: Double? = nil, weight: Double? = nil, rir: Double? = nil) {
    self.reps = reps; self.weight = weight; self.rir = rir
  }
}

/// A set split for the big set-page display: `main` large, `unit` small after it, `caption` one line under it.
public struct SetDisplay: Equatable {
  public var main: String
  public var unit: String?
  public var caption: String?
}

public enum SetFormat {
  /// Elapsed time as total minutes and seconds (`63:00`, never `1:03:00`): the rest page's header shares the top band
  /// with the ⋯ button, and on 40 mm an hour field leaves no room for the system clock.
  /// Int64, as `Int` is 32 bits on arm64_32 Watches; capped at about a century, so no value traps.
  public static func minutesClock(_ t: TimeInterval) -> String {
    let s: Int64 = t.isFinite ? Int64(min(max(0, t), 3_155_760_000)) : 0
    return String(format: "%lld:%02lld", s / 60, s % 60)
  }

  static let times = " × "

  private static func range(_ lo: Double?, _ hi: Double?, _ L: Localizer) -> String? {
    guard let lo else { return hi.map { L.num($0) } }
    if let hi, hi != lo { return "\(L.num(lo))–\(L.num(hi))" }
    return L.num(lo)
  }

  /// Text of the reps part, or nil when there is nothing to show.
  static func repsPart(_ lo: Double?, _ hi: Double?, _ u: UnitPair, planned: Bool, _ L: Localizer) -> String? {
    let n = range(lo, hi, L)
    switch u.reps {
    case .reps: return n
    case .failure: return planned || n == nil ? L.t("Até a falha") : n
    case .maxReps: return planned || n == nil ? L.t("Máx. repetições") : n
    case .other: return n.map { u.repsName.isEmpty ? $0 : "\($0) \(u.repsName)" }
    default: return n.map { "\($0) \(u.reps.symbol ?? "")" }
    }
  }

  /// Text of the weight part, or nil.
  static func weightPart(_ lo: Double?, _ hi: Double?, _ u: UnitPair, _ L: Localizer) -> String? {
    let n = range(lo, hi, L)
    switch u.weight {
    case .kg: return n.map { "\($0) kg" }
    case .lb: return n.map { "\($0) lb" }
    case .plates: return n.map { "\($0) \(L.t("anilhas"))" }
    case .kmh: return n.map { "\($0) km/h" }
    case .mph: return n.map { "\($0) mph" }
    case .bodyweight:
      let base = L.t("peso corporal")
      if let lo, lo > 0 { return "\(base) +\(L.num(lo)) kg" }
      return base
    case .other: return n.map { u.weightName.isEmpty ? $0 : "\($0) \(u.weightName)" }
    }
  }

  static func line(repsLo: Double?, repsHi: Double?, wLo: Double?, wHi: Double?, _ u: UnitPair, planned: Bool,
                   _ L: Localizer) -> String {
    let r = repsPart(repsLo, repsHi, u, planned: planned, L)
    let w = weightPart(wLo, wHi, u, L)
    if u.reps.isCount {
      switch (r, w) {
      case let (r?, w?): return r + times + w
      case let (r?, nil): return u.reps == .reps ? L.t("%@ repetições", r) : r
      case let (nil, w?): return w
      default: return "—"
      }
    }
    let parts = [r, timedWeight(wLo, wHi, u, L)].compactMap { $0 }
    return parts.isEmpty ? "—" : parts.joined(separator: " · ")
  }

  /// One-line planned set: `8–10 × 60 kg`, `Até a falha × 40 kg`, `45 s`, `10 × peso corporal`, `8 × 4 anilhas`,
  /// `500 m · 10 km/h`.
  public static func planned(_ p: Page, _ units: Units, _ L: Localizer) -> String {
    line(repsLo: p.reps, repsHi: p.repsMax, wLo: p.weight, wHi: p.weightMax, units.pair(for: p), planned: true, L)
  }

  /// One-line logged/draft values (no ranges): `10 × 62,5 kg`.
  public static func values(_ v: SetValues, _ p: Page, _ units: Units, _ L: Localizer) -> String {
    let u = units.pair(for: p)
    if (u.reps == .failure || u.reps == .maxReps), v.reps == nil {
      return line(repsLo: nil, repsHi: nil, wLo: v.weight, wHi: nil, u, planned: true, L)
    }
    return line(repsLo: v.reps, repsHi: nil, wLo: v.weight, wHi: nil, u, planned: false, L)
  }

  /// `RiR 2`, `RiR 1–2`, `RPE 8` or nil (no target → nothing). "RiR" as on the iPhone (design review 2027-01-01, F).
  public static func target(_ p: Page, _ L: Localizer) -> String? {
    if let s = range(p.rir, p.rirMax, L) { return L.t("RiR %@", s) }
    if let rpe = p.rpe { return L.t("RPE %@", L.num(rpe)) }
    return nil
  }

  /// Big display of `v` on the set page (draft values; plan ranges when `v` equals the plan).
  public static func display(_ v: SetValues, _ p: Page, _ units: Units, _ L: Localizer, showRange: Bool) -> SetDisplay {
    let u = units.pair(for: p)
    let rHi = showRange ? p.repsMax : nil
    let wHi = showRange ? p.weightMax : nil
    let rangeOrValue = { (lo: Double?, hi: Double?) in range(lo, hi, L) }
    let reps = rangeOrValue(v.reps, rHi)
    if u.reps.isCount {
      let label: String? = (u.reps == .failure || u.reps == .maxReps) && v.reps == nil
        ? repsPart(nil, nil, u, planned: true, L) : nil
      switch u.weight {
      case .kg, .lb:
        let w = rangeOrValue(v.weight, wHi)
        if let r = reps, let w { return SetDisplay(main: r + times + w, unit: u.weight.rawValue, caption: label) }
        if let w { return SetDisplay(main: w, unit: u.weight.rawValue, caption: label) }
      case .plates:
        let w = rangeOrValue(v.weight, wHi)
        if let r = reps, let w { return SetDisplay(main: r + times + w, unit: L.t("anilhas"), caption: label) }
        if let w { return SetDisplay(main: w, unit: L.t("anilhas"), caption: label) }
      case .bodyweight:
        let cap = [label, weightPart(v.weight, nil, u, L).map { capitalizedFirst($0) }].compactMap { $0 }
          .joined(separator: " · ")
        return SetDisplay(main: reps ?? "—", unit: reps == nil ? nil : L.t("reps"), caption: cap)
      default: break
      }
      if let r = reps { return SetDisplay(main: r, unit: u.reps == .other ? u.repsName : L.t("reps"), caption: label) }
      return SetDisplay(main: label ?? "—", unit: nil, caption: nil)
    }
    let w = timedWeight(v.weight, wHi, u, L)
    if let r = reps { return SetDisplay(main: r, unit: u.reps.symbol ?? u.repsName, caption: w) }
    return SetDisplay(main: w ?? "—", unit: nil, caption: nil)
  }

  /// Weight next to a timed/distance set: body weight without extra load says nothing.
  static func timedWeight(_ lo: Double?, _ hi: Double?, _ u: UnitPair, _ L: Localizer) -> String? {
    if u.weight == .bodyweight, (lo ?? 0) <= 0 { return nil }
    return weightPart(lo, hi, u, L)
  }

  static func capitalizedFirst(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }
}

// MARK: - Ajustar fields and the Digital Crown

public enum FieldKind: String, Codable, Equatable { case reps, weight, rir }

public struct FieldSpec: Equatable {
  public var kind: FieldKind
  /// xcstrings key of the field title.
  public var label: String
  public var min: Double
  public var max: Double
  public var step: Double

  /// Clamp to bounds and snap to the step grid (from `min`).
  public func snap(_ v: Double) -> Double {
    let c = Swift.min(max, Swift.max(min, v))
    let n = ((c - min) / step).rounded()
    let s = min + n * step
    return (Swift.min(max, s) * 1000).rounded() / 1000
  }
  /// `detents` Crown detents (or adjustable-action increments) from `v`.
  public func adjust(_ v: Double?, detents: Int) -> Double { snap((v ?? min) + Double(detents) * step) }
}

public enum Crown {
  public static let reps = FieldSpec(kind: .reps, label: "REPS", min: 0, max: 100, step: 1)
  public static let seconds = FieldSpec(kind: .reps, label: "Tempo", min: 0, max: 3600, step: 5)
  public static let minutes = FieldSpec(kind: .reps, label: "Tempo", min: 0, max: 60, step: 0.5)
  public static let rir = FieldSpec(kind: .rir, label: "RiR", min: 0, max: 5, step: 0.5)

  public static func repsField(_ k: RepsKind) -> FieldSpec {
    switch k {
    case .seconds: return seconds
    case .minutes: return minutes
    case .meters: return FieldSpec(kind: .reps, label: "Distância", min: 0, max: 100_000, step: 50)
    case .kilometers, .miles: return FieldSpec(kind: .reps, label: "Distância", min: 0, max: 100, step: 0.1)
    default: return reps
    }
  }

  public static func weightField(_ k: WeightKind, plateStep: Double) -> FieldSpec {
    let step = plateStep > 0 ? plateStep : 2.5
    switch k {
    case .kg: return FieldSpec(kind: .weight, label: "KG", min: 0, max: 500, step: step)
    // The copy's plateStep is the kg plate setting; lb steps by a 2 × 2,5 lb plate pair.
    case .lb: return FieldSpec(kind: .weight, label: "LB", min: 0, max: 500, step: 5)
    case .bodyweight: return FieldSpec(kind: .weight, label: "Carga extra", min: 0, max: 500, step: step)
    case .plates: return FieldSpec(kind: .weight, label: "Anilhas", min: 0, max: 50, step: 1)
    case .kmh, .mph: return FieldSpec(kind: .weight, label: "Velocidade", min: 0, max: 50, step: 0.5)
    case .other: return FieldSpec(kind: .weight, label: "Peso", min: 0, max: 500, step: 1)
    }
  }

  /// Ajustar fields for a page (§2.1.6 table).
  public static func fields(_ p: Page, _ units: Units, plateStep: Double) -> [FieldSpec] {
    let u = units.pair(for: p)
    var out = [repsField(u.reps)]
    let weightAlways = u.reps.isCount && [.kg, .lb, .plates, .bodyweight].contains(u.weight)
    if weightAlways || p.weight != nil { out.append(weightField(u.weight, plateStep: plateStep)) }
    if p.rir != nil || p.rirMax != nil { out.append(rir) }
    return out
  }
}

/// One design language on iPhone and Watch (health design/freya/watch-consistency-2027-01-01, items A–F): the parts
/// of the look that are decisions, not drawing.
public enum WatchLook {
  /// One left and right margin for text, cards and buttons (B): 8 pt, 12 pt on the large watches (Ultra 49 mm 205 pt,
  /// 46 mm 208 pt).
  public static func margin(screenWidth: Double) -> Double { screenWidth >= 205 ? 12 : 8 }

  /// The set count as on the iPhone (E): `2/3`, not `Série 2 de 3` (VoiceOver keeps the words).
  public static func count(_ n: Int, of total: Int) -> String { "\(n)/\(total)" }

  /// The set marks (E): one per set; more than 5 sets, only the current one, and the count says the rest.
  public static func marks(_ dots: [DotState]) -> [DotState] { dots.count > 5 ? dots.filter { $0 == .current } : dots }
}
