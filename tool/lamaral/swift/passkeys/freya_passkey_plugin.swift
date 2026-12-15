import AuthenticationServices

/// Freya passkey channel `org.lamaral.freya/passkey` (health runbooks/freya-login-passkey-PLAN.md §3.2). Runner
/// only, main engine; registered by the tagged line in freya_plugins.swift. The system sheet asks for Face ID / the
/// passcode itself (userVerificationPreference = .required on every ceremony; the server's C1 guard refuses an
/// assertion without UV). The provider is always built with FreyaPasskeyLogic.rpId (C5 pin). One ceremony at a
/// time. Results are WebAuthn JSON maps (base64url); nothing is logged outside DEBUG builds, and the DEBUG log
/// carries only clientDataJSON's type and origin (C11).
final class FreyaPasskeyPlugin: NSObject, FlutterPlugin, ASAuthorizationControllerDelegate,
  ASAuthorizationControllerPresentationContextProviding
{
  static let channelName = "org.lamaral.freya/passkey"

  private var pending: FlutterResult?
  private var controller: ASAuthorizationController?

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: registrar.messenger())
    registrar.addMethodCallDelegate(FreyaPasskeyPlugin(), channel: channel)
  }

  private static func error(_ code: String) -> FlutterError {
    FlutterError(code: code, message: nil, details: nil)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "isAvailable":
      // Passkeys (synced, platform) need iOS 16; below it the button and the tile stay off. The model ("iPhone")
      // names new keys; never UIDevice.name (personal).
      if #available(iOS 16.0, *) {
        result(["available": true, "model": UIDevice.current.model])
      } else {
        result(["available": false, "model": UIDevice.current.model])
      }
    case "getAssertion", "createCredential":
      guard pending == nil else {
        result(Self.error("BUSY"))
        return
      }
      guard let args = call.arguments as? [String: Any], let options = args["options"] as? [String: Any] else {
        result(Self.error("FAILED"))
        return
      }
      do {
        let requests: [ASAuthorizationRequest]
        if call.method == "getAssertion" {
          requests = try assertionRequests(options, securityKeys: (args["securityKeys"] as? Bool) ?? false)
        } else {
          requests = [try creationRequest(options)]
        }
        start(requests, result: result)
      } catch FreyaPasskeyLogic.OptionsError.rpIdMismatch {
        result(Self.error("RPID_MISMATCH"))
      } catch {
        result(Self.error("FAILED"))
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func assertionRequests(_ options: [String: Any], securityKeys: Bool) throws -> [ASAuthorizationRequest] {
    let req = try FreyaPasskeyLogic.assertionRequest(options)
    let provider = ASAuthorizationPlatformPublicKeyCredentialProvider(
      relyingPartyIdentifier: FreyaPasskeyLogic.rpId)
    let r = provider.createCredentialAssertionRequest(challenge: req.challenge)
    r.allowedCredentials = req.allowedCredentials.map {
      ASAuthorizationPlatformPublicKeyCredentialDescriptor(credentialID: $0)
    }
    r.userVerificationPreference = .required
    var out: [ASAuthorizationRequest] = [r]
    if securityKeys {
      let sk = ASAuthorizationSecurityKeyPublicKeyCredentialProvider(relyingPartyIdentifier: FreyaPasskeyLogic.rpId)
      let s = sk.createCredentialAssertionRequest(challenge: req.challenge)
      s.allowedCredentials = req.allowedCredentials.map {
        ASAuthorizationSecurityKeyPublicKeyCredentialDescriptor(
          credentialID: $0, transports: ASAuthorizationSecurityKeyPublicKeyCredentialDescriptor.Transport.allSupported)
      }
      s.userVerificationPreference = .required
      out.append(s)
    }
    return out
  }

  private func creationRequest(_ options: [String: Any]) throws -> ASAuthorizationRequest {
    let req = try FreyaPasskeyLogic.creationRequest(options)
    let provider = ASAuthorizationPlatformPublicKeyCredentialProvider(
      relyingPartyIdentifier: FreyaPasskeyLogic.rpId)
    let r = provider.createCredentialRegistrationRequest(
      challenge: req.challenge, name: req.userName, userID: req.userId)
    r.userVerificationPreference = .required
    if #available(iOS 17.4, *) {
      r.excludedCredentials = req.excludedCredentials.map {
        ASAuthorizationPlatformPublicKeyCredentialDescriptor(credentialID: $0)
      }
    }
    return r
  }

  private func start(_ requests: [ASAuthorizationRequest], result: @escaping FlutterResult) {
    pending = result
    let c = ASAuthorizationController(authorizationRequests: requests)
    c.delegate = self
    c.presentationContextProvider = self
    controller = c
    c.performRequests()
  }

  private func finish(_ value: Any?) {
    let r = pending
    pending = nil
    controller = nil
    r?(value)
  }

  private static func debugLog(_ clientDataJSON: Data) {
    #if DEBUG
      let s = FreyaPasskeyLogic.clientDataSummary(clientDataJSON)
      NSLog("Freya passkey (debug) clientData type=%@ origin=%@", s.type ?? "-", s.origin ?? "-")
    #endif
  }

  func authorizationController(
    controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization
  ) {
    switch authorization.credential {
    case let c as ASAuthorizationPlatformPublicKeyCredentialAssertion:
      Self.debugLog(c.rawClientDataJSON)
      finish(
        FreyaPasskeyLogic.assertionJSON(
          credentialId: c.credentialID, clientDataJSON: c.rawClientDataJSON,
          authenticatorData: c.rawAuthenticatorData, signature: c.signature, userHandle: c.userID,
          attachment: "platform"))
    case let c as ASAuthorizationSecurityKeyPublicKeyCredentialAssertion:
      Self.debugLog(c.rawClientDataJSON)
      finish(
        FreyaPasskeyLogic.assertionJSON(
          credentialId: c.credentialID, clientDataJSON: c.rawClientDataJSON,
          authenticatorData: c.rawAuthenticatorData, signature: c.signature, userHandle: c.userID,
          attachment: "cross-platform"))
    case let c as ASAuthorizationPlatformPublicKeyCredentialRegistration:
      Self.debugLog(c.rawClientDataJSON)
      guard let attestation = c.rawAttestationObject else {
        finish(Self.error("FAILED"))
        return
      }
      finish(
        FreyaPasskeyLogic.registrationJSON(
          credentialId: c.credentialID, clientDataJSON: c.rawClientDataJSON, attestationObject: attestation))
    default:
      finish(Self.error("FAILED"))
    }
  }

  func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
    let e = error as NSError
    finish(
      Self.error(
        FreyaPasskeyLogic.errorCode(
          isAuthorizationError: e.domain == ASAuthorizationError.errorDomain, code: e.code,
          description: e.localizedDescription)))
  }

  func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let active = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    if let w = active?.windows.first(where: { $0.isKeyWindow }) ?? active?.windows.first {
      return w
    }
    return ASPresentationAnchor()
  }
}
