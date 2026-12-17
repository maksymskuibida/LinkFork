import Foundation
import XCTest

@testable import PickerCore

@MainActor
final class LinkCoordinatorTests: XCTestCase {
  var chrome: FakeChrome!
  var clipboard: FakeClipboard!
  var state: FakeLocalState!
  var rules: FakeRules!
  var events: FakeEvents!
  var presenter: FakePresenter!

  override func setUp() async throws {
    chrome = FakeChrome()
    clipboard = FakeClipboard()
    state = FakeLocalState()
    rules = FakeRules()
    events = FakeEvents()
    presenter = FakePresenter()
  }

  func make(timeout: Duration? = nil, loadingDelay: Duration = .milliseconds(150))
    -> LinkCoordinator
  {
    LinkCoordinator(
      chrome: chrome, clipboard: clipboard, localState: state, rules: rules,
      events: events, presenter: presenter, pickerTimeout: timeout,
      loadingDelay: loadingDelay)
  }

  func testPicturesReachThePresenterByDirectory() async {
    state.pictures = ["Profile 1": Data([7])]
    let c = make()
    c.receive(filePath: "/tmp/a.html")
    await eventually("picker") { self.presenter.presented.count == 1 }
    let rows = presenter.presented[0].rows
    XCTAssertNil(rows[0].pictureData)
    XCTAssertEqual(rows[1].pictureData, Data([7]))
  }

  func testPicturesReachTheLoadingPickerWithTheRows() async {
    state = FakeLocalState(gated: true)
    state.pictures = ["Default": Data([5])]
    let c = make(loadingDelay: .milliseconds(10))
    c.receive(filePath: "/tmp/a.html")
    await eventually("loading picker") { self.presenter.presented.count == 1 }
    state.release()
    await eventually("rows") { self.presenter.rowsArrivedCalls == 1 }
    XCTAssertEqual(presenter.arrivedPictures, [["Default": Data([5])]])
  }

  // MARK: refusal (TH-2)

  func testRefusedStringsReachNothing() async {
    let c = make()
    let bad = [
      "--remote-debugging-port=9222", "javascript:alert(1)",
      "https://example.com/a\nb", "https://example.com/a\u{202E}b",
    ]
    for s in bad { c.receive(urlString: s) }
    await settle()
    XCTAssertTrue(chrome.launched.isEmpty)
    XCTAssertTrue(presenter.presented.isEmpty)
    XCTAssertTrue(clipboard.copied.isEmpty)
    XCTAssertEqual(presenter.yields, 0)
    XCTAssertEqual(
      events.names,
      [
        .urlArrived, .linkRefused, .urlArrived, .linkRefused,
        .urlArrived, .linkRefused, .urlArrived, .linkRefused,
      ])
  }

  // MARK: queue (J-9)

  func testTwoLinksGiveTwoPickersInOrder() async {
    let c = make()
    c.receive(urlString: "https://one.example/")
    c.receive(urlString: "https://two.example/")
    await eventually("first picker") { presenter.presented.count == 1 }
    await settle()
    XCTAssertEqual(presenter.presented.count, 1)
    XCTAssertEqual(presenter.presented[0].link.exactString, "https://one.example/")
    XCTAssertEqual(presenter.presented[0].queueCount, 1)
    presenter.act(.close)
    await eventually("second picker") { presenter.presented.count == 2 }
    XCTAssertEqual(presenter.presented[1].link.exactString, "https://two.example/")
    presenter.act(.close)
    await settle()
    XCTAssertEqual(presenter.closes, 2)
  }

  func testRuleMatchedLinkWaitsBehindOpenPicker() async {
    rules.rules = .rules([Rule(match: "work.example", profile: "Profile 1", line: 1, column: 1)!])
    let c = make()
    c.receive(urlString: "https://other.example/")
    await eventually("picker") { presenter.presented.count == 1 }
    c.receive(urlString: "https://work.example/x")
    await settle()
    XCTAssertTrue(chrome.launched.isEmpty)
    presenter.act(.close)
    await eventually("rule launch") { chrome.launched.count == 1 }
    XCTAssertEqual(chrome.launched[0].arguments.last, "https://work.example/x")
    XCTAssertEqual(presenter.presented.count, 1)
  }

  // MARK: loading state (D-16)

  func testDefaultLoadingDelayIs150ms() async {
    // A read that ends before 150 ms gives no loading state; one that ends after it does.
    state = FakeLocalState(gated: true)
    let c = make()
    c.receive(urlString: "https://slow.example/")
    try? await Task.sleep(for: .milliseconds(60))
    XCTAssertTrue(presenter.presented.isEmpty)
    state.release()
    await eventually("filled picker") { presenter.presented.count == 1 }
    XCTAssertFalse(presenter.presented[0].isLoading)

    presenter = FakePresenter()
    state = FakeLocalState(gated: true)
    let c2 = make()
    c2.receive(urlString: "https://slower.example/")
    try? await Task.sleep(for: .milliseconds(100))
    XCTAssertTrue(presenter.presented.isEmpty)
    await eventually("loading picker") { presenter.presented.count == 1 }
    XCTAssertTrue(presenter.presented[0].isLoading)
    state.release()
  }

  func testKeyHeldDuringLoadingActsOnceRowsArrive() async {
    state = FakeLocalState(gated: true)
    let c = make(loadingDelay: .milliseconds(20))
    c.receive(urlString: "https://slow.example/")
    await eventually("loading picker") { presenter.presented.count == 1 }
    presenter.holdDigit(2)
    state.release()
    await eventually("launch") { chrome.launched.count == 1 }
    XCTAssertEqual(
      chrome.launched[0],
      .profile(directory: "Profile 1", link: Link(urlString: "https://slow.example/")!))
    await eventually("closed") { presenter.closes == 1 }
    XCTAssertEqual(presenter.yields, 0)
  }

  func testLoadingStateWhenReadIsSlow() async {
    state = FakeLocalState(gated: true)
    let c = make(loadingDelay: .milliseconds(20))
    c.receive(urlString: "https://slow.example/")
    await eventually("loading picker") { presenter.presented.count == 1 }
    XCTAssertTrue(presenter.presented[0].isLoading)
    XCTAssertTrue(presenter.updates.isEmpty)
    state.release()
    await eventually("filled update") { presenter.updates.count >= 1 }
    XCTAssertFalse(presenter.updates.last!.isLoading)
    XCTAssertEqual(presenter.presented.count, 1)
    XCTAssertEqual(events.names, [.urlArrived, .pickerShown])
  }

  func testFilledAtOnceWhenReadIsFast() async {
    let c = make()
    c.receive(urlString: "https://fast.example/")
    await eventually("picker") { presenter.presented.count == 1 }
    XCTAssertFalse(presenter.presented[0].isLoading)
    await settle()
    XCTAssertTrue(presenter.updates.isEmpty)
  }

  // MARK: rule match

  func testRuleMatchLogsAndShowsNothing() async {
    rules.rules = .rules([Rule(match: "work.example", profile: "Profile 1", line: 1, column: 1)!])
    let c = make()
    c.receive(urlString: "https://work.example/page")
    await eventually("launch") { chrome.launched.count == 1 }
    await settle()
    XCTAssertEqual(
      chrome.launched[0],
      .profile(directory: "Profile 1", link: Link(urlString: "https://work.example/page")!))
    XCTAssertTrue(presenter.presented.isEmpty)
    XCTAssertEqual(events.names, [.urlArrived, .ruleMatched])
    XCTAssertEqual(presenter.yields, 0)
  }

  // MARK: focus (D-17)

  func testYieldAfterEscOnce() async {
    let c = make()
    c.receive(urlString: "https://a.example/")
    await eventually("picker") { presenter.presented.count == 1 }
    presenter.act(.close)
    await eventually("yield") { presenter.yields == 1 }
    await settle()
    XCTAssertEqual(presenter.yields, 1)
  }

  func testYieldAfterCmdCAndCopyRow() async {
    let c = make()
    c.receive(urlString: "https://a.example/")
    await eventually("picker") { presenter.presented.count == 1 }
    presenter.act(.copyLink)
    await eventually("yield") { presenter.yields == 1 }
    c.receive(urlString: "https://b.example/")
    await eventually("picker 2") { presenter.presented.count == 2 }
    presenter.act(.copyLink)
    await eventually("yield 2") { presenter.yields == 2 }
    await settle()
    XCTAssertEqual(presenter.yields, 2)
    XCTAssertEqual(
      clipboard.copied.map(\.exactString), ["https://a.example/", "https://b.example/"])
  }

  func testYieldAfterTimeout() async {
    let c = make(timeout: .milliseconds(30))
    c.receive(urlString: "https://a.example/")
    await eventually("yield") { presenter.yields == 1 }
    await settle()
    XCTAssertEqual(presenter.yields, 1)
    XCTAssertEqual(presenter.closes, 1)
    XCTAssertTrue(chrome.launched.isEmpty)
    XCTAssertTrue(clipboard.copied.isEmpty)
  }

  func testYieldAfterFailedLaunch() async {
    chrome.startResult = false
    let c = make()
    c.receive(urlString: "https://a.example/")
    await eventually("picker") { presenter.presented.count == 1 }
    presenter.act(.chooseProfile(directory: "Default"))
    await eventually("yield") { presenter.yields == 1 }
    await settle()
    XCTAssertEqual(presenter.yields, 1)
    XCTAssertEqual(events.names, [.urlArrived, .pickerShown, .launchFailed])
  }

  func testNoYieldAfterStartedLaunch() async {
    let c = make()
    c.receive(urlString: "https://a.example/")
    await eventually("picker") { presenter.presented.count == 1 }
    presenter.act(.chooseProfile(directory: "Default"))
    await eventually("closed") { presenter.closes == 1 }
    await settle()
    XCTAssertEqual(chrome.launched.count, 1)
    XCTAssertEqual(presenter.yields, 0)
  }

  func testYieldOnlyAfterSecondDismissed() async {
    let c = make()
    c.receive(urlString: "https://a.example/")
    c.receive(urlString: "https://b.example/")
    await eventually("picker 1") { presenter.presented.count == 1 }
    presenter.act(.close)
    await eventually("picker 2") { presenter.presented.count == 2 }
    XCTAssertEqual(presenter.yields, 0)
    presenter.act(.close)
    await eventually("yield") { presenter.yields == 1 }
    await settle()
    XCTAssertEqual(presenter.yields, 1)
    XCTAssertEqual(presenter.presentedAtYield, [2])
  }

  // MARK: broken rules (TH-5)

  func testBrokenRulesStillShowPickerWithNote() async {
    rules.rules = .broken(line: 3, column: 7)
    let c = make()
    c.receive(urlString: "https://a.example/")
    await eventually("picker") { presenter.presented.count == 1 }
    XCTAssertEqual(presenter.presented[0].notes.map(\.key), [.pickerMessageRulesBroken])
    XCTAssertEqual(presenter.presented[0].notes[0].arguments, [.int(3), .int(7)])
  }

  // MARK: one outcome, one seq (R-3, R-13)

  func testEveryAcceptedLinkEndsInOneOutcomeWithOneSeq() async {
    rules.rules = .rules([Rule(match: "work.example", profile: "Profile 1", line: 1, column: 1)!])
    let c = make()
    c.receive(urlString: "https://a.example/")  // dropped
    c.receive(urlString: "https://b.example/")  // copied
    c.receive(urlString: "https://work.example/")  // rule
    c.receive(urlString: "https://c.example/")  // opened
    c.receive(urlString: "nope")  // refused
    await eventually("p1") { presenter.presented.count == 1 }
    presenter.act(.close)
    await eventually("p2") { presenter.presented.count == 2 }
    presenter.act(.copyLink)
    await eventually("p3") { presenter.presented.count == 3 }
    presenter.act(.openInChrome)
    await eventually("closed") { presenter.closes == 3 }
    await settle()
    XCTAssertEqual(clipboard.copied.count, 1)
    XCTAssertEqual(chrome.launched.count, 2)
    XCTAssertEqual(events.names(seq: 1), [.urlArrived, .pickerShown])
    XCTAssertEqual(events.names(seq: 2), [.urlArrived, .pickerShown])
    XCTAssertEqual(events.names(seq: 3), [.urlArrived, .ruleMatched])
    XCTAssertEqual(events.names(seq: 4), [.urlArrived, .pickerShown])
    XCTAssertEqual(events.names(seq: 5), [.urlArrived, .linkRefused])
    XCTAssertEqual(presenter.closes, 3)
  }

  func testFileLinkIsQueuedAndShown() async {
    let c = make()
    c.receive(filePath: "/tmp/page.html")
    await eventually("picker") { presenter.presented.count == 1 }
    XCTAssertEqual(presenter.presented[0].link.fileName, "page.html")
    XCTAssertEqual(events.names, [.urlArrived, .pickerShown])
  }

  // MARK: the presenter port (H-7)

  func testSecondLinkWhileOpenGivesQueueCountNotNewModel() async {
    let c = make()
    c.receive(urlString: "https://one.example/")
    await eventually("picker") { presenter.presented.count == 1 }
    c.receive(urlString: "https://two.example/")
    await settle()
    XCTAssertEqual(presenter.queueCounts, [1])
    XCTAssertEqual(presenter.presented.count, 1)
    XCTAssertEqual(presenter.live?.queueCount, 1)
  }

  func testFilledPickerGetsNoRowsArrived() async {
    let c = make()
    c.receive(urlString: "https://fast.example/")
    await eventually("picker") { presenter.presented.count == 1 }
    await settle()
    XCTAssertEqual(presenter.rowsArrivedCalls, 0)
  }

  func testLoadingPickerGetsRowsArrivedOnceAndNoSecondPresent() async {
    state = FakeLocalState(gated: true)
    let c = make(loadingDelay: .milliseconds(20))
    c.receive(urlString: "https://slow.example/")
    await eventually("loading picker") { presenter.presented.count == 1 }
    state.release()
    await eventually("rows") { presenter.rowsArrivedCalls == 1 }
    await settle()
    XCTAssertEqual(presenter.rowsArrivedCalls, 1)
    XCTAssertEqual(presenter.presented.count, 1)
  }

  func testLoadingPickerDroppedBeforeReadEndsGetsNoRowsArrived() async {
    state = FakeLocalState(gated: true)
    let c = make(loadingDelay: .milliseconds(20))
    c.receive(urlString: "https://slow.example/")
    c.receive(urlString: "https://next.example/")
    await eventually("loading picker") { presenter.presented.count == 1 }
    presenter.act(.close)
    state.release()
    await eventually("next picker") { presenter.presented.count == 2 }
    await settle()
    XCTAssertEqual(presenter.rowsArrivedCalls, 0)
    XCTAssertEqual(presenter.presented[1].link.exactString, "https://next.example/")
  }

  func testCloseFromPresenterSettlesOnceAndLaterActionsChangeNothing() async {
    let c = make()
    c.receive(urlString: "https://a.example/")
    c.receive(urlString: "https://b.example/")
    await eventually("picker 1") { presenter.presented.count == 1 }
    presenter.act(.close)
    await eventually("picker 2") { presenter.presented.count == 2 }
    XCTAssertEqual(presenter.closes, 1)
    XCTAssertEqual(presenter.yields, 0)
    // The second picker is open: a stale action of the first one must not touch it.
    presenter.act(.close)
    await eventually("yield") { presenter.yields == 1 }
    await settle()
    XCTAssertEqual(presenter.closes, 2)
    XCTAssertEqual(presenter.yields, 1)
    presenter.act(.close)
    presenter.act(.chooseProfile(directory: "Default"))
    await settle()
    XCTAssertEqual(presenter.closes, 2)
    XCTAssertEqual(presenter.yields, 1)
    XCTAssertTrue(chrome.launched.isEmpty)
  }

  func testHeldKeyActionSentFromRowsArrivedSettlesOnceAndQueueGoesOn() async {
    state = FakeLocalState(gated: true)
    let c = make(loadingDelay: .milliseconds(20))
    c.receive(urlString: "https://slow.example/")
    c.receive(urlString: "https://second.example/")
    await eventually("loading picker") { presenter.presented.count == 1 }
    presenter.holdDigit(2)
    state.release()
    await eventually("second picker") { presenter.presented.count == 2 }
    XCTAssertEqual(chrome.launched.count, 1)
    XCTAssertEqual(
      chrome.launched[0],
      .profile(directory: "Profile 1", link: Link(urlString: "https://slow.example/")!))
    XCTAssertEqual(presenter.closesAtRowsArrivedReturn, [1])
    XCTAssertEqual(presenter.presented[1].link.exactString, "https://second.example/")
    XCTAssertEqual(presenter.yields, 0)
    presenter.act(.close)
    await eventually("yield") { presenter.yields == 1 }
    await settle()
    XCTAssertEqual(presenter.closes, 2)
    XCTAssertEqual(presenter.yields, 1)
    XCTAssertEqual(chrome.launched.count, 1)
    XCTAssertEqual(events.names(seq: 2), [.urlArrived, .pickerShown])
  }

  // MARK: the real log (R-13)

  func testRealEventLogThroughEventPort() async throws {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("coord-log-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let log = EventLog(folder: folder)
    let c = LinkCoordinator(
      chrome: chrome, clipboard: clipboard, localState: state, rules: rules,
      events: log as EventPort, presenter: presenter)
    c.receive(urlString: "https://secret.example/private?token=abc")
    await eventually("picker") { presenter.presented.count == 1 }
    let text = try String(contentsOf: folder.appendingPathComponent("events.log"), encoding: .utf8)
    let lines = text.split(separator: "\n").map(String.init)
    XCTAssertEqual(lines.count, 2)
    XCTAssertTrue(lines[0].hasSuffix(" url-arrived seq=1"), lines[0])
    XCTAssertTrue(lines[1].hasSuffix(" picker-shown seq=1"), lines[1])
    XCTAssertFalse(text.contains("secret"))
    XCTAssertFalse(text.contains("token"))
  }

  // MARK: path rules and the denied note (A-4)

  func testPathRuleOpensWithNoPicker() async {
    rules.rules = .rules([
      Rule(match: "work.example/team/*", profile: "Profile 1", line: 1, column: 1)!
    ])
    let c = make()
    c.receive(urlString: "https://work.example/team/repo")
    await eventually("launch") { chrome.launched.count == 1 }
    XCTAssertTrue(chrome.launched[0].arguments.contains("--profile-directory=Profile 1"))
    XCTAssertTrue(presenter.presented.isEmpty)
  }

  func testPathRuleDoesNotOpenOtherPath() async {
    rules.rules = .rules([
      Rule(match: "work.example/team/*", profile: "Profile 1", line: 1, column: 1)!
    ])
    let c = make()
    c.receive(urlString: "https://work.example/other")
    await eventually("picker") { presenter.presented.count == 1 }
    XCTAssertTrue(chrome.launched.isEmpty)
  }

  func testDeniedCatalogGivesTheDeniedNote() async {
    state = FakeLocalState(catalog: .denied)
    let c = make()
    c.receive(urlString: "https://a.example/")
    await eventually("picker") { presenter.presented.count == 1 }
    XCTAssertTrue(presenter.presented[0].notes.map(\.key).contains(.pickerMessageProfilesDenied))
  }

  func testSlowReadMatchPathRuleOpensWithNoPickerOrLoading() async {
    state.delay = .milliseconds(300)
    rules.rules = .rules([
      Rule(match: "work.example/team/*", profile: "Profile 1", line: 1, column: 1)!
    ])
    let c = make()
    c.receive(urlString: "https://work.example/team/repo")
    await eventually("launch") { chrome.launched.count == 1 }
    XCTAssertTrue(presenter.presented.isEmpty)
  }

  func testSlowReadSubdomainRuleOpensWithNoPickerOrLoading() async {
    state.delay = .milliseconds(300)
    rules.rules = .rules([Rule(match: "**.work.example", profile: "Profile 1", line: 1, column: 1)!]
    )
    let c = make()
    c.receive(urlString: "https://a.b.work.example/x")
    await eventually("launch") { chrome.launched.count == 1 }
    XCTAssertTrue(presenter.presented.isEmpty)
  }
}
