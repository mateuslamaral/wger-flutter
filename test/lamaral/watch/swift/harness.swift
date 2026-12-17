// Shared helpers for the FreyaWatchCore host tests (listed on each *_test.swift `// sources:` line; not a test itself).
// Run from the repo root (tool/lamaral/test.sh and tool/lamaral/checks/watch.sh do).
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

func finish() -> Never {
  print("\(passed) passed, \(failures) failed")
  exit(failures == 0 && passed > 0 ? 0 : 1)
}

let fixtureDir = "test/lamaral/watch/fixtures"

func fixture(_ name: String) -> String {
  guard let s = try? String(contentsOfFile: "\(fixtureDir)/\(name).json", encoding: .utf8) else {
    print("FAIL missing fixture \(name) (run from the repo root)")
    exit(1)
  }
  return s
}

func jsonObject(_ s: String) -> NSDictionary {
  (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? NSDictionary ?? [:]
}

func basicCopy() -> WatchCopy {
  guard case .copy(let c)? = try? Inbound.parse(fixture("copy_basic")) else {
    print("FAIL copy_basic does not parse")
    exit(1)
  }
  return c
}

let stringsPath = "tool/lamaral/watch/FreyaWatch/Localizable.xcstrings"
let stringsData = (try? Data(contentsOf: URL(fileURLWithPath: stringsPath))) ?? Data()
let PT = try! XCStringsLocalizer(data: stringsData, lang: .pt)
let EN = try! XCStringsLocalizer(data: stringsData, lang: .en)

func iso(_ s: String) -> Date { FreyaDate.parse(s)! }

/// Deterministic UUID v7 ids for the state machine.
final class FakeIDs {
  private var n = 0
  func next() -> String {
    n += 1
    return String(format: "0193f1a2-0000-7000-8000-%012x", n)
  }
}

func temporaryDirectory() -> URL {
  let u = FileManager.default.temporaryDirectory.appendingPathComponent("freya-watch-\(UUID().uuidString)")
  try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
  return u
}

/// Every key at any level of a JSON value.
func allKeys(_ v: Any) -> Set<String> {
  if let d = v as? [String: Any] { return d.reduce(into: Set(d.keys)) { $0.formUnion(allKeys($1.value)) } }
  if let a = v as? [Any] { return a.reduce(into: Set<String>()) { $0.formUnion(allKeys($1)) } }
  return []
}
