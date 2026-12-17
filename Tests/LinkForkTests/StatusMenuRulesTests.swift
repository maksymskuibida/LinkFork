import AppKit
import PickerCore
import XCTest

@testable import LinkFork

@MainActor
private final class FakeActions: RulesFileOpening {
  let rulesPath: URL
  var failure: Error?
  var opened = 0
  var revealed = 0
  init(path: URL) { rulesPath = path }
  func open() -> Error? {
    opened += 1
    return failure
  }
  func reveal() -> Error? {
    revealed += 1
    return failure
  }
}

@MainActor
private final class NoWelcome: WelcomeShowing {
  func show() {}
}

@MainActor
final class StatusMenuRulesTests: XCTestCase {
  private var saved: Bundle!
  private var folder: URL!
  private var environment: AppEnvironment!
  private var statusMenus: [StatusMenu] = []

  override func setUpWithError() throws {
    saved = L10n.bundle
    let path = FileManager.default.currentDirectoryPath + "/Resources"
    L10n.bundle = try XCTUnwrap(Bundle(path: path))
    folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    environment = AppEnvironment(
      environment: ["LINKFORK_SUPPORT_DIR": folder.path], home: folder)
  }

  override func tearDown() {
    statusMenus = []
    L10n.bundle = saved
    try? FileManager.default.removeItem(at: folder)
  }

  private func make(
    actions: FakeActions? = nil, alert: @escaping (Error, URL) -> Void = { _, _ in }
  ) -> StatusMenu {
    let menu = StatusMenu(
      environment: environment, actions: actions ?? FakeActions(path: environment.rulesPath),
      showAlert: alert, system: FakeSystemIntegration(), welcome: NoWelcome())
    statusMenus.append(menu)
    return menu
  }

  private func titles(_ menu: StatusMenu) -> [String] {
    menu.menuNeedsUpdate(menu.menu)
    return menu.menu.items.map { $0.isSeparatorItem ? "-" : $0.title }
  }

  func testNoFileHoldsTheEntriesOfS2AndNoError() {
    let menu = make()
    XCTAssertEqual(
      titles(menu),
      [
        L10n.string(.statusMenuOpenRules), L10n.string(.statusMenuShowRulesInFinder), "-",
        L10n.string(.statusMenuMakeDefault), L10n.string(.statusMenuWelcome), "-",
        L10n.string(.statusMenuQuit),
      ])
    XCTAssertEqual(menu.menu.items[0].keyEquivalent, ",")
    XCTAssertEqual(menu.menu.items[0].keyEquivalentModifierMask, .command)
    XCTAssertFalse(
      menu.menu.items.map(\.title).contains { $0.contains(L10n.string(.statusMenuRulesError)) })
  }

  func testBrokenFileShowsTheErrorFirstWithLineAndColumnThenItIsGoneWhenFixed() throws {
    let menu = make()
    try Data("{ nope".utf8).write(to: environment.rulesPath)
    menu.menuNeedsUpdate(menu.menu)
    let first = try XCTUnwrap(menu.menu.items.first)
    guard case .broken(let line, let column, _) = RulesFileStore(environment: environment).load()
    else {
      return XCTFail("the file should be broken")
    }
    XCTAssertTrue(first.title.hasPrefix(L10n.string(.statusMenuRulesError)))
    XCTAssertTrue(first.title.contains(L10n.string(.statusMenuRulesErrorDetail, line, column)))
    XCTAssertTrue(menu.menu.items[1].isSeparatorItem)
    XCTAssertEqual(menu.menu.items.count, 9)

    try Data("{\"rules\": []}".utf8).write(to: environment.rulesPath)
    XCTAssertEqual(titles(menu).count, 7)
    XCTAssertFalse(
      menu.menu.items.contains { $0.title.contains(L10n.string(.statusMenuRulesError)) })
  }

  func testChoosingTheErrorItemOpensTheRulesFile() throws {
    let fake = FakeActions(path: environment.rulesPath)
    let menu = make(actions: fake)
    try Data("{ nope".utf8).write(to: environment.rulesPath)
    menu.menuNeedsUpdate(menu.menu)
    menu.menu.performActionForItem(at: 0)
    XCTAssertEqual(fake.opened, 1)
  }

  func testAFailingActionShowsTheAlertWithTheError() {
    let fake = FakeActions(path: environment.rulesPath)
    fake.failure = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)
    var shown: [(Error, URL)] = []
    let menu = make(actions: fake) { shown.append(($0, $1)) }
    menu.menuNeedsUpdate(menu.menu)
    menu.menu.performActionForItem(at: 0)
    menu.menu.performActionForItem(at: 1)
    XCTAssertEqual(fake.opened, 1)
    XCTAssertEqual(fake.revealed, 1)
    XCTAssertEqual(shown.count, 2)
    XCTAssertEqual(shown.first?.1, environment.rulesPath)
  }

  func testASucceedingActionShowsNoAlert() {
    var shown = 0
    let menu = make { _, _ in shown += 1 }
    menu.menuNeedsUpdate(menu.menu)
    menu.menu.performActionForItem(at: 0)
    XCTAssertEqual(shown, 0)
  }

  func testEveryCatalogValueIsNonEmpty() {
    for key in [
      L10nKey.statusMenuRulesError, .statusMenuOpenRules, .statusMenuShowRulesInFinder,
      .statusMenuQuit,
      .statusAlertRulesCreateFailedTitle, .statusAlertOk,
    ] {
      XCTAssertFalse(L10n.string(key).isEmpty, key.rawValue)
    }
  }
}
