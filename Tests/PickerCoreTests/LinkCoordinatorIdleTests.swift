import Foundation
import XCTest

@testable import PickerCore

@MainActor
final class LinkCoordinatorIdleTests: XCTestCase {
  var chrome: FakeChrome!
  var state: FakeLocalState!
  var presenter: FakePresenter!

  override func setUp() async throws {
    chrome = FakeChrome()
    state = FakeLocalState()
    presenter = FakePresenter()
  }

  private func make() -> LinkCoordinator {
    LinkCoordinator(
      chrome: chrome, clipboard: FakeClipboard(), localState: state, rules: FakeRules(),
      events: FakeEvents(), presenter: presenter)
  }

  func testIdleBeforeAnyLink() {
    let c = make()
    XCTAssertTrue(c.isIdle)
    XCTAssertFalse(c.hasQueuedLinks)
  }

  func testNotIdleWhileAPickerIsPresented() async {
    let c = make()
    c.receive(filePath: "/tmp/a.html")
    await eventually("picker") { self.presenter.presented.count == 1 }
    XCTAssertFalse(c.isIdle)
    XCTAssertFalse(c.hasQueuedLinks)
  }

  func testSecondLinkWaitsBehindAnOpenPicker() async {
    let c = make()
    c.receive(filePath: "/tmp/a.html")
    await eventually("picker") { self.presenter.presented.count == 1 }
    c.receive(filePath: "/tmp/b.html")
    XCTAssertFalse(c.isIdle)
    XCTAssertTrue(c.hasQueuedLinks)
  }

  func testNotIdleWhileALinkIsBeingResolved() {
    state = FakeLocalState(gated: true)
    let c = make()
    c.receive(filePath: "/tmp/a.html")
    XCTAssertFalse(c.isIdle)
    XCTAssertTrue(presenter.presented.isEmpty)
    state.release()
  }

  func testIdleAgainAfterALaunchSettlesTheLastLink() async {
    let c = make()
    c.receive(filePath: "/tmp/a.html")
    await eventually("picker") { self.presenter.presented.count == 1 }
    presenter.act(.openInChrome)
    await eventually("idle") { c.isIdle }
    XCTAssertEqual(chrome.launched.count, 1)
    XCTAssertFalse(c.hasQueuedLinks)
  }

  func testIdleAgainAfterEscSettlesTheLastLink() async {
    let c = make()
    c.receive(filePath: "/tmp/a.html")
    await eventually("picker") { self.presenter.presented.count == 1 }
    presenter.act(.close)
    await eventually("idle") { c.isIdle }
    XCTAssertTrue(chrome.launched.isEmpty)
  }
}
