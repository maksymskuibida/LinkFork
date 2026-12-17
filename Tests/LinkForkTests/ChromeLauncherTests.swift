import XCTest

@testable import LinkFork
@testable import PickerCore

/// Records the focus step's calls in order; no test touches NSApp or a real application (F-154).
@MainActor
final class FakeFocus: ChromeFocus {
  private(set) var calls: [String] = []
  var onBringForward: (() -> Void)?
  var onGiveBack: (() -> Void)?
  /// The closure the launcher passed to `watchActivation`, kept so a test can call it.
  private(set) var activation: (@MainActor () -> Void)?
  func watchActivation(_ onActive: @escaping @MainActor () -> Void) {
    calls.append("watchActivation")
    activation = onActive
  }
  func noteFrontmost() { calls.append("noteFrontmost") }
  func yield() { calls.append("yield") }
  func bringForward() {
    calls.append("bringForward")
    onBringForward?()
  }
  func giveBack() {
    calls.append("giveBack")
    onGiveBack?()
  }
}

@MainActor
final class ChromeLauncherTests: XCTestCase {
  private var folder: URL!

  override func setUpWithError() throws {
    folder = FileManager.default.temporaryDirectory.appendingPathComponent(
      "cl-" + UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws {
    try? FileManager.default.removeItem(at: folder)
  }

  private func env(_ extra: [String: String] = [:]) -> AppEnvironment {
    AppEnvironment(environment: extra, home: folder)
  }

  private var idle = true
  private var queued = false

  /// The only place in this file that builds a launcher. The port is a fake with no channel unless
  /// a test passes another, so no case reaches a socket by mistake (D-40, P-1, finding F-199).
  private func makeLauncher(
    _ extra: [String: String] = [:], executable: String = "/usr/bin/true", focus: FakeFocus,
    singleton: ChromeSingletonPort? = FakeSingleton(), events: EventPort? = nil
  ) -> ChromeLauncher {
    ChromeLauncher(
      environment: env(extra), executable: URL(fileURLWithPath: executable), focus: focus,
      isIdle: { [unowned self] in self.idle }, hasQueuedLinks: { [unowned self] in self.queued },
      events: events, singleton: singleton)
  }

  private let link = Link(urlString: "https://example.com/")!

  private func recorded(_ file: URL) throws -> [[String]] {
    let text = try String(contentsOf: file, encoding: .utf8)
    return try text.split(separator: "\n").map {
      try JSONSerialization.jsonObject(with: Data($0.utf8)) as! [String]
    }
  }

  func testThreeArraysAreRecordedExactly() throws {
    let file = folder.appendingPathComponent("rec.jsonl")
    let focus = FakeFocus()
    defer { XCTAssertEqual(focus.calls, []) }
    let launcher = makeLauncher(["LINKFORK_LAUNCH_RECORD": file.path], focus: focus)
    let link = Link(urlString: "https://example.com/a?b=1#c")!
    let commands = [
      LaunchCommand.profile(directory: "Profile 1", link: link),
      LaunchCommand.incognito(link: link),
      LaunchCommand.open(link: link),
    ]
    for c in commands { XCTAssertTrue(launcher.launch(c, seq: 1)) }
    XCTAssertEqual(try recorded(file), commands.map(\.arguments))
  }

  func testShellSyntaxIsRecordedUnchanged() throws {
    let file = folder.appendingPathComponent("rec.jsonl")
    let focus = FakeFocus()
    defer { XCTAssertEqual(focus.calls, []) }
    let launcher = makeLauncher(["LINKFORK_LAUNCH_RECORD": file.path], focus: focus)
    let url = "https://example.com/?q=a;rm$(id)'\"x"
    let link = Link(urlString: url)!
    XCTAssertTrue(launcher.launch(.profile(directory: "Default", link: link), seq: 1))
    XCTAssertEqual(try recorded(file).first?.last, url)
  }

  func testAbsentSwitchGivesNotFound() {
    let launcher = makeLauncher(["LINKFORK_CHROME": "absent"], focus: FakeFocus())
    XCTAssertFalse(launcher.isChromeFound())
  }

  func testMissingExecutableIsNotStartedAndLogged() {
    let focus = FakeFocus()
    let launcher = makeLauncher(
      executable: folder.appendingPathComponent("nope").path, focus: focus)
    XCTAssertFalse(launcher.launch(.open(link: link), seq: 1))
    XCTAssertEqual(focus.calls, ["watchActivation", "noteFrontmost", "yield"])
  }

  func testRecordedArraysStartWithDashG() throws {
    let file = folder.appendingPathComponent("rec.jsonl")
    let focus = FakeFocus()
    let launcher = makeLauncher(["LINKFORK_LAUNCH_RECORD": file.path], focus: focus)
    XCTAssertTrue(launcher.launch(.profile(directory: "Default", link: link), seq: 1))
    XCTAssertTrue(launcher.launch(.incognito(link: link), seq: 1))
    XCTAssertTrue(launcher.launch(.open(link: link), seq: 1))
    XCTAssertEqual(try recorded(file).map { $0.first }, ["-g", "-g", "-g"])
    XCTAssertEqual(focus.calls, [])
  }

  func testQueuedLinkSkipsNoteAndYield() {
    queued = true
    let focus = FakeFocus()
    let done = expectation(description: "bringForward")
    focus.onBringForward = { done.fulfill() }
    let launcher = makeLauncher(focus: focus)
    XCTAssertTrue(launcher.launch(.open(link: link), seq: 1))
    XCTAssertEqual(focus.calls, ["watchActivation"])
    wait(for: [done], timeout: 5)
    XCTAssertEqual(focus.calls, ["watchActivation", "bringForward"])
  }

  func testIdleSuccessYieldsThenBringsForward() {
    let focus = FakeFocus()
    let done = expectation(description: "bringForward")
    focus.onBringForward = { done.fulfill() }
    let launcher = makeLauncher(focus: focus)
    XCTAssertTrue(launcher.launch(.open(link: link), seq: 1))
    XCTAssertEqual(focus.calls.prefix(3), ["watchActivation", "noteFrontmost", "yield"])
    wait(for: [done], timeout: 5)
    XCTAssertEqual(focus.calls, ["watchActivation", "noteFrontmost", "yield", "bringForward"])
  }

  func testNotIdleSuccessCallsNothingAfterOpenExits() {
    idle = false
    let focus = FakeFocus()
    let none = expectation(description: "no focus call")
    none.isInverted = true
    focus.onBringForward = { none.fulfill() }
    focus.onGiveBack = { none.fulfill() }
    let launcher = makeLauncher(focus: focus)
    XCTAssertTrue(launcher.launch(.open(link: link), seq: 1))
    wait(for: [none], timeout: 0.5)
    XCTAssertEqual(focus.calls, ["watchActivation", "noteFrontmost", "yield"])
  }

  func testIdleFailureGivesBack() {
    let focus = FakeFocus()
    let done = expectation(description: "giveBack")
    focus.onGiveBack = { done.fulfill() }
    let launcher = makeLauncher(executable: "/usr/bin/false", focus: focus)
    XCTAssertTrue(launcher.launch(.open(link: link), seq: 1))
    wait(for: [done], timeout: 5)
    XCTAssertEqual(focus.calls, ["watchActivation", "noteFrontmost", "yield", "giveBack"])
  }

  func testNotIdleFailureCallsNothingAfterOpenExits() {
    idle = false
    let focus = FakeFocus()
    let none = expectation(description: "no focus call")
    none.isInverted = true
    focus.onBringForward = { none.fulfill() }
    focus.onGiveBack = { none.fulfill() }
    let launcher = makeLauncher(executable: "/usr/bin/false", focus: focus)
    XCTAssertTrue(launcher.launch(.open(link: link), seq: 1))
    wait(for: [none], timeout: 0.5)
    XCTAssertEqual(focus.calls, ["watchActivation", "noteFrontmost", "yield"])
  }

  /// The default wiring (P-5, finding F-199): `singleton: nil` leaves the init to build its own
  /// client, which this case proves by running `open` with no channel; pointed by the environment
  /// at a folder of this test that holds no channel, so the `open` path runs and the human's own
  /// Chrome data folder is never looked in.
  func testRealDefaultPortWithNoChannelRunsOpen() throws {
    let data = folder.appendingPathComponent("chrome-data", isDirectory: true)
    try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
    let focus = FakeFocus()
    let events = HandoffEvents()
    let launcher = makeLauncher(
      ["LINKFORK_CHROME_DATA": data.path], focus: focus, singleton: nil, events: events)
    XCTAssertEqual(launcher.chromeData.path, data.path)
    let opened = events.expect(.handoffOpen, seq: 4)
    let done = expectation(description: "bringForward")
    focus.onBringForward = { done.fulfill() }
    XCTAssertTrue(launcher.launch(.open(link: link), seq: 4))
    wait(for: [opened, done], timeout: 5)
    XCTAssertEqual(events.names(seq: 4), [.handoffStarted, .handoffOpen])
    XCTAssertEqual(focus.calls, ["watchActivation", "noteFrontmost", "yield", "bringForward"])
  }
}
