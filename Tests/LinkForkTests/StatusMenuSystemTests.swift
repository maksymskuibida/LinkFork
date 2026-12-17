import AppKit
import PickerCore
import XCTest

@testable import LinkFork

@MainActor
private final class SpyWelcome: WelcomeShowing {
  var shown = 0
  func show() { shown += 1 }
}

@MainActor
final class StatusMenuSystemTests: XCTestCase {
  private var saved: Bundle!
  private var menus: [StatusMenu] = []

  override func setUpWithError() throws {
    saved = L10n.bundle
    let path = FileManager.default.currentDirectoryPath + "/Resources"
    L10n.bundle = try XCTUnwrap(Bundle(path: path))
  }

  override func tearDown() {
    menus = []
    L10n.bundle = saved
  }

  private func make(
    _ system: FakeSystemIntegration, welcome: SpyWelcome? = nil,
    failed: @escaping (Error) -> Void = { _ in }
  ) -> StatusMenu {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let env = AppEnvironment(environment: ["LINKFORK_SUPPORT_DIR": folder.path], home: folder)
    let menu = StatusMenu(
      environment: env, system: system, welcome: welcome ?? SpyWelcome(), showDefaultFailed: failed)
    menus.append(menu)
    menu.menuNeedsUpdate(menu.menu)
    return menu
  }

  func testNotDefaultShowsEnabledMakeDefault() {
    let menu = make(FakeSystemIntegration())
    let item = menu.menu.items[3]
    XCTAssertEqual(item.title, L10n.string(.statusMenuMakeDefault))
    XCTAssertTrue(item.isEnabled)
    XCTAssertNotEqual(item.state, .on)
  }

  func testDefaultShowsCheckedDisabledItem() {
    let fake = FakeSystemIntegration()
    fake.defaultState = true
    let item = make(fake).menu.items[3]
    XCTAssertEqual(item.title, L10n.string(.statusMenuIsDefault))
    XCTAssertFalse(item.isEnabled)
    XCTAssertEqual(item.state, .on)
  }

  func testOrderAndOneReadPerOpen() {
    let fake = FakeSystemIntegration()
    let menu = make(fake)
    fake.calls = []
    menu.menuNeedsUpdate(menu.menu)
    XCTAssertEqual(fake.calls, [.isDefaultBrowser])
    let titles = menu.menu.items.map { $0.isSeparatorItem ? "-" : $0.title }
    XCTAssertEqual(
      titles,
      [
        L10n.string(.statusMenuOpenRules), L10n.string(.statusMenuShowRulesInFinder), "-",
        L10n.string(.statusMenuMakeDefault), L10n.string(.statusMenuWelcome), "-",
        L10n.string(.statusMenuQuit),
      ])
  }

  func testMakeDefaultCallsTheFakeOnce() {
    let fake = FakeSystemIntegration()
    var failures = 0
    let menu = make(fake) { _ in failures += 1 }
    fake.calls = []
    menu.menu.performActionForItem(at: 3)
    XCTAssertEqual(fake.calls, [.makeDefault])
    XCTAssertEqual(failures, 0)
  }

  func testFailingFakeLeadsToTheAlertPath() {
    let fake = FakeSystemIntegration()
    fake.error = SystemRequestFailed()
    var failures: [Error] = []
    let menu = make(fake) { failures.append($0) }
    menu.menu.performActionForItem(at: 3)
    XCTAssertEqual(failures.count, 1)
    XCTAssertTrue(failures.first is SystemRequestFailed)
  }

  func testWelcomeCallsTheController() {
    let welcome = SpyWelcome()
    let menu = make(FakeSystemIntegration(), welcome: welcome)
    menu.menu.performActionForItem(at: 4)
    XCTAssertEqual(welcome.shown, 1)
  }

  func testNewTitlesEqualTheirCatalogValues() throws {
    let strings = try XCTUnwrap(
      NSDictionary(
        contentsOfFile: FileManager.default.currentDirectoryPath
          + "/Resources/en.lproj/Localizable.strings") as? [String: String])
    for key in [L10nKey.statusMenuMakeDefault, .statusMenuIsDefault, .statusMenuWelcome] {
      XCTAssertEqual(L10n.string(key), strings[key.rawValue], key.rawValue)
      XCTAssertFalse(L10n.string(key).isEmpty)
    }
  }
}
