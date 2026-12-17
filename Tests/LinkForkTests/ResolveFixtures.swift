import Foundation

@testable import PickerCore

/// A temporary data folder, support folder, log folder and environment for one resolve-mode test, built from `Fixtures/`.
final class ResolveFixtures {
  let root: URL
  let chromeData: URL
  let support: URL
  let logs: URL

  static var fixturesFolder: URL {
    URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("Fixtures", isDirectory: true)
  }

  /// `chromeFixture` is a folder name under `Fixtures/` copied as Chrome's data folder; nil leaves it empty.
  init(chromeFixture: String? = "chrome-3") throws {
    root = FileManager.default.temporaryDirectory.appendingPathComponent(
      "resolve-" + UUID().uuidString, isDirectory: true)
    chromeData = root.appendingPathComponent("chrome", isDirectory: true)
    support = root.appendingPathComponent("support", isDirectory: true)
    logs = root.appendingPathComponent("logs", isDirectory: true)
    let fm = FileManager.default
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    if let chromeFixture {
      try fm.copyItem(
        at: Self.fixturesFolder.appendingPathComponent(chromeFixture, isDirectory: true),
        to: chromeData)
    } else {
      try fm.createDirectory(at: chromeData, withIntermediateDirectories: true)
    }
  }

  deinit { try? FileManager.default.removeItem(at: root) }

  func writeLocalState(_ text: String) throws {
    try text.write(
      to: chromeData.appendingPathComponent("Local State"), atomically: true, encoding: .utf8)
  }

  func writeRules(_ text: String) throws {
    try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
    try text.write(
      to: support.appendingPathComponent("rules.json"), atomically: true, encoding: .utf8)
  }

  func writeRules(_ pairs: [(host: String, profile: String)]) throws {
    let items = pairs.map { "{\"host\": \"\($0.host)\", \"profile\": \"\($0.profile)\"}" }
    try writeRules("{\"rules\": [\(items.joined(separator: ", "))]}")
  }

  /// Rules in the `match` form, in file order.
  func writeMatchRules(_ pairs: [(match: String, profile: String)]) throws {
    let items = pairs.map { "{\"match\": \"\($0.match)\", \"profile\": \"\($0.profile)\"}" }
    try writeRules("{\"rules\": [\(items.joined(separator: ", "))]}")
  }

  var launchRecord: URL { root.appendingPathComponent("launch.jsonl") }

  func environment(chromeAbsent: Bool = false, denied: Bool = false) -> AppEnvironment {
    var vars = [
      "LINKFORK_CHROME_DATA": chromeData.path,
      "LINKFORK_SUPPORT_DIR": support.path,
      "LINKFORK_LOG_DIR": logs.path,
      "LINKFORK_LAUNCH_RECORD": launchRecord.path,
    ]
    if chromeAbsent { vars["LINKFORK_CHROME"] = "absent" }
    if denied { vars["LINKFORK_LOCAL_STATE_ERROR"] = "denied" }
    return AppEnvironment(environment: vars, home: root)
  }

  /// Local State with the given profiles (directory, display name).
  static func localState(_ profiles: [(String, String)]) -> String {
    let entries = profiles.map { "\"\($0.0)\": {\"name\": \"\($0.1)\"}" }
    return "{\"profile\": {\"info_cache\": {\(entries.joined(separator: ", "))}}}"
  }
}
