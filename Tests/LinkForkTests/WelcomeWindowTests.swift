import AppKit
import PickerCore
import XCTest

@testable import LinkFork

/// Answers each `read()` with the next catalog of the list (the last one repeats) and counts the reads.
final class FakeWelcomeLocalState: LocalStatePort {
  var catalogs: [ProfileCatalog]
  private(set) var reads = 0
  init(_ catalogs: [ProfileCatalog]) { self.catalogs = catalogs }

  func read() async -> (ProfileCatalog, [String: Data]) {
    let i = min(reads, catalogs.count - 1)
    reads += 1
    return (catalogs[i], [:])
  }
  func isProfileFolder(_ name: String) -> Bool { true }
}

@MainActor
final class FakeWelcomeRules: RulesFileOpening {
  var rulesPath = URL(fileURLWithPath: "/tmp/linkfork-test/rules.json")
  var error: Error?
  private(set) var opens = 0
  func open() -> Error? {
    opens += 1
    return error
  }
  func reveal() -> Error? { nil }
}

func welcomeProfiles(_ n: Int) -> ProfileCatalog {
  .profiles(
    (0..<n).map {
      Profile(directory: "P\($0)", name: "n\($0)", colorARGB: nil, pictureFileName: nil)
    })
}

@MainActor
class WelcomeTestCase: XCTestCase {
  private var saved: Bundle!
  override func setUpWithError() throws {
    saved = L10n.bundle
    let path = FileManager.default.currentDirectoryPath + "/Resources"
    L10n.bundle = try XCTUnwrap(Bundle(path: path))
  }
  override func tearDown() { L10n.bundle = saved }

  func suite() -> (UserDefaults, String) {
    let name = "welcome-test-" + UUID().uuidString
    return (UserDefaults(suiteName: name)!, name)
  }

  func environment(testInstance: Bool) -> AppEnvironment {
    AppEnvironment(
      environment: testInstance ? ["LINKFORK_SUPPORT_DIR": "/tmp/linkfork-welcome-test"] : [:],
      home: URL(fileURLWithPath: "/tmp/linkfork-welcome-home"))
  }

  func makeController(
    testInstance: Bool = false, system: FakeSystemIntegration = FakeSystemIntegration(),
    localState: FakeWelcomeLocalState = FakeWelcomeLocalState([welcomeProfiles(2)]),
    rules: FakeWelcomeRules? = nil, defaults: UserDefaults,
    announce: @escaping WelcomeWindowController.Announce = { _, _ in },
    rulesAlert: @escaping (Error, URL) -> Void = { _, _ in }
  ) -> WelcomeWindowController {
    WelcomeWindowController(
      environment: environment(testInstance: testInstance), system: system,
      localState: localState, rules: rules ?? FakeWelcomeRules(), defaults: defaults,
      announce: announce,
      showRulesAlert: rulesAlert)
  }
}

final class WelcomeWindowTests: WelcomeTestCase {
  func testFourCardsInOrderForEveryState() {
    let accessStates: [WelcomeAccess] = [
      .checking, .readable(3), .denied, .unreadable, .chromeNotFound,
    ]
    for isDefault in [false, true] {
      for access in accessStates {
        let cards = WelcomeCard.cards(for: WelcomeState(isDefault: isDefault, access: access))
        XCTAssertEqual(cards.map(\.number), [1, 2, 3, 4])
        XCTAssertEqual(
          cards.map(\.title),
          [
            L10n.string(.welcomeStepDefaultTitle), L10n.string(.welcomeStepPickerTitle),
            L10n.string(.welcomeStepAccessTitle), L10n.string(.welcomeStepRulesTitle),
          ])
        XCTAssertEqual(cards[0].stateLine, isDefault ? "LinkFork is the default browser." : nil)
        XCTAssertEqual(cards[0].buttons, isDefault ? [] : [.makeDefault])
        XCTAssertNil(cards[1].stateLine)
        XCTAssertEqual(cards[1].buttons, [])
        XCTAssertEqual(cards[3].buttons, [.openRules])
      }
    }
  }

  func testButtonSetOfEachAccessState() {
    func access(_ a: WelcomeAccess) -> WelcomeCard {
      WelcomeCard.cards(for: WelcomeState(access: a))[2]
    }
    XCTAssertEqual(access(.checking).buttons, [])
    XCTAssertEqual(access(.checking).symbol, .progress)
    XCTAssertEqual(access(.readable(3)).buttons, [])
    XCTAssertEqual(access(.readable(3)).stateLine, "Profiles found: 3")
    XCTAssertEqual(access(.readable(3)).tone, .good)
    XCTAssertEqual(access(.denied).buttons, [.openPrivacy, .checkAgain])
    XCTAssertEqual(access(.denied).tone, .attention)
    XCTAssertEqual(access(.unreadable).buttons, [.checkAgain])
    XCTAssertEqual(access(.chromeNotFound).buttons, [.checkAgain])
  }

  func testEachButtonCallsItsIntegrationOnce() async {
    let (defaults, _) = suite()
    let system = FakeSystemIntegration()
    let rules = FakeWelcomeRules()
    let controller = makeController(system: system, rules: rules, defaults: defaults)
    controller.loadWindow()
    await controller.readTask?.value
    system.calls = []
    controller.model.perform(.openPrivacy)
    XCTAssertEqual(system.calls, [.openAccessSettings])
    system.calls = []
    controller.model.perform(.openRules)
    XCTAssertEqual(rules.opens, 1)
    XCTAssertEqual(system.calls, [])
    system.calls = []
    controller.model.perform(.makeDefault)
    XCTAssertEqual(system.calls.filter { $0 == .makeDefault }.count, 1)
    let state = FakeWelcomeLocalState([.denied, welcomeProfiles(1)])
    let again = makeController(localState: state, defaults: defaults)
    again.loadWindow()
    await again.readTask?.value
    XCTAssertEqual(state.reads, 1)
    again.model.perform(.checkAgain)
    await again.readTask?.value
    XCTAssertEqual(state.reads, 2)
    XCTAssertEqual(again.model.state.access, .readable(1))
  }

  func testStaleReadDoesNotOverwriteChromeNotFound() async {
    let (defaults, _) = suite()
    let system = FakeSystemIntegration()
    let controller = makeController(
      system: system, localState: FakeWelcomeLocalState([welcomeProfiles(2)]), defaults: defaults)
    controller.loadWindow()
    let stale = controller.readTask
    system.chromeState = false
    controller.refresh()
    await stale?.value
    await Task.yield()
    XCTAssertEqual(controller.model.state.access, .chromeNotFound)
  }

  func testRulesCreateFailedShowsItsAlert() {
    let (defaults, _) = suite()
    struct Boom: Error {}
    let rules = FakeWelcomeRules()
    rules.error = Boom()
    var shown: [URL] = []
    let controller = makeController(
      rules: rules, defaults: defaults, rulesAlert: { _, url in shown.append(url) })
    controller.model.perform(.openRules)
    XCTAssertEqual(shown, [rules.rulesPath])
  }

  func testTestInstanceNeverWritesTheDefaultsKey() {
    let (defaults, name) = suite()
    defer { defaults.removePersistentDomain(forName: name) }
    let controller = makeController(testInstance: true, defaults: defaults)
    controller.loadWindow()
    controller.window?.performClose(nil)
    XCTAssertNil(controller.window)
    XCTAssertNil(defaults.object(forKey: WelcomeWindowController.shownKey))
  }

  func testEscapeClosesAndSetsTheKey() throws {
    let (defaults, name) = suite()
    defer { defaults.removePersistentDomain(forName: name) }
    let controller = makeController(defaults: defaults)
    controller.loadWindow()
    let window = try XCTUnwrap(controller.window)
    XCTAssertFalse(defaults.bool(forKey: WelcomeWindowController.shownKey))
    window.cancelOperation(nil)
    XCTAssertTrue(defaults.bool(forKey: WelcomeWindowController.shownKey))
    XCTAssertNil(controller.window)
  }

  func testCommandWClosesAndSetsTheKey() throws {
    let (defaults, name) = suite()
    defer { defaults.removePersistentDomain(forName: name) }
    let controller = makeController(defaults: defaults)
    controller.loadWindow()
    let window = try XCTUnwrap(controller.window)
    let event = try XCTUnwrap(
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
        windowNumber: window.windowNumber, context: nil, characters: "w",
        charactersIgnoringModifiers: "w", isARepeat: false, keyCode: 13))
    XCTAssertTrue(window.performKeyEquivalent(with: event))
    XCTAssertTrue(defaults.bool(forKey: WelcomeWindowController.shownKey))
    XCTAssertNil(controller.window)
  }

  func testWindowTitleIsTheWelcomeHeadingAndStaysHidden() throws {
    let (defaults, name) = suite()
    defer { defaults.removePersistentDomain(forName: name) }
    let controller = makeController(defaults: defaults)
    controller.loadWindow()
    let window = try XCTUnwrap(controller.window)
    XCTAssertFalse(window.title.isEmpty)
    XCTAssertEqual(window.title, L10n.string(.welcomeTitle))
    XCTAssertEqual(window.titleVisibility, .hidden)
  }

  func testWindowShape() throws {
    let (defaults, _) = suite()
    let controller = makeController(defaults: defaults)
    controller.loadWindow()
    let window = try XCTUnwrap(controller.window)
    XCTAssertTrue(window.styleMask.contains(.titled))
    XCTAssertTrue(window.styleMask.contains(.fullSizeContentView))
    XCTAssertFalse(window.styleMask.contains(.resizable))
    XCTAssertFalse(window.styleMask.contains(.miniaturizable))
    XCTAssertTrue(window.titlebarAppearsTransparent)
    XCTAssertEqual(window.contentView?.frame.width, 560)
    controller.loadWindow()
    XCTAssertTrue(window === controller.window)
  }

  func testDefaultFailedAlertTextsAndSettingsButton() {
    let system = FakeSystemIntegration()
    let alert = DefaultFailedAlert(system: system).makeAlert()
    XCTAssertEqual(alert.messageText, L10n.string(.statusAlertDefaultFailedTitle))
    XCTAssertEqual(alert.informativeText, L10n.string(.statusAlertDefaultFailedMessage))
    XCTAssertFalse(alert.messageText.isEmpty)
    XCTAssertEqual(
      alert.buttons.map(\.title),
      [L10n.string(.statusAlertOpenDesktopSettings), L10n.string(.statusAlertOk)])
    let handler = DefaultFailedAlert(system: system)
    handler.handle(.alertSecondButtonReturn)
    XCTAssertEqual(system.calls, [])
    handler.handle(.alertFirstButtonReturn)
    XCTAssertEqual(system.calls, [.openDefaultBrowserSettings])
  }
}
