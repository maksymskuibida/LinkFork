import Foundation
import XCTest

@testable import PickerCore

/// C-24, R-28: the coordinator hands the launcher the seq of the link it runs, and the
/// open-in-Chrome choice reaches the launcher when the profiles cannot be read (finding F-179).
@MainActor
final class LaunchSeqTests: XCTestCase {
  private var chrome: FakeChrome!
  private var state: FakeLocalState!
  private var rules: FakeRules!
  private var events: FakeEvents!
  private var presenter: FakePresenter!

  override func setUp() async throws {
    chrome = FakeChrome()
    state = FakeLocalState()
    rules = FakeRules()
    events = FakeEvents()
    presenter = FakePresenter()
  }

  private func make() -> LinkCoordinator {
    LinkCoordinator(
      chrome: chrome, clipboard: FakeClipboard(), localState: state, rules: rules,
      events: events, presenter: presenter, loadingDelay: .milliseconds(150))
  }

  /// The seq of the n-th `url-arrived` line, the link's own.
  private func arrivedSeq(_ index: Int) -> Int? {
    let arrived = events.lines.filter { $0.event == .urlArrived }
    return index < arrived.count ? arrived[index].seq : nil
  }

  func testProfileChosenInThePickerReachesChromeWithTheLinksSeq() async throws {
    let c = make()
    c.receive(urlString: "https://a.example/")
    c.receive(urlString: "https://b.example/")
    await eventually("first picker") { presenter.presented.count == 1 }
    presenter.act(.close)
    await eventually("second picker") { presenter.presented.count == 2 }
    presenter.act(.chooseProfile(directory: "Profile 1"))
    await eventually("launch") { chrome.launched.count == 1 }
    let link = try XCTUnwrap(Link(urlString: "https://b.example/"))
    XCTAssertEqual(chrome.launched, [.profile(directory: "Profile 1", link: link)])
    XCTAssertEqual(chrome.seqs, [try XCTUnwrap(arrivedSeq(1))])
    XCTAssertEqual(chrome.seqs, [2])
  }

  func testLinkSentByARuleReachesChromeWithTheLinksSeq() async throws {
    rules.rules = .rules([Rule(match: "work.example", profile: "Profile 1", line: 1, column: 1)!])
    let c = make()
    c.receive(urlString: "https://other.example/")
    c.receive(urlString: "https://work.example/x")
    await eventually("picker") { presenter.presented.count == 1 }
    presenter.act(.close)
    await eventually("rule launch") { chrome.launched.count == 1 }
    XCTAssertEqual(chrome.seqs, [try XCTUnwrap(arrivedSeq(1))])
    XCTAssertEqual(chrome.seqs, [2])
    XCTAssertEqual(events.names(seq: 2), [.urlArrived, .ruleMatched])
  }

  func testIncognitoChoiceReachesChromeWithTheLinksSeq() async throws {
    let c = make()
    c.receive(urlString: "https://a.example/")
    await eventually("picker") { presenter.presented.count == 1 }
    presenter.act(.incognito)
    await eventually("launch") { chrome.launched.count == 1 }
    let link = try XCTUnwrap(Link(urlString: "https://a.example/"))
    XCTAssertEqual(chrome.launched, [.incognito(link: link)])
    XCTAssertEqual(chrome.seqs, [try XCTUnwrap(arrivedSeq(0))])
  }

  func testOpenInChromeWithUnreadableLocalStateReachesChromeWithTheLinksSeq() async throws {
    state = FakeLocalState(catalog: .unreadable)
    try await checkOpenInChrome()
  }

  func testOpenInChromeWithDeniedLocalStateReachesChromeWithTheLinksSeq() async throws {
    state = FakeLocalState(catalog: .denied)
    try await checkOpenInChrome()
  }

  private func checkOpenInChrome() async throws {
    let c = make()
    c.receive(urlString: "https://a.example/")
    c.receive(urlString: "https://b.example/")
    await eventually("first picker") { presenter.presented.count == 1 }
    presenter.act(.close)
    await eventually("second picker") { presenter.presented.count == 2 }
    presenter.act(.openInChrome)
    await eventually("launch") { chrome.launched.count == 1 }
    let link = try XCTUnwrap(Link(urlString: "https://b.example/"))
    XCTAssertEqual(chrome.launched, [.open(link: link)])
    XCTAssertEqual(chrome.seqs, [try XCTUnwrap(arrivedSeq(1))])
    XCTAssertEqual(chrome.seqs, [2])
  }
}
