// sources: tool/lamaral/swift/passkeys/freya_passkey_logic.swift
// Freya passkeys: host tests for FreyaPasskeyLogic (health runbooks/freya-login-passkey-PLAN.md §10.2: base64url,
// request mapping, rpId pin, credProps, error mapping), compiled by `tool/lamaral/test.sh swift` (first line).
import Foundation

var failures = 0
var passed = 0

func check(_ ok: Bool, _ name: String, _ detail: @autoclosure () -> String = "", line: Int = #line) {
  if !ok {
    failures += 1
    print("FAIL \(name) (line \(line)) \(detail())")
  }
}

func run(_ name: String, _ body: () throws -> Void) {
  let before = failures
  do { try body() } catch { check(false, name, "threw \(error)") }
  if failures == before {
    passed += 1
    print("PASS \(name)")
  }
}

let challenge = Data((0..<32).map { UInt8($0) })
let challengeB64 = FreyaPasskeyLogic.base64url(challenge)

@main
struct PasskeyLogicTests {
  static func main() {
    run("SP1 base64url round trip, no padding, url alphabet") {
      for n in 0..<70 {
        let d = Data((0..<n).map { UInt8(($0 * 37 + 251) & 0xff) })
        let s = FreyaPasskeyLogic.base64url(d)
        check(!s.contains("=") && !s.contains("+") && !s.contains("/"), "alphabet", s)
        check(FreyaPasskeyLogic.data(base64url: s) == d, "round trip \(n)")
      }
      check(FreyaPasskeyLogic.data(base64url: "_-8") == Data([0xff, 0xef]), "url chars decode")
      check(FreyaPasskeyLogic.data(base64url: "AQ==") == Data([1]), "padding accepted")
      check(FreyaPasskeyLogic.data(base64url: "A") == nil, "len%4==1 rejected")
      check(FreyaPasskeyLogic.data(base64url: "!!!!") == nil, "garbage rejected")
    }
    run("SP2 assertion request mapping (allauth {publicKey: …})") {
      let cred = Data([9, 8, 7])
      let r = try FreyaPasskeyLogic.assertionRequest([
        "publicKey": [
          "challenge": challengeB64, "rpId": "health.lamaral.org", "userVerification": "preferred",
          "allowCredentials": [["type": "public-key", "id": FreyaPasskeyLogic.base64url(cred)]],
        ] as [String: Any]
      ])
      check(r.challenge == challenge, "challenge")
      check(r.allowedCredentials == [cred], "allowCredentials")
      let bare = try FreyaPasskeyLogic.assertionRequest(["challenge": challengeB64, "allowCredentials": [Any]()])
      check(bare.allowedCredentials.isEmpty, "bare map, empty allow list (discoverable login)")
    }
    run("SP3 rpId pin: another RP id → rpIdMismatch, for both ceremonies") {
      for rp in ["evil.example", "x.health.lamaral.org", "lamaral.org", "HEALTH.lamaral.org", ""] {
        do {
          _ = try FreyaPasskeyLogic.assertionRequest(["challenge": challengeB64, "rpId": rp])
          check(false, "assertion accepted \(rp)")
        } catch FreyaPasskeyLogic.OptionsError.rpIdMismatch {
        } catch { check(false, "wrong error \(error)") }
        do {
          _ = try FreyaPasskeyLogic.creationRequest([
            "challenge": challengeB64, "rp": ["id": rp, "name": "x"],
            "user": ["id": "AQID", "name": "u"],
          ])
          check(false, "creation accepted \(rp)")
        } catch FreyaPasskeyLogic.OptionsError.rpIdMismatch {
        } catch { check(false, "wrong error \(error)") }
      }
      check(FreyaPasskeyLogic.rpId == "health.lamaral.org", "pinned constant")
    }
    run("SP4 creation request mapping + bad options") {
      let ex = Data([1, 2, 3, 4])
      let r = try FreyaPasskeyLogic.creationRequest([
        "publicKey": [
          "rp": ["id": "health.lamaral.org", "name": "wger"], "challenge": challengeB64,
          "user": ["id": FreyaPasskeyLogic.base64url(Data([5, 6])), "name": "member", "displayName": "M"],
          "excludeCredentials": [["type": "public-key", "id": FreyaPasskeyLogic.base64url(ex)]],
          "authenticatorSelection": ["residentKey": "required", "userVerification": "required"],
        ] as [String: Any]
      ])
      check(r.userId == Data([5, 6]) && r.userName == "member", "user")
      check(r.excludedCredentials == [ex], "excludeCredentials")
      for bad: [String: Any] in [
        ["challenge": "short", "user": ["id": "AQ", "name": "u"]],
        ["challenge": challengeB64, "user": ["name": "u"]],
        ["challenge": challengeB64, "user": ["id": "AQ", "name": ""]],
        ["challenge": challengeB64, "user": ["id": "AQ", "name": "u"], "excludeCredentials": [["id": 3]]],
      ] {
        do {
          _ = try FreyaPasskeyLogic.creationRequest(bad)
          check(false, "accepted \(bad)")
        } catch FreyaPasskeyLogic.OptionsError.bad {
        } catch { check(false, "wrong error \(error)") }
      }
    }
    run("SP5 registration JSON: credProps.rk = true, base64url fields") {
      let j = FreyaPasskeyLogic.registrationJSON(
        credentialId: Data([0xfb, 0xff]), clientDataJSON: Data("{}".utf8), attestationObject: Data([1]))
      check(j["id"] as? String == "-_8" && j["rawId"] as? String == "-_8", "ids")
      check(j["type"] as? String == "public-key", "type")
      let ext = j["clientExtensionResults"] as? [String: Any]
      check((ext?["credProps"] as? [String: Any])?["rk"] as? Bool == true, "rk")
      let resp = j["response"] as? [String: Any]
      check(resp?["attestationObject"] as? String == "AQ", "attestation")
      check(resp?["clientDataJSON"] as? String == "e30", "clientData")
      check(JSONSerialization.isValidJSONObject(j), "JSON-serialisable")
    }
    run("SP6 assertion JSON: userHandle optional") {
      let a = FreyaPasskeyLogic.assertionJSON(
        credentialId: Data([1]), clientDataJSON: Data([2]), authenticatorData: Data([3]), signature: Data([4]),
        userHandle: Data([5]), attachment: "platform")
      let r = a["response"] as? [String: Any]
      check(r?["userHandle"] as? String == "BQ" && r?["signature"] as? String == "BA", "fields")
      check(a["authenticatorAttachment"] as? String == "platform", "attachment")
      let b = FreyaPasskeyLogic.assertionJSON(
        credentialId: Data([1]), clientDataJSON: Data([2]), authenticatorData: Data([3]), signature: Data([4]),
        userHandle: nil, attachment: "cross-platform")
      check((b["response"] as? [String: Any])?["userHandle"] == nil, "no userHandle")
      check(JSONSerialization.isValidJSONObject(a), "JSON-serialisable")
    }
    run("SP7 error mapping") {
      let L = FreyaPasskeyLogic.self
      check(L.errorCode(isAuthorizationError: true, code: 1001, description: "") == "CANCELED", "canceled")
      check(L.errorCode(isAuthorizationError: true, code: 1005, description: "") == "NO_CREDENTIALS", "notInteractive")
      check(L.errorCode(isAuthorizationError: true, code: 1006, description: "") == "EXCLUDED", "excluded")
      check(
        L.errorCode(
          isAuthorizationError: true, code: 1004,
          description: "Application with identifier X is not associated with domain health.lamaral.org")
          == "NOT_ASSOCIATED", "not associated")
      check(L.errorCode(isAuthorizationError: true, code: 1004, description: "boom") == "FAILED", "failed")
      check(L.errorCode(isAuthorizationError: true, code: 1000, description: "") == "FAILED", "unknown")
      check(L.errorCode(isAuthorizationError: false, code: 1001, description: "") == "FAILED", "other domain")
    }
    run("SP8 clientData summary: type + origin only") {
      let cd = Data(#"{"type":"webauthn.get","challenge":"abc","origin":"https://health.lamaral.org"}"#.utf8)
      let s = FreyaPasskeyLogic.clientDataSummary(cd)
      check(s.type == "webauthn.get" && s.origin == "https://health.lamaral.org", "summary")
      check(FreyaPasskeyLogic.clientDataSummary(Data("x".utf8)).origin == nil, "garbage")
    }
    print("passkey logic: \(passed) passed, \(failures) failures")
    if failures > 0 { exit(1) }
  }
}
