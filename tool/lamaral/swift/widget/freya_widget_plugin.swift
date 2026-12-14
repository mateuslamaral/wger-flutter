/// Freya widget channel `org.lamaral.freya/widget` (plan §5.6). Runner only; registered by the tagged line in
/// freya_plugins.swift, without an availability gate: below iOS 17 `write` / `configurations` answer UNSUPPORTED and
/// `clear` works everywhere. Replies on the main thread.
final class FreyaWidgetPlugin: NSObject, FlutterPlugin {
  static let channelName = "org.lamaral.freya/widget"

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(FreyaWidgetPlugin(), channel: channel)
  }

  static func flutterError(_ e: Error) -> FlutterError {
    switch e {
    case FreyaWidgetStoreError.unsupported:
      return FlutterError(code: "UNSUPPORTED", message: nil, details: nil)
    case FreyaWidgetStoreError.tooLarge:
      return FlutterError(code: "TOO_LARGE", message: nil, details: nil)
    case FreyaWidgetStoreError.noContainer:
      return FlutterError(code: "NO_CONTAINER", message: nil, details: nil)
    case FreyaWidgetStoreError.protectedDataUnavailable:
      return FlutterError(code: "PROTECTED_DATA_UNAVAILABLE", message: nil, details: nil)
    case FreyaWidgetStoreError.writeFailed(let message):
      return FlutterError(code: "WRITE_FAILED", message: message, details: nil)
    default:
      return FlutterError(code: "WRITE_FAILED", message: e.localizedDescription, details: nil)
    }
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "write":
      guard let args = call.arguments as? [String: Any], let json = args["json"] as? String else {
        result(FlutterError(code: "BAD_ARGS", message: "write needs {json: String}", details: nil))
        return
      }
      let data = Data(json.utf8)
      Task { @MainActor in
        do {
          try FreyaWidgetStore.write(data)
          result(["bytes": data.count])
        } catch {
          result(Self.flutterError(error))
        }
      }
    case "read":
      result(FreyaWidgetStore.read())
    case "clear":
      FreyaWidgetStore.clear()
      result(nil)
    case "configurations":
      FreyaWidgetStore.configurations { r in
        DispatchQueue.main.async {
          switch r {
          case .success(let list):
            result(list)
          case .failure(FreyaWidgetStoreError.unsupported):
            result(FlutterError(code: "UNSUPPORTED", message: nil, details: nil))
          case .failure(let error):
            result(FlutterError(code: "CONFIG_FAILED", message: error.localizedDescription, details: nil))
          }
        }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}
