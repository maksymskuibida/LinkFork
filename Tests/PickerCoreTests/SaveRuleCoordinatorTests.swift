import Foundation
import XCTest

@testable import PickerCore

/// The grant-access action and saving a rule through the writer port (C-9 A-4, H-16, H-17).
@MainActor
final class SaveRuleCoordinatorTests: XCTestCase {
  var chrome: FakeChrome!
  var clipboard: FakeClipboard!
  var state: FakeLocalState!
  var rules: FakeRules!
  var events: FakeEvents!
  var presenter: FakePresenter!
  var writer: FakeWriter!
  var system: FakeSystem!

  let url = "https://code.example/team/repo"

  override func setUp() async throws {
    chrome = FakeChrome()
    clipboard = FakeClipboard()
    state = FakeLocalState()
    rules = FakeRules()
    events = FakeEvents()
    presenter = FakePresenter()
    writer = FakeWriter()
    system = FakeSystem()
  }

  func make(
    events: EventPort? = nil, writer: RulesWriterPort?? = .some(nil),
    system: SystemPort?? = .some(nil)
  ) -> LinkCoordinator {
    LinkCoordinator(
      chrome: chrome, clipboard: clipboard, localState: state, rules: rules,
      events: events ?? self.events, presenter: presenter,
      writer: writer ?? self.writer, system: system ?? self.system)
  }

  func saved(_ match: String, _ profile: String) -> SaveOutcome {
    .saved(.rules([Rule(match: match, profile: profile, line: 1, column: 1)!]))
  }

  func openPicker(_ c: LinkCoordinator) async {
    c.receive(urlString: url)
    await eventually("picker") { presenter.presented.count == 1 }
  }

  // MARK: grant access

  func testGrantAccessOpensSettingsOnceAndDropsTheLink() async {
    state = FakeLocalState(catalog: .denied)
    let c = make(system: .some(system))
    await openPicker(c)
    presenter.act(.grantAccess)
    await settle()
    XCTAssertEqual(system.opened, 1)
    XCTAssertTrue(chrome.launched.isEmpty)
    XCTAssertEqual(presenter.yields, 0)
    XCTAssertEqual(presenter.closes, 1)
    XCTAssertEqual(events.names, [.urlArrived, .pickerShown, .accessSettingsOpened])
  }

  func testGrantAccessWithNoSystemPortStillSettlesAndCloses() async {
    let c = make()
    await openPicker(c)
    presenter.act(.grantAccess)
    await settle()
    XCTAssertEqual(presenter.closes, 1)
    XCTAssertEqual(presenter.yields, 0)
  }

  func testOpenSaveRuleIsIgnored() async {
    let c = make(writer: .some(writer))
    await openPicker(c)
    presenter.act(.openSaveRule)
    await settle()
    XCTAssertEqual(presenter.closes, 0)
    XCTAssertTrue(writer.calls.isEmpty)
    presenter.act(.close)
    await settle()
    XCTAssertEqual(presenter.closes, 1)
  }

  // MARK: save rule

  func testSavedLaunchesTheChosenDirectoryOnceAndCloses() async {
    writer.outcome = saved("code.example", "Profile 1")
    let c = make(writer: .some(writer))
    await openPicker(c)
    presenter.act(.saveRule(match: "code.example", directory: "Profile 1"))
    await settle()
    XCTAssertEqual(writer.calls.count, 1)
    XCTAssertEqual(writer.calls[0].match, "code.example")
    XCTAssertEqual(writer.calls[0].profile, "Profile 1")
    XCTAssertEqual(chrome.launched.count, 1)
    XCTAssertTrue(chrome.launched[0].arguments.contains("--profile-directory=Profile 1"))
    XCTAssertEqual(presenter.closes, 1)
    XCTAssertTrue(presenter.saveFailures.isEmpty)
    XCTAssertEqual(presenter.yields, 0)
    XCTAssertEqual(events.names, [.urlArrived, .pickerShown, .ruleSaved])
  }

  func testEveryFailureLeavesThePickerOpenAndLaterCloseDropsTheLink() async {
    let failures: [SaveOutcome] = [
      .fileBroken(line: 2, column: 3), .tooLarge, .writeFailed, .notConfirmed,
    ]
    for outcome in failures {
      setUpFresh()
      writer.outcome = outcome
      let c = make(writer: .some(writer))
      await openPicker(c)
      presenter.act(.saveRule(match: "code.example", directory: "Profile 1"))
      await settle()
      XCTAssertTrue(chrome.launched.isEmpty, "\(outcome)")
      XCTAssertEqual(presenter.saveFailures, [outcome])
      XCTAssertEqual(presenter.closes, 0)
      presenter.act(.close)
      await settle()
      XCTAssertEqual(presenter.closes, 1)
      XCTAssertEqual(presenter.yields, 1)
      XCTAssertEqual(presenter.saveFailures, [outcome])
    }
  }

  func testAfterAFailureTheUserMaySaveAgain() async {
    writer.outcome = .writeFailed
    let c = make(writer: .some(writer))
    await openPicker(c)
    presenter.act(.saveRule(match: "code.example", directory: "Profile 1"))
    await settle()
    writer.outcome = saved("code.example", "Profile 1")
    presenter.act(.saveRule(match: "code.example", directory: "Profile 1"))
    await settle()
    XCTAssertEqual(presenter.saveFailures, [.writeFailed])
    XCTAssertEqual(chrome.launched.count, 1)
    XCTAssertEqual(presenter.closes, 1)
  }

  func testNoWriterGivesWriteFailed() async {
    let c = make()
    await openPicker(c)
    presenter.act(.saveRule(match: "code.example", directory: "Profile 1"))
    await settle()
    XCTAssertEqual(presenter.saveFailures, [.writeFailed])
    XCTAssertTrue(chrome.launched.isEmpty)
    XCTAssertEqual(presenter.closes, 0)
  }

  func testSavedButMoreSpecificRuleForAnotherProfileGivesNotConfirmed() async {
    writer.outcome = .saved(
      .rules([
        Rule(match: "code.example", profile: "Profile 1", line: 1, column: 1)!,
        Rule(match: "code.example/team/*", profile: "Default", line: 2, column: 1)!,
      ]))
    let c = make(writer: .some(writer))
    await openPicker(c)
    presenter.act(.saveRule(match: "code.example", directory: "Profile 1"))
    await settle()
    XCTAssertEqual(presenter.saveFailures, [.notConfirmed])
    XCTAssertTrue(chrome.launched.isEmpty)
    XCTAssertEqual(presenter.closes, 0)
    presenter.act(.close)
    await settle()
    XCTAssertEqual(presenter.closes, 1)
  }

  func testSaveWorksOnAPickerThatStartedLoading() async {
    state = FakeLocalState(gated: true)
    writer.outcome = saved("code.example", "Profile 1")
    let c = make(writer: .some(writer))
    await openPicker(c)
    state.release()
    await eventually("rows") { presenter.rowsArrivedCalls == 1 }
    presenter.act(.saveRule(match: "code.example", directory: "Profile 1"))
    await settle()
    XCTAssertEqual(chrome.launched.count, 1)
    XCTAssertEqual(presenter.closes, 1)
  }

  // MARK: log lines (D-18)

  func testLogLinesHoldNoUrlAndNoPattern() async throws {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("save-rule-log-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let log = EventLog(folder: folder)
    writer.outcome = saved("code.example", "Profile 1")
    let c = make(events: log, writer: .some(writer), system: .some(system))
    await openPicker(c)
    presenter.act(.saveRule(match: "code.example", directory: "Profile 1"))
    await settle()
    let text = try String(contentsOf: folder.appendingPathComponent("events.log"), encoding: .utf8)
    XCTAssertTrue(text.contains(" rule-saved seq=1"), text)
    XCTAssertFalse(text.contains("code.example"))
    XCTAssertFalse(text.contains("Profile"))
    XCTAssertFalse(text.contains("https"))
  }

  func testAccessSettingsLogLineHoldsNoUrl() async throws {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("grant-log-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let log = EventLog(folder: folder)
    let c = make(events: log, system: .some(system))
    await openPicker(c)
    presenter.act(.grantAccess)
    await settle()
    let text = try String(contentsOf: folder.appendingPathComponent("events.log"), encoding: .utf8)
    XCTAssertTrue(text.contains(" access-settings-opened seq=1"), text)
    XCTAssertFalse(text.contains("code.example"))
  }

  private func setUpFresh() {
    chrome = FakeChrome()
    clipboard = FakeClipboard()
    state = FakeLocalState()
    events = FakeEvents()
    presenter = FakePresenter()
    writer = FakeWriter()
  }
}
