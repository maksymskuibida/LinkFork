import XCTest

@testable import PickerCore

final class LocalStateSourceTests: XCTestCase {
  private var parent: URL!
  private var data: URL!

  override func setUpWithError() throws {
    let fm = FileManager.default
    parent = fm.temporaryDirectory.appendingPathComponent(
      "lss-" + UUID().uuidString, isDirectory: true)
    data = parent.appendingPathComponent("chrome", isDirectory: true)
    try fm.createDirectory(
      at: data.appendingPathComponent("Default"), withIntermediateDirectories: true)
    try fm.createDirectory(
      at: parent.appendingPathComponent("x"), withIntermediateDirectories: true)
    fm.createFile(
      atPath: data.appendingPathComponent("Default/Preferences").path, contents: Data("{}".utf8))
    fm.createFile(
      atPath: parent.appendingPathComponent("x/Preferences").path, contents: Data("{}".utf8))
  }

  override func tearDownWithError() throws {
    try? FileManager.default.removeItem(at: parent)
  }

  func testUnsafeNamesAreRefused() {
    let source = LocalStateSource(dataFolder: data)
    for name in ["..", "../x", "a/b", "/etc/hosts", ""] {
      XCTAssertFalse(LocalStateSource.isSafeProfileName(name), name)
      XCTAssertFalse(source.isProfileFolder(name), name)
      XCTAssertNil(source.picturePath(directory: name, file: "p.png"), name)
    }
    XCTAssertNil(source.picturePath(directory: "Default", file: "a/p.png"))
    XCTAssertNil(source.picturePath(directory: "Default", file: ""))
  }

  func testDefaultPasses() {
    let source = LocalStateSource(dataFolder: data)
    XCTAssertTrue(LocalStateSource.isSafeProfileName("Default"))
    XCTAssertTrue(source.isProfileFolder("Default"))
    XCTAssertFalse(source.isProfileFolder("Nope"))
    XCTAssertEqual(
      source.picturePath(directory: "Default", file: "p.png")?.path,
      data.appendingPathComponent("Default/p.png").path)
  }

  func testThreeProfileFixtureWithPictureData() async {
    let source = LocalStateSource(dataFolder: FixturePaths.chromeData("chrome-3"))
    let (catalog, pictures) = await source.read()
    guard case .profiles(let list) = catalog else { return XCTFail("unreadable") }
    XCTAssertEqual(list.map(\.directory), ["Profile 1", "Profile 2", "Default"])
    XCTAssertEqual(Array(pictures.keys), ["Profile 1"])
    XCTAssertFalse(pictures["Profile 1"]!.isEmpty)
  }

  func testMissingLocalStateIsUnreadable() async {
    let (catalog, pictures) = await LocalStateSource(dataFolder: data).read()
    XCTAssertEqual(catalog, .unreadable)
    XCTAssertTrue(pictures.isEmpty)
  }

  func testNonJSONLocalStateIsUnreadable() async throws {
    try Data("not json".utf8).write(to: data.appendingPathComponent("Local State"))
    let (catalog, _) = await LocalStateSource(dataFolder: data).read()
    XCTAssertEqual(catalog, .unreadable)
  }

  private func write(_ names: [String]) throws {
    var cache: [String: Any] = [:]
    for n in names { cache[n] = ["name": n] }
    let json = try JSONSerialization.data(withJSONObject: ["profile": ["info_cache": cache]])
    try json.write(to: data.appendingPathComponent("Local State"))
  }

  func testNothingIsCached() async throws {
    let source = LocalStateSource(dataFolder: data)
    try write(["Default"])
    let (first, _) = await source.read()
    try write(["Default", "Profile 1"])
    let (second, _) = await source.read()
    guard case .profiles(let a) = first, case .profiles(let b) = second else { return XCTFail() }
    XCTAssertEqual(a.count, 1)
    XCTAssertEqual(b.count, 2)
  }

  func testDelaySwitchDelaysTheRead() async throws {
    try write(["Default"])
    let source = LocalStateSource(dataFolder: data, delay: .milliseconds(300))
    let start = Date()
    _ = await source.read()
    XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(start), 0.29)
  }

  func testClassify() {
    let under = NSError(
      domain: NSCocoaErrorDomain, code: 257,
      userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))])
    XCTAssertEqual(LocalStateSource.classify(under), .denied)
    XCTAssertEqual(LocalStateSource.classify(POSIXError(.EPERM)), .denied)
    XCTAssertEqual(LocalStateSource.classify(POSIXError(.EACCES)), .other)
    XCTAssertEqual(LocalStateSource.classify(POSIXError(.ENOENT)), .other)
    XCTAssertEqual(
      LocalStateSource.classify(NSError(domain: NSCocoaErrorDomain, code: 260)), .other)
    XCTAssertEqual(
      LocalStateSource.classify(NSError(domain: "other", code: Int(EPERM))), .other)
  }

  func testForcedDeniedOverReadableFixture() async throws {
    try write(["Default"])
    let (catalog, pictures) = await LocalStateSource(dataFolder: data, forcedDenied: true).read()
    XCTAssertEqual(catalog, .denied)
    XCTAssertTrue(pictures.isEmpty)
    let env = AppEnvironment(
      environment: ["LINKFORK_CHROME_DATA": data.path, "LINKFORK_LOCAL_STATE_ERROR": "denied"],
      home: parent)
    let (c2, _) = await LocalStateSource(environment: env).read()
    XCTAssertEqual(c2, .denied)
  }
}
