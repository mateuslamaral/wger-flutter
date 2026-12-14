/// Freya widget: the App Group file and WidgetCenter (plan §5.6). Runner only, no Flutter types (the channel glue is
/// FreyaWidgetPlugin). Writes only on iOS 17+ (no widget can show the file below that, so no health data reaches
/// the disk there), only while protected data is available, atomically with CUFUA protection, in a folder excluded
/// from backup (and the file itself too).
import WidgetKit

enum FreyaWidgetStoreError: Error {
  case unsupported, tooLarge, noContainer, protectedDataUnavailable
  case writeFailed(String)
}

enum FreyaWidgetStore {
  @MainActor
  static func write(_ data: Data) throws {
    guard #available(iOS 17.0, *) else { throw FreyaWidgetStoreError.unsupported }
    // Stricter than CUFUA (false a few seconds after every lock); see plan §5.6: at worst one stale widget.
    guard UIApplication.shared.isProtectedDataAvailable else { throw FreyaWidgetStoreError.protectedDataUnavailable }
    guard data.count <= FreyaWidgetShared.maxBytes else { throw FreyaWidgetStoreError.tooLarge }
    guard
      let container = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: FreyaWidgetShared.appGroup)
    else { throw FreyaWidgetStoreError.noContainer }
    do {
      var url = try FreyaWidgetShared.prepareFolder(in: container)
      try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try url.setResourceValues(values)
    } catch {
      throw FreyaWidgetStoreError.writeFailed(error.localizedDescription)
    }
    WidgetCenter.shared.reloadTimelines(ofKind: FreyaWidgetShared.kind)
  }

  /// The file's text, or nil if absent, unreadable, too large or not UTF-8. Throws protectedDataUnavailable while
  /// the device is locked (review C3): then the file may exist and Dart must not take nil for "no file".
  @MainActor
  static func read() throws -> String? {
    guard UIApplication.shared.isProtectedDataAvailable else { throw FreyaWidgetStoreError.protectedDataUnavailable }
    guard let url = FreyaWidgetShared.fileURL, let data = try? Data(contentsOf: url),
      data.count <= FreyaWidgetShared.maxBytes
    else { return nil }
    return String(data: data, encoding: .utf8)
  }

  /// Deletes the file (a missing file is fine) and reloads the widget, on every iOS version.
  static func clear() {
    if let url = FreyaWidgetShared.fileURL {
      try? FileManager.default.removeItem(at: url)
    }
    WidgetCenter.shared.reloadTimelines(ofKind: FreyaWidgetShared.kind)
  }

  static func familyName(_ f: WidgetFamily) -> String {
    switch f {
    case .systemSmall: return "systemSmall"
    case .systemMedium: return "systemMedium"
    case .systemLarge: return "systemLarge"
    default: return "other"
    }
  }

  /// The placed Freya widgets: [{kind, family, showWeight}]. A configuration that can't be decoded counts as
  /// showWeight false (privacy wins).
  static func configurations(_ done: @escaping (Result<[[String: Any]], Error>) -> Void) {
    guard #available(iOS 17.0, *) else {
      done(.failure(FreyaWidgetStoreError.unsupported))
      return
    }
    WidgetCenter.shared.getCurrentConfigurations { result in
      switch result {
      case .success(let infos):
        done(
          .success(
            infos.filter { $0.kind == FreyaWidgetShared.kind }.map { info in
              [
                "kind": info.kind, "family": familyName(info.family),
                "showWeight": info.widgetConfigurationIntent(of: FreyaTodayIntent.self)?.showWeight ?? false,
              ]
            }))
      case .failure(let error):
        done(.failure(error))
      }
    }
  }
}
