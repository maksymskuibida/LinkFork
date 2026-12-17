import Foundation
import XCTest

@testable import PickerCore

/// Probe p1: with Chrome not found and a slow Local State read, the loading picker must not offer incognito (R-8, R-10).
@MainActor
final class ProbeChromeAbsentLoadingTests: XCTestCase {
  func testProbeP1CommandShiftNInLoadingPickerWithChromeAbsentStartsNothing() async {
    let chrome = FakeChrome()
    chrome.found = false
    let state = FakeLocalState(gated: true)
    let presenter = FakePresenter()
    let c = LinkCoordinator(
      chrome: chrome, clipboard: FakeClipboard(), localState: state, rules: FakeRules(),
      events: FakeEvents(), presenter: presenter, loadingDelay: .milliseconds(20))
    c.receive(filePath: "/tmp/page.html")
    await eventually("loading picker") { presenter.presented.count == 1 }
    var model = presenter.presented[0]
    XCTAssertTrue(model.isLoading)
    model.keyTime = 0
    let action = PickerKeys.handle(
      KeyEvent(key: .commandShiftN, isARepeat: false, timestamp: 1), model: &model)
    XCTAssertEqual(action, .nothing, "Cmd+Shift+N acts on an incognito row that S-1 hides when Chrome is not found")
    XCTAssertFalse(model.rows.contains { $0.kind == .incognito }, "loading rows hold the incognito row with Chrome absent")
    presenter.act(action)
    await settle()
    XCTAssertTrue(chrome.launched.isEmpty, "a process was started with Chrome absent")
    XCTAssertEqual(presenter.closes, 0, "the picker closed")
    state.release()
  }
}
