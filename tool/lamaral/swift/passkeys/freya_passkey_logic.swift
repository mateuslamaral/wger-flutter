import Foundation

/// Freya passkeys: the Foundation-only rules of the `org.lamaral.freya/passkey` channel (health
/// runbooks/freya-login-passkey-PLAN.md §3.2): base64url, WebAuthn options → request values, the RP ID pin (C5),
/// authenticator results → WebAuthn JSON, and the error mapping. Runner only (appended to RestActivityPlugin.swift);
/// host-tested by test/lamaral/passkeys/swift/logic_test.swift. Nothing here logs.
enum FreyaPasskeyLogic {
  /// C5: the only relying party Freya ever runs a ceremony for. A server that names another RP ID gets
  /// RPID_MISMATCH before any sheet is shown. Never derived from the server's options.
  static let rpId = "health.lamaral.org"

  enum OptionsError: Error, Equatable {
    case rpIdMismatch
    case bad(String)
  }

  struct AssertionRequest: Equatable {
    let challenge: Data
    let allowedCredentials: [Data]
  }

  struct CreationRequest: Equatable {
    let challenge: Data
    let userId: Data
    let userName: String
    let excludedCredentials: [Data]
  }

  // MARK: base64url

  static func base64url(_ data: Data) -> String {
    data.base64EncodedString()
      .replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "=", with: "")
  }

  /// Accepts base64url with or without padding (also plain base64). Nil on anything else.
  static func data(base64url s: String) -> Data? {
    var t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    if t.contains("=") {
      t = t.replacingOccurrences(of: "=", with: "")
    }
    let rem = t.count % 4
    if rem == 1 {
      return nil
    }
    if rem > 0 {
      t += String(repeating: "=", count: 4 - rem)
    }
    return Data(base64Encoded: t)
  }

  // MARK: options

  /// allauth sends `{publicKey: {...}}`; a bare publicKey map is accepted too.
  static func publicKey(_ options: [String: Any]) -> [String: Any] {
    (options["publicKey"] as? [String: Any]) ?? options
  }

  private static func ids(_ list: Any?) throws -> [Data] {
    guard let list = list else {
      return []
    }
    guard let arr = list as? [Any] else {
      throw OptionsError.bad("credential list")
    }
    return try arr.map { e in
      guard let m = e as? [String: Any], let id = m["id"] as? String, let d = data(base64url: id), !d.isEmpty else {
        throw OptionsError.bad("credential id")
      }
      return d
    }
  }

  static func assertionRequest(_ options: [String: Any]) throws -> AssertionRequest {
    let pk = publicKey(options)
    if let rp = pk["rpId"] {
      guard let s = rp as? String, s == rpId else {
        throw OptionsError.rpIdMismatch
      }
    }
    guard let c = pk["challenge"] as? String, let challenge = data(base64url: c), challenge.count >= 16 else {
      throw OptionsError.bad("challenge")
    }
    return AssertionRequest(challenge: challenge, allowedCredentials: try ids(pk["allowCredentials"]))
  }

  static func creationRequest(_ options: [String: Any]) throws -> CreationRequest {
    let pk = publicKey(options)
    if let rp = pk["rp"] {
      guard let m = rp as? [String: Any] else {
        throw OptionsError.bad("rp")
      }
      if let id = m["id"] {
        guard let s = id as? String, s == rpId else {
          throw OptionsError.rpIdMismatch
        }
      }
    }
    guard let c = pk["challenge"] as? String, let challenge = data(base64url: c), challenge.count >= 16 else {
      throw OptionsError.bad("challenge")
    }
    guard let user = pk["user"] as? [String: Any], let uid = user["id"] as? String,
      let userId = data(base64url: uid), !userId.isEmpty, userId.count <= 64
    else {
      throw OptionsError.bad("user.id")
    }
    let name = (user["name"] as? String) ?? (user["displayName"] as? String) ?? ""
    guard !name.isEmpty else {
      throw OptionsError.bad("user.name")
    }
    return CreationRequest(
      challenge: challenge, userId: userId, userName: name,
      excludedCredentials: try ids(pk["excludeCredentials"]))
  }

  // MARK: results → WebAuthn JSON (what allauth / fido2 `from_dict` reads)

  static func assertionJSON(
    credentialId: Data, clientDataJSON: Data, authenticatorData: Data, signature: Data, userHandle: Data?,
    attachment: String
  ) -> [String: Any] {
    var response: [String: Any] = [
      "clientDataJSON": base64url(clientDataJSON),
      "authenticatorData": base64url(authenticatorData),
      "signature": base64url(signature),
    ]
    if let h = userHandle, !h.isEmpty {
      response["userHandle"] = base64url(h)
    }
    let id = base64url(credentialId)
    return [
      "id": id, "rawId": id, "type": "public-key", "authenticatorAttachment": attachment,
      "response": response, "clientExtensionResults": [String: Any](),
    ]
  }

  /// Platform passkeys are always discoverable, and iOS omits credProps, so `rk: true` is reported (plan §2.4).
  static func registrationJSON(credentialId: Data, clientDataJSON: Data, attestationObject: Data) -> [String: Any] {
    let id = base64url(credentialId)
    return [
      "id": id, "rawId": id, "type": "public-key", "authenticatorAttachment": "platform",
      "response": [
        "clientDataJSON": base64url(clientDataJSON),
        "attestationObject": base64url(attestationObject),
        "transports": ["hybrid", "internal"],
      ] as [String: Any],
      "clientExtensionResults": ["credProps": ["rk": true]],
    ]
  }

  // MARK: errors

  /// ASAuthorizationError codes (AuthenticationServices), as plain numbers so this file stays Foundation-only.
  static let codeUnknown = 1000
  static let codeCanceled = 1001
  static let codeInvalidResponse = 1002
  static let codeNotHandled = 1003
  static let codeFailed = 1004
  static let codeNotInteractive = 1005
  static let codeMatchedExcludedCredential = 1006

  /// Channel error code for an authorization error. `isAuthorizationError` = the error's domain is
  /// ASAuthorizationError's. The "not associated" text is what iOS puts in `.failed` when the
  /// webcredentials association (AASA + entitlement) is missing.
  static func errorCode(isAuthorizationError: Bool, code: Int, description: String) -> String {
    guard isAuthorizationError else {
      return "FAILED"
    }
    switch code {
    case codeCanceled:
      return "CANCELED"
    case codeNotInteractive:
      return "NO_CREDENTIALS"
    case codeMatchedExcludedCredential:
      return "EXCLUDED"
    case codeFailed:
      let d = description.lowercased()
      return d.contains("not associated") || d.contains("associated domain") ? "NOT_ASSOCIATED" : "FAILED"
    default:
      return "FAILED"
    }
  }

  /// `type` and `origin` of a clientDataJSON, for the DEBUG-only log (C11, device check D2). Never the challenge.
  static func clientDataSummary(_ clientDataJSON: Data) -> (type: String?, origin: String?) {
    guard let obj = try? JSONSerialization.jsonObject(with: clientDataJSON) as? [String: Any] else {
      return (nil, nil)
    }
    return (obj["type"] as? String, obj["origin"] as? String)
  }
}
