import XCTest

@testable import LinkFork
@testable import PickerCore

final class ResolveCommandTests: XCTestCase {
  private var savedBundle: Bundle!
  override func setUpWithError() throws {
    savedBundle = L10n.bundle
    L10n.bundle = try XCTUnwrap(
      Bundle(path: FileManager.default.currentDirectoryPath + "/Resources"))
  }
  override func tearDown() { L10n.bundle = savedBundle }

  private func line(
    _ url: String, _ fx: ResolveFixtures, chromeAbsent: Bool = false,
    file: StaticString = #filePath, line: UInt = #line
  ) -> String? {
    let result = ResolveCommand.run(
      arguments: [url], environment: fx.environment(chromeAbsent: chromeAbsent))
    XCTAssertEqual(result.status, 0, file: file, line: line)
    return result.output
  }

  func testRefusedForASwitchAndAFileString() throws {
    let fx = try ResolveFixtures()
    XCTAssertEqual(line("--remote-debugging-port=9222", fx), "refused")
    XCTAssertEqual(line("file:///etc/hosts", fx), "refused")
    XCTAssertEqual(line("https://a.example.com/a b", fx), "refused")
  }

  func testRefusedReadsNothing() throws {
    let fx = try ResolveFixtures()
    try fx.writeRules("not json")
    try fx.writeLocalState("garbage")
    XCTAssertEqual(line("file:///etc/hosts", fx), "refused")
  }

  func testRuleLine() throws {
    let fx = try ResolveFixtures()
    try fx.writeRules([(host: "*.example.com", profile: "Profile 1")])
    XCTAssertEqual(line("https://a.example.com/x", fx), "rule *.example.com Profile 1")
    XCTAssertEqual(line("https://example.com", fx), "rule *.example.com Profile 1")
  }

  func testRuleByDisplayName() throws {
    let fx = try ResolveFixtures()
    try fx.writeRules([(host: "a.example.com", profile: "Carol")])
    XCTAssertEqual(line("https://a.example.com/x", fx), "rule a.example.com Profile 2")
  }

  func testPickerNoRule() throws {
    let fx = try ResolveFixtures()
    XCTAssertEqual(line("https://example.com", fx), "picker no-rule")
    try fx.writeRules([(host: "other.com", profile: "Default")])
    XCTAssertEqual(line("https://example.com", fx), "picker no-rule")
  }

  func testProfilesUnreadable() throws {
    let fx = try ResolveFixtures(chromeFixture: "chrome-unreadable")
    XCTAssertEqual(line("https://example.com", fx), "picker profiles-unreadable")
  }

  func testProfilesUnreadableWithDisplayNameRule() throws {
    let fx = try ResolveFixtures(chromeFixture: "chrome-unreadable")
    try fx.writeRules([(host: "example.com", profile: "Carol")])
    XCTAssertEqual(
      line("https://example.com", fx), "picker profiles-unreadable rule-profile-missing")
  }

  func testUnreadableWithDirectoryRuleOpens() throws {
    let fx = try ResolveFixtures(chromeFixture: "chrome-unreadable")
    try FileManager.default.createDirectory(
      at: fx.chromeData.appendingPathComponent("Profile 1"), withIntermediateDirectories: true)
    try Data().write(to: fx.chromeData.appendingPathComponent("Profile 1/Preferences"))
    try fx.writeRules([(host: "example.com", profile: "Profile 1")])
    XCTAssertEqual(line("https://example.com", fx), "rule example.com Profile 1")
  }

  func testChromeNotFoundWithBrokenRules() throws {
    let fx = try ResolveFixtures()
    try fx.writeRules("{\n\"rules\": [\n      1]}")
    XCTAssertEqual(
      line("https://example.com", fx, chromeAbsent: true),
      "picker chrome-not-found rules-broken 3:7")
  }

  func testNoProfiles() throws {
    let fx = try ResolveFixtures()
    try fx.writeLocalState(ResolveFixtures.localState([]))
    XCTAssertEqual(line("https://example.com", fx), "picker no-profiles")
  }

  func testAmbiguousDisplayName() throws {
    let fx = try ResolveFixtures()
    try fx.writeLocalState(
      ResolveFixtures.localState([("Default", "Same"), ("Profile 1", "Same")]))
    try fx.writeRules([(host: "example.com", profile: "Same")])
    XCTAssertEqual(line("https://example.com", fx), "picker rule-profile-ambiguous")
  }

  func testMissingProfile() throws {
    let fx = try ResolveFixtures()
    try fx.writeRules([(host: "example.com", profile: "Nobody")])
    XCTAssertEqual(line("https://example.com", fx), "picker rule-profile-missing")
  }

  func testChromeNotFoundWithMatchingRule() throws {
    let fx = try ResolveFixtures()
    try fx.writeRules([(host: "example.com", profile: "Profile 1")])
    XCTAssertEqual(
      line("https://example.com", fx, chromeAbsent: true), "picker chrome-not-found")
  }

  func testNotesInOrder() throws {
    let fx = try ResolveFixtures(chromeFixture: "chrome-unreadable")
    try fx.writeRules([(host: "example.com", profile: "Carol")])
    XCTAssertEqual(
      line("https://example.com", fx, chromeAbsent: true),
      "picker chrome-not-found profiles-unreadable rule-profile-missing")
  }

  func testCreatedExampleFileGivesNoRuleForExampleCom() throws {
    let fx = try ResolveFixtures()
    XCTAssertNil(RulesFileStore(environment: fx.environment()).ensureExists())
    XCTAssertEqual(line("https://example.com", fx), "picker no-rule")
  }

  func testStatus64() throws {
    let fx = try ResolveFixtures()
    let none = ResolveCommand.run(arguments: [], environment: fx.environment())
    XCTAssertEqual(none.status, 64)
    XCTAssertNil(none.output)
    let two = ResolveCommand.run(
      arguments: ["https://a.com", "https://b.com"], environment: fx.environment())
    XCTAssertEqual(two.status, 64)
    XCTAssertNil(two.output)
  }

  func testPathRule() throws {
    let fx = try ResolveFixtures()
    try fx.writeMatchRules([(match: "example.com/docs/*", profile: "Profile 1")])
    XCTAssertEqual(line("https://example.com/docs/a", fx), "rule example.com/docs/* Profile 1")
    XCTAssertEqual(line("https://example.com/other", fx), "picker no-rule")
  }

  func testSubdomainRule() throws {
    let fx = try ResolveFixtures()
    try fx.writeMatchRules([(match: "**.example.com", profile: "Profile 1")])
    XCTAssertEqual(line("https://a.b.example.com/x", fx), "rule **.example.com Profile 1")
  }

  func testMostSpecificInBothOrders() throws {
    let general = (match: "**.example.com", profile: "Profile 1")
    let exact = (match: "a.example.com/x", profile: "Profile 2")
    let fx = try ResolveFixtures()
    try fx.writeMatchRules([general, exact])
    XCTAssertEqual(line("https://a.example.com/x", fx), "rule a.example.com/x Profile 2")
    try fx.writeMatchRules([exact, general])
    XCTAssertEqual(line("https://a.example.com/x", fx), "rule a.example.com/x Profile 2")
  }

  func testOldHostRule() throws {
    let fx = try ResolveFixtures()
    try fx.writeRules([(host: "a.example.com", profile: "Profile 1")])
    XCTAssertEqual(line("https://a.example.com/any/path", fx), "rule a.example.com Profile 1")
  }

  func testDeniedSwitch() throws {
    let fx = try ResolveFixtures()
    let result = ResolveCommand.run(
      arguments: ["https://example.com"], environment: fx.environment(denied: true))
    XCTAssertEqual(result.output, "picker profiles-denied")
  }

  func testDeniedWithDisplayNameRule() throws {
    let fx = try ResolveFixtures()
    try fx.writeRules([(host: "example.com", profile: "Carol")])
    let result = ResolveCommand.run(
      arguments: ["https://example.com"], environment: fx.environment(denied: true))
    XCTAssertEqual(result.output, "picker profiles-denied rule-profile-missing")
  }

  func testCatchAllAlone() throws {
    let fx = try ResolveFixtures()
    try fx.writeMatchRules([(match: "**", profile: "Profile 1")])
    XCTAssertEqual(line("https://example.com/x", fx), "rule ** Profile 1")
  }

  func testCatchAllLosesInBothOrders() throws {
    let all = (match: "**", profile: "Profile 1")
    let cases = [
      ("example.com", "https://example.com/", "rule example.com Profile 2"),
      ("**.example.com", "https://a.example.com/", "rule **.example.com Profile 2"),
    ]
    for (other, url, expected) in cases {
      let specific = (match: other, profile: "Profile 2")
      let fx = try ResolveFixtures()
      try fx.writeMatchRules([all, specific])
      XCTAssertEqual(line(url, fx), expected)
      try fx.writeMatchRules([specific, all])
      XCTAssertEqual(line(url, fx), expected)
    }
  }

  func testCatchAllSpelledWithPathIsBroken() throws {
    let fx = try ResolveFixtures()
    try fx.writeRules(
      "{\"rules\": [\n   {\"match\": \"**/**\", \"profile\": \"Default\"}]}")
    let result = ResolveCommand.run(
      arguments: ["https://example.com"], environment: fx.environment())
    XCTAssertEqual(result.status, 0)
    XCTAssertEqual(result.output, "picker rules-broken 2:14")
    let message = L10n.string(.rulesErrorCatchAll, 2, 14)
    XCTAssertFalse(message.isEmpty)
    XCTAssertEqual(result.diagnostic, message)
  }

  func testNoLaunchRecordAndNoEventLine() throws {
    let fx = try ResolveFixtures()
    try fx.writeRules([(host: "example.com", profile: "Profile 1")])
    XCTAssertEqual(line("https://example.com", fx), "rule example.com Profile 1")
    XCTAssertFalse(FileManager.default.fileExists(atPath: fx.launchRecord.path))
    XCTAssertFalse(FileManager.default.fileExists(atPath: fx.logs.path))
  }
}
