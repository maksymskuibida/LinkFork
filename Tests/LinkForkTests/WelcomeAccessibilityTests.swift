import AppKit
import PickerCore
import SwiftUI
import XCTest

@testable import LinkFork

final class WelcomeAccessibilityTests: WelcomeTestCase {
  private func host(_ state: WelcomeState) -> NSHostingView<WelcomeView> {
    PickerHost.enableAccessibility()
    let model = WelcomeModel(state: state, icon: NSImage(size: NSSize(width: 8, height: 8)))
    let hosting = NSHostingView(rootView: WelcomeView(model: model))
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 560, height: 700), styleMask: [.borderless],
      backing: .buffered, defer: false)
    window.contentView = hosting
    hosting.layoutSubtreeIfNeeded()
    retained.append(window)
    return hosting
  }
  private var retained: [NSWindow] = []

  private func role(_ e: Any) -> String {
    PickerAccessibilityTests.value(e, "accessibilityRole") as? String ?? ""
  }

  private let states: [WelcomeState] = [
    WelcomeState(isDefault: false, access: .checking),
    WelcomeState(isDefault: true, access: .readable(3)),
    WelcomeState(isDefault: false, access: .denied),
    WelcomeState(isDefault: true, access: .unreadable),
    WelcomeState(isDefault: false, access: .chromeNotFound),
  ]

  func testEveryCardAndButtonCarriesItsCatalogLabel() {
    for state in states {
      let labels = Set(PickerAccessibilityTests.labels(in: host(state)))
      for card in WelcomeCard.cards(for: state) {
        XCTAssertFalse(card.accessibilityLabel.isEmpty)
        XCTAssertTrue(
          labels.contains(card.accessibilityLabel), "\(card.accessibilityLabel) in \(labels)")
        for button in card.buttons {
          XCTAssertFalse(button.title.isEmpty)
          XCTAssertTrue(labels.contains(button.title), "\(button.title) in \(labels)")
        }
      }
      XCTAssertTrue(labels.contains(L10n.string(.welcomeButtonDone)))
      XCTAssertTrue(labels.contains(L10n.string(.welcomeA11yIcon)))
    }
  }

  func testCardLabelsHoldNumberTitleAndStateLine() {
    let cards = WelcomeCard.cards(for: WelcomeState(isDefault: true, access: .denied))
    XCTAssertEqual(
      cards[0].accessibilityLabel, "Step 1, Default browser, LinkFork is the default browser.")
    XCTAssertEqual(cards[1].accessibilityLabel, "Step 2, Using the picker")
    XCTAssertTrue(cards[2].accessibilityLabel.hasPrefix("Step 3, Profile access, macOS blocked"))
    XCTAssertEqual(cards[3].accessibilityLabel, "Step 4, Rules")
  }

  func testEachCardIsAGroupHoldingItsButtons() {
    for state in states {
      let hosting = host(state)
      let all = PickerAccessibilityTests.elements(in: hosting)
      for card in WelcomeCard.cards(for: state) {
        let group = all.first { PickerAccessibilityTests.label(of: $0) == card.accessibilityLabel }
        XCTAssertNotNil(group, card.accessibilityLabel)
        guard let group else { continue }
        XCTAssertEqual(role(group), "AXGroup", card.accessibilityLabel)
        let children = Array(PickerAccessibilityTests.elements(in: group).dropFirst())
        let childLabels = children.map(PickerAccessibilityTests.label(of:))
        for button in card.buttons {
          XCTAssertTrue(childLabels.contains(button.title), "\(button.title) in \(childLabels)")
        }
        // The state symbol is hidden: no child is an image.
        XCTAssertFalse(children.contains { role($0) == "AXImage" }, "\(children.map(role))")
      }
    }
  }

  func testPickerCardShowsNumberTwoNeverAnInformationSymbol() {
    for state in states {
      let picker = WelcomeCard.cards(for: state)[1]
      XCTAssertEqual(picker.symbol, .number(2))
      XCTAssertNil(picker.stateLine)
      XCTAssertEqual(picker.buttons, [])
    }
  }

  // MARK: announcements

  private final class Recorder {
    var lines: [(String, NSAccessibilityPriorityLevel)] = []
  }

  @MainActor func testChangeFromCheckingToReadableAnnouncesOnce() async {
    let (defaults, _) = suite()
    let rec = Recorder()
    let controller = makeController(
      localState: FakeWelcomeLocalState([welcomeProfiles(3)]), defaults: defaults,
      announce: { rec.lines.append(($0, $1)) })
    controller.loadWindow()
    XCTAssertEqual(controller.model.state.access, .checking)
    XCTAssertEqual(rec.lines.count, 0, "the first state read announces nothing")
    controller.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
    await controller.readTask?.value
    XCTAssertEqual(controller.model.state.access, .readable(3))
    XCTAssertEqual(rec.lines.map(\.0), ["Profiles found: 3"])
    XCTAssertEqual(rec.lines.map(\.1), [.medium])
    controller.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
    await controller.readTask?.value
    XCTAssertEqual(rec.lines.count, 1, "an unchanged line is not announced again")
  }

  @MainActor func testCheckAgainFromDeniedToReadableAnnouncesOnce() async {
    let (defaults, _) = suite()
    let rec = Recorder()
    let controller = makeController(
      localState: FakeWelcomeLocalState([.denied, welcomeProfiles(2)]), defaults: defaults,
      announce: { rec.lines.append(($0, $1)) })
    controller.loadWindow()
    await controller.readTask?.value
    XCTAssertEqual(controller.model.state.access, .denied)
    rec.lines = []
    controller.model.perform(.checkAgain)
    XCTAssertEqual(controller.model.state.access, .checking)
    XCTAssertEqual(rec.lines.count, 0)
    await controller.readTask?.value
    XCTAssertEqual(rec.lines.map(\.0), ["Profiles found: 2"])
    XCTAssertEqual(rec.lines.map(\.1), [.medium])
  }

  @MainActor func testDefaultStepTurningDoneAnnouncesOnce() async {
    let (defaults, _) = suite()
    let rec = Recorder()
    let system = FakeSystemIntegration()
    let controller = makeController(
      system: system, localState: FakeWelcomeLocalState([welcomeProfiles(1)]), defaults: defaults,
      announce: { rec.lines.append(($0, $1)) })
    controller.loadWindow()
    await controller.readTask?.value
    rec.lines = []
    system.defaultState = true
    controller.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
    XCTAssertEqual(rec.lines.map(\.0), ["LinkFork is the default browser."])
    XCTAssertEqual(rec.lines.map(\.1), [.medium])
    controller.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
    XCTAssertEqual(rec.lines.count, 1)
  }

  @MainActor func testAlreadyDefaultAtOpenAnnouncesNothing() async {
    let (defaults, _) = suite()
    let rec = Recorder()
    let system = FakeSystemIntegration()
    system.defaultState = true
    system.chromeState = false
    let controller = makeController(
      system: system, defaults: defaults, announce: { rec.lines.append(($0, $1)) })
    controller.loadWindow()
    XCTAssertEqual(controller.model.state.access, .chromeNotFound)
    XCTAssertEqual(rec.lines.count, 0)
  }
}
