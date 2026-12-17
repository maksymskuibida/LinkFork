import PickerCore
import XCTest

@testable import LinkFork

final class SystemIntegrationTests: XCTestCase {
  private var folder: URL!

  override func setUpWithError() throws {
    folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  }

  override func tearDown() {
    try? FileManager.default.removeItem(at: folder)
  }

  private var recordFile: URL { folder.appendingPathComponent("system.jsonl") }

  private func make(_ value: String, chrome: Bool = true) -> SystemIntegration {
    let env = AppEnvironment(
      environment: ["LINKFORK_SYSTEM_RECORD": value], home: folder)
    return SystemIntegration(environment: env, chromeFinder: { chrome })
  }

  private func lines() throws -> [[String: String]] {
    guard let text = try? String(contentsOf: recordFile, encoding: .utf8) else { return [] }
    return try text.split(separator: "\n").map {
      try XCTUnwrap(
        JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: String])
    }
  }

  func testMakeDefaultRecordsHttpThenHttps() throws {
    let done = expectation(description: "done")
    var result: Error?
    make(recordFile.path).makeDefault { result = $0; done.fulfill() }
    wait(for: [done], timeout: 5)
    XCTAssertNil(result)
    XCTAssertEqual(
      try lines(),
      [
        ["request": "default-browser", "scheme": "http"],
        ["request": "default-browser", "scheme": "https"],
      ])
  }

  func testFailRequestsCompletesWithError() throws {
    let done = expectation(description: "done")
    var result: Error?
    make("fail:" + recordFile.path).makeDefault { result = $0; done.fulfill() }
    wait(for: [done], timeout: 5)
    XCTAssertNotNil(result)
    XCTAssertEqual(try lines(), [["request": "default-browser", "scheme": "http"]])
  }

  func testSettingsRequestsAreRecorded() throws {
    let system = make(recordFile.path)
    system.openAccessSettings()
    system.openDefaultBrowserSettings()
    XCTAssertEqual(
      try lines(),
      [
        ["request": "open-settings", "page": "full-disk-access"],
        ["request": "open-settings", "page": "desktop-dock"],
      ])
  }

  func testNothingElseIsRecorded() throws {
    let system = make(recordFile.path, chrome: false)
    XCTAssertFalse(system.isChromeFound())
    XCTAssertTrue(try lines().isEmpty)
  }

  func testSettingsURLs() {
    XCTAssertEqual(
      SystemIntegration.fullDiskAccessURL,
      "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
    XCTAssertEqual(
      SystemIntegration.desktopDockURL,
      "x-apple.systempreferences:com.apple.Desktop-Settings.extension")
  }

  private final class Calls {
    var schemes: [String] = []
    var urls: [String] = []
    var apps: [URL] = []
  }

  private func makeGuarded(
    testBuild: Bool, calls: Calls, httpError: Error? = nil, openResults: [Bool] = [true]
  ) -> SystemIntegration {
    var opens = openResults
    return SystemIntegration(
      environment: AppEnvironment(environment: [:], home: folder), chromeFinder: { true },
      isTestBuild: testBuild,
      setDefault: { url, scheme, done in
        calls.apps.append(url)
        calls.schemes.append(scheme)
        done(scheme == "http" ? httpError : nil)
      },
      openURL: { url in
        calls.urls.append(url.absoluteString)
        return opens.isEmpty ? true : opens.removeFirst()
      })
  }

  func testTestBuildWithoutRecordCallsNothing() {
    let calls = Calls()
    let system = makeGuarded(testBuild: true, calls: calls)
    let done = expectation(description: "done")
    var result: Error?
    system.makeDefault { result = $0; XCTAssertTrue(Thread.isMainThread); done.fulfill() }
    wait(for: [done], timeout: 5)
    XCTAssertEqual(result as? SystemRequestFailed, SystemRequestFailed())
    system.openAccessSettings()
    system.openDefaultBrowserSettings()
    XCTAssertTrue(calls.schemes.isEmpty)
    XCTAssertTrue(calls.urls.isEmpty)
  }

  func testReleaseBuildSetsHttpThenHttps() {
    let calls = Calls()
    let done = expectation(description: "done")
    var result: Error? = SystemRequestFailed()
    makeGuarded(testBuild: false, calls: calls).makeDefault { result = $0; done.fulfill() }
    wait(for: [done], timeout: 5)
    XCTAssertNil(result)
    XCTAssertEqual(calls.schemes, ["http", "https"])
    XCTAssertEqual(calls.apps, [Bundle.main.bundleURL, Bundle.main.bundleURL])
  }

  func testReleaseBuildStopsAfterHttpError() {
    let calls = Calls()
    let done = expectation(description: "done")
    var result: Error?
    makeGuarded(testBuild: false, calls: calls, httpError: SystemRequestFailed()).makeDefault {
      result = $0
      done.fulfill()
    }
    wait(for: [done], timeout: 5)
    XCTAssertNotNil(result)
    XCTAssertEqual(calls.schemes, ["http"])
  }

  func testReleaseBuildOpensLinkThenFallback() {
    let calls = Calls()
    makeGuarded(testBuild: false, calls: calls, openResults: [false]).openAccessSettings()
    XCTAssertEqual(
      calls.urls,
      [SystemIntegration.fullDiskAccessURL, SystemIntegration.privacyURL])
    let single = Calls()
    makeGuarded(testBuild: false, calls: single).openDefaultBrowserSettings()
    XCTAssertEqual(single.urls, [SystemIntegration.desktopDockURL])
  }

  func testRecordModeCallsNoClosure() throws {
    let calls = Calls()
    let system = SystemIntegration(
      environment: AppEnvironment(
        environment: ["LINKFORK_SYSTEM_RECORD": recordFile.path], home: folder),
      isTestBuild: false,
      setDefault: { _, s, done in calls.schemes.append(s); done(nil) },
      openURL: { calls.urls.append($0.absoluteString); return true })
    system.openAccessSettings()
    XCTAssertTrue(calls.schemes.isEmpty && calls.urls.isEmpty)
  }

  func testFakeRecordsOneCallPerRequest() {
    let fake = FakeSystemIntegration()
    fake.defaultState = true
    fake.chromeState = false
    fake.error = SystemRequestFailed()
    let system: SystemIntegrating = fake
    var got: Error?
    XCTAssertTrue(system.isDefaultBrowser())
    system.makeDefault { got = $0 }
    system.openAccessSettings()
    system.openDefaultBrowserSettings()
    XCTAssertFalse(system.isChromeFound())
    XCTAssertNotNil(got)
    XCTAssertEqual(
      fake.calls,
      [
        .isDefaultBrowser, .makeDefault, .openAccessSettings, .openDefaultBrowserSettings,
        .isChromeFound,
      ])
  }
}
