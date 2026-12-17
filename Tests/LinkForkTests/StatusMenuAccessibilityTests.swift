import AppKit
import XCTest

@testable import LinkFork

@MainActor
private final class NoWelcomeA11y: WelcomeShowing {
  func show() {}
}

@MainActor
final class StatusMenuAccessibilityTests: XCTestCase {
  private var saved: Bundle!
  override func setUpWithError() throws {
    saved = L10n.bundle
    let path = FileManager.default.currentDirectoryPath + "/Resources"
    L10n.bundle = try XCTUnwrap(Bundle(path: path))
  }
  override func tearDown() { L10n.bundle = saved }

  func testStatusButtonHasTheCatalogDescription() throws {
    let status = StatusMenu(system: FakeSystemIntegration(), welcome: NoWelcomeA11y())
    let expected = L10n.string(.statusA11yIcon)
    XCTAssertFalse(expected.isEmpty)
    let button = try XCTUnwrap(status.statusItem.button)
    XCTAssertEqual(button.accessibilityLabel(), expected)
    XCTAssertEqual(button.image?.accessibilityDescription, expected)
    XCTAssertEqual(button.image?.isTemplate, true)
  }

  func testQuitItemHasCatalogTitleAndCommandQ() throws {
    let status = StatusMenu(system: FakeSystemIntegration(), welcome: NoWelcomeA11y())
    let quit = try XCTUnwrap(status.menu.items.last)
    XCTAssertEqual(quit.title, L10n.string(.statusMenuQuit))
    XCTAssertFalse(quit.title.isEmpty)
    XCTAssertEqual(quit.keyEquivalent, "q")
    XCTAssertEqual(quit.keyEquivalentModifierMask, .command)
    XCTAssertEqual(quit.action, #selector(NSApplication.terminate(_:)))
  }

  func testDefaultAndWelcomeItemsFollowS2OrderAndAreLabelled() throws {
    let status = StatusMenu(system: FakeSystemIntegration(), welcome: NoWelcomeA11y())
    status.menuNeedsUpdate(status.menu)
    let items = status.menu.items
    XCTAssertEqual(items.count, 7)
    XCTAssertEqual(items[3].title, L10n.string(.statusMenuMakeDefault))
    XCTAssertEqual(items[4].title, L10n.string(.statusMenuWelcome))
    XCTAssertTrue(items[5].isSeparatorItem)
    XCTAssertEqual(items[6].title, L10n.string(.statusMenuQuit))
  }
}
