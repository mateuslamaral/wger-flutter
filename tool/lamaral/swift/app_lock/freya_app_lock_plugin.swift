import LocalAuthentication

/// Freya app lock channel `org.lamaral.freya/app_lock` (health runbooks/freya-login-passkey-PLAN.md §8.2). Runner
/// only, main engine; registered by the tagged line in freya_plugins.swift, which is the earliest native point:
/// the cover goes up there, before Flutter's first frame (C10a). The rules live in FreyaLockCover; this class talks
/// to UIKit, LocalAuthentication, UserDefaults and Flutter. The cover is a full-window blur with a lock and a
/// "Desbloquear" button that runs the device-owner prompt natively (it works even if Dart is stuck) and tells
/// Dart `unlocked`. Nothing here logs.
final class FreyaAppLockPlugin: NSObject, FlutterPlugin {
  static let channelName = "org.lamaral.freya/app_lock"
  /// Swift's copy of the user's setting, so the snapshot cover can go up before Dart runs (Dart owns the setting
  /// and re-sends it on every start).
  static let enabledDefaultsKey = "org.lamaral.freya.app_lock.enabled"

  private let channel: FlutterMethodChannel
  private var cover = FreyaLockCover(
    now: FreyaLockCover.now(), covered: UserDefaults.standard.bool(forKey: enabledDefaultsKey))
  private var nativePrompting = false
  private var coverView: UIView?
  private var observers: [NSObjectProtocol] = []

  private init(channel: FlutterMethodChannel) {
    self.channel = channel
    super.init()
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: registrar.messenger())
    let instance = FreyaAppLockPlugin(channel: channel)
    registrar.addMethodCallDelegate(instance, channel: channel)
    instance.observe()
    instance.syncView()
  }

  private var enabled: Bool {
    UserDefaults.standard.bool(forKey: Self.enabledDefaultsKey)
  }

  private func observe() {
    let nc = NotificationCenter.default
    observers.append(
      nc.addObserver(forName: UIScene.willDeactivateNotification, object: nil, queue: .main) { [weak self] _ in
        guard let self = self else { return }
        self.cover.deactivate(now: FreyaLockCover.now(), enabled: self.enabled)
        self.syncView()
      })
    observers.append(
      nc.addObserver(forName: UIScene.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
        guard let self = self else { return }
        self.cover.enterBackground(now: FreyaLockCover.now(), enabled: self.enabled)
        self.syncView()
      })
    // A window may appear after registration (scene connect): put the cover on it.
    for name in [UIWindow.didBecomeKeyNotification, UIScene.willEnterForegroundNotification] {
      observers.append(
        nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.syncView() })
    }
  }

  // MARK: cover view

  private func hostWindow() -> UIWindow? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    for scene in scenes {
      if let w = scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first {
        return w
      }
    }
    return nil
  }

  private func syncView() {
    guard cover.covered else {
      coverView?.removeFromSuperview()
      coverView = nil
      return
    }
    guard let window = hostWindow() else {
      return
    }
    let view = coverView ?? makeCoverView()
    coverView = view
    if view.superview !== window {
      view.removeFromSuperview()
      view.frame = window.bounds
      window.addSubview(view)
    }
    window.bringSubviewToFront(view)
  }

  private static var pt: Bool {
    (Locale.preferredLanguages.first ?? "").hasPrefix("pt")
  }

  private func makeCoverView() -> UIView {
    let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
    blur.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    blur.accessibilityViewIsModal = true
    let icon = UIImageView(image: UIImage(systemName: "lock.fill"))
    icon.tintColor = .label
    icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 44)
    let button = UIButton(type: .system)
    button.setTitle(Self.pt ? "Desbloquear" : "Unlock", for: .normal)
    button.titleLabel?.font = .preferredFont(forTextStyle: .headline)
    button.addTarget(self, action: #selector(unlockTapped), for: .touchUpInside)
    let stack = UIStackView(arrangedSubviews: [icon, button])
    stack.axis = .vertical
    stack.spacing = 20
    stack.alignment = .center
    stack.translatesAutoresizingMaskIntoConstraints = false
    blur.contentView.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.centerXAnchor.constraint(equalTo: blur.contentView.centerXAnchor),
      stack.centerYAnchor.constraint(equalTo: blur.contentView.centerYAnchor),
    ])
    return blur
  }

  @objc private func unlockTapped() {
    guard cover.covered, !nativePrompting else { return }
    nativePrompting = true
    let seq = cover.seq
    let reason = Self.pt ? "Desbloquear o Freya" : "Unlock Freya"
    LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, error in
      DispatchQueue.main.async {
        self.nativePrompting = false
        let code = ok ? nil : FreyaLockCover.errorCode(laCode: (error as NSError?)?.code ?? 0)
        if ok {
          self.cover.authenticated(now: FreyaLockCover.now())
        }
        // No passcode at all: the lock cannot work, never trap the user (plan §8.2).
        let mode: FreyaLockCover.UncoverMode? =
          ok ? .unlocked : (code == "PASSCODE_NOT_SET" ? .notRequired : nil)
        if let mode = mode, self.cover.uncover(seq: seq, mode: mode) {
          self.syncView()
          self.channel.invokeMethod("unlocked", arguments: nil)
        }
      }
    }
  }

  // MARK: channel

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any]
    switch call.method {
    case "canEvaluate":
      var error: NSError?
      let ok = LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
      var out: [String: Any] = ["available": ok]
      if !ok {
        out["reason"] = FreyaLockCover.errorCode(laCode: error?.code ?? 0)
      }
      result(out)
    case "authenticate":
      let reason = (args?["reason"] as? String) ?? "Desbloquear o Freya"
      LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, error in
        DispatchQueue.main.async {
          if ok {
            self.cover.authenticated(now: FreyaLockCover.now())
            result(true)
          } else {
            let code = FreyaLockCover.errorCode(laCode: (error as NSError?)?.code ?? 0)
            result(FlutterError(code: code, message: nil, details: nil))
          }
        }
      }
    case "getState":
      var out: [String: Any] = ["covered": cover.covered, "seq": cover.seq, "enabled": enabled]
      if let bg = cover.backgroundFor(now: FreyaLockCover.now()) {
        out["backgroundForMs"] = Int(bg * 1000)
      }
      result(out)
    case "setCovered":
      if (args?["covered"] as? Bool) ?? true {
        cover.raise(now: FreyaLockCover.now())
        syncView()
        result(true)
        return
      }
      guard let seq = args?["seq"] as? Int,
        let mode = FreyaLockCover.UncoverMode(rawValue: (args?["mode"] as? String) ?? "")
      else {
        result(false)
        return
      }
      let ok = cover.uncover(seq: seq, mode: mode)
      syncView()
      result(ok)
    case "setEnabled":
      let on = (args?["enabled"] as? Bool) ?? false
      UserDefaults.standard.set(on, forKey: Self.enabledDefaultsKey)
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}
