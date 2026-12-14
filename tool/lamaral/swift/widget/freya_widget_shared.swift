/// Freya Home Screen widget "Freya: treino de hoje" (health runbooks/freya-widget-PLAN.md §6). Appended to
/// RestAttributes.swift, so it compiles in Runner AND the WgerRestWidget extension: the App Group constants, the
/// snapshot (the Codable mirror of the Dart FreyaWidgetSnapshot, schema v1, plan §5.2) and the per-widget intent
/// with the "Mostrar peso" toggle (decision D3: off by default, one toggle per placed widget).
import AppIntents

enum FreyaWidgetShared {
  static let appGroup = "group.org.lamaral.wger"
  /// The only widget kind (iOS 17+, AppIntentConfiguration).
  static let kind = "FreyaToday"
  static let fileName = "freya-widget.json"
  /// The file lives in this subfolder of the App Group container, itself excluded from backup (security review F3:
  /// the exclusion can't lapse when a per-file setResourceValues fails after an atomic replace).
  static let folderName = "Freya"
  /// = Dart kFreyaWidgetMaxBytes.
  static let maxBytes = 16_384
  static let version = 1

  /// The snapshot file (container/Freya/freya-widget.json); nil without the App Group entitlement.
  static var fileURL: URL? {
    FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup).map(fileURL(in:))
  }

  static func fileURL(in container: URL) -> URL {
    container.appendingPathComponent(folderName, isDirectory: true).appendingPathComponent(fileName, isDirectory: false)
  }

  /// Creates container/Freya if needed and marks the folder excluded from backup (idempotent; every write calls
  /// it, so a folder restored or re-created without the flag gets it back). Returns the file URL inside it.
  static func prepareFolder(in container: URL) throws -> URL {
    var folder = container.appendingPathComponent(folderName, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    if (try? folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup) != true {
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try folder.setResourceValues(values)
    }
    return fileURL(in: container)
  }
}

/// = Dart FreyaWidgetSnapshot.toJson (schema v1). Dates are "YYYY-MM-DD" in `zone`; instants are epoch seconds.
struct FreyaWidgetSnapshot: Codable, Equatable {
  struct Routine: Codable, Equatable {
    let id: Int
    let name: String
    let start: String
    let end: String
  }

  struct Day: Codable, Equatable {
    let date: String
    /// "train" · "rest" · "none"
    let kind: String
    let dayId: Int?
    let name: String?
    let exercises: [String]
    let more: Int
  }

  struct WeekTarget: Codable, Equatable {
    let start: String
    let m: Int?
  }

  struct Week: Codable, Equatable {
    let start: String
    let sessionDates: [String]
    let targets: [WeekTarget]
  }

  struct Weight: Codable, Equatable {
    let value: Double
    /// "kg" · "lb"
    let unit: String
    let date: String
  }

  let v: Int
  let writtenAt: Int
  let owner: String
  let zone: String
  /// "pt" · "en"
  let locale: String
  /// "active" · "future" · "ended" · "none"
  let routineStatus: String
  let routine: Routine?
  /// "hydrated" · "pending" · "none"
  let daysState: String
  let daysFetchedAt: Int?
  let days: [Day]
  let week: Week
  let weight: Weight?
}

/// Per-widget configuration ("Editar widget"). The texts are fixed PT-BR: localising them needs resource files
/// and therefore pbxproj edits (plan §1).
@available(iOS 17.0, macOS 14.0, *)
struct FreyaTodayIntent: WidgetConfigurationIntent {
  static let title: LocalizedStringResource = "Freya: treino de hoje"
  static let description: IntentDescription? = IntentDescription("Mostra o treino do dia e os treinos da semana.")
  /// Not offered in Shortcuts.
  static let isDiscoverable = false

  @Parameter(title: "Mostrar peso", default: false)
  var showWeight: Bool

  init() {}
}
