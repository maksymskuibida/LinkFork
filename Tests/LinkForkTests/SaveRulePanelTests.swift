import AppKit
import PickerCore
import XCTest

@testable import LinkFork

@MainActor
final class SaveRulePanelTests: XCTestCase {
  private var saved: Bundle!
  private var panels: [SaveRulePanel] = []

  override func setUpWithError() throws {
    saved = L10n.bundle
    let path = FileManager.default.currentDirectoryPath + "/Resources"
    L10n.bundle = try XCTUnwrap(Bundle(path: path))
  }

  override func tearDown() {
    for p in panels { p.dispatch = nil }
    panels = []
    L10n.bundle = saved
  }

  // MARK: - Helpers

  static let filledLink = PickerCore.Link(urlString: "https://code.example/team/repo/pulls?q=1")!
  static let hostLink = PickerCore.Link(urlString: "https://example.com/")!

  static func profiles(_ n: Int = 3) -> [Profile] {
    (1...n).map {
      Profile(
        directory: "P\($0)", name: "name\($0)", colorARGB: $0 == 2 ? nil : 0xFF33_66CC,
        pictureFileName: nil)
    }
  }

  final class Sent { var calls: [SaveRuleCallback] = [] }

  func makePanel(
    link: PickerCore.Link = filledLink, picked: String? = nil, keyed: Bool = true,
    announce: @escaping (String, NSAccessibilityPriorityLevel) -> Void = { _, _ in }
  ) -> (SaveRulePanel, Sent) {
    let panel = SaveRulePanel(
      host: link.headerHost, profiles: Self.profiles(), pictures: [:],
      pickerSelectedDirectory: picked, link: link, choice: .vibrancy, announce: announce)
    panels.append(panel)
    let sent = Sent()
    panel.dispatch = { sent.calls.append($0) }
    if keyed {
      panel.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
    }
    return (panel, sent)
  }

  private func key(
    _ code: UInt16, chars: String = "", flags: NSEvent.ModifierFlags = [], repeats: Bool = false
  ) -> NSEvent {
    NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: flags,
      timestamp: ProcessInfo.processInfo.systemUptime + 100, windowNumber: 0, context: nil,
      characters: chars, charactersIgnoringModifiers: chars, isARepeat: repeats, keyCode: code)!
  }

  private var down: NSEvent { key(125) }
  private var up: NSEvent { key(126) }
  private var tab: NSEvent { key(48, chars: "\t") }
  private var shiftTab: NSEvent { key(48, chars: "\t", flags: .shift) }
  private var ret: NSEvent { key(36, chars: "\r") }
  private var esc: NSEvent { key(53) }
  private func digit(_ n: Int) -> NSEvent {
    let codes: [Int: UInt16] = [1: 18, 2: 19, 3: 20, 4: 21, 5: 23, 6: 22, 7: 26, 8: 28, 9: 25]
    return key(codes[n]!, chars: String(n))
  }

  // MARK: - Options

  func testOptionRowsForTheFilledState() {
    let (panel, _) = makePanel()
    XCTAssertEqual(
      panel.model.options.map(\.pattern),
      [
        "code.example", "code.example/team/repo/pulls", "code.example/team/repo/*",
        "code.example/team/*", "**.code.example",
      ])
    XCTAssertEqual(panel.model.selectedIndex, 0)
    XCTAssertEqual(
      SaveRuleView.scopeText(panel.model.options[3].scope),
      "Every page under code.example/team")
  }

  func testOptionRowsForTheHostOnlyState() {
    let (panel, _) = makePanel(link: Self.hostLink)
    XCTAssertEqual(panel.model.options.map(\.pattern), ["example.com", "**.example.com"])
    XCTAssertEqual(
      SaveRuleView.optionLabel(number: 1, option: panel.model.options[0]),
      "Option 1, example.com, Every page on example.com")
  }

  // MARK: - Keys

  func testSelectionMovesOnDownTabUpShiftTabAndNumber() {
    let (panel, sent) = makePanel()
    panel.keyDown(with: down)
    XCTAssertEqual(panel.model.selectedIndex, 1)
    panel.keyDown(with: tab)
    XCTAssertEqual(panel.model.selectedIndex, 2)
    panel.keyDown(with: up)
    XCTAssertEqual(panel.model.selectedIndex, 1)
    panel.keyDown(with: shiftTab)
    XCTAssertEqual(panel.model.selectedIndex, 0)
    panel.keyDown(with: digit(4))
    XCTAssertEqual(panel.model.selectedIndex, 3)
    XCTAssertFalse(panel.model.popUpSelected)
    panel.keyDown(with: digit(9))
    XCTAssertEqual(panel.model.selectedIndex, 3)
    panel.keyDown(with: tab)
    panel.keyDown(with: tab)
    XCTAssertEqual(panel.model.selectedIndex, 4)
    XCTAssertTrue(panel.model.popUpSelected)
    panel.keyDown(with: shiftTab)
    XCTAssertFalse(panel.model.popUpSelected)
    XCTAssertTrue(sent.calls.isEmpty)
  }

  func testReturnSendsOneSaveWithSelectedPatternAndChosenDirectory() {
    let (panel, sent) = makePanel(picked: "P3")
    panel.keyDown(with: digit(4))
    panel.keyDown(with: ret)
    panel.keyDown(with: ret)
    XCTAssertEqual(sent.calls, [.save(match: "code.example/team/*", directory: "P3")])
  }

  func testARepeatedReturnSendsNothing() {
    let (panel, sent) = makePanel()
    panel.keyDown(with: key(36, chars: "\r", repeats: true))
    XCTAssertTrue(sent.calls.isEmpty)
  }

  func testAKeyBeforeTheWindowWasKeySendsNothing() {
    let (panel, sent) = makePanel(keyed: false)
    panel.keyDown(with: ret)
    XCTAssertTrue(sent.calls.isEmpty)
  }

  func testEscSendsBack() {
    let (panel, sent) = makePanel()
    panel.keyDown(with: esc)
    XCTAssertEqual(sent.calls, [.back])
  }

  // MARK: - Pointer

  func testClickOnAnOptionSelectsAndSendsNothing() {
    let (panel, sent) = makePanel()
    panel.click(option: 2)
    XCTAssertEqual(panel.model.selectedIndex, 2)
    XCTAssertTrue(sent.calls.isEmpty)
  }

  func testDoubleClickOnAnOptionSendsOneSaveWithItsPattern() {
    let (panel, sent) = makePanel(picked: "P2")
    panel.click(option: 3)
    panel.doubleClick(option: 3)
    panel.doubleClick(option: 3)
    XCTAssertEqual(sent.calls, [.save(match: "code.example/team/*", directory: "P2")])
  }

  func testClickOnSaveAndOpenSendsOneSaveWithSelectionAndDirectory() {
    let (panel, sent) = makePanel()
    panel.keyDown(with: digit(2))
    panel.choose(directory: "P3")
    panel.clickSave()
    panel.clickSave()
    XCTAssertEqual(sent.calls, [.save(match: "code.example/team/repo/pulls", directory: "P3")])
  }

  func testClickBeforeKeyDoesNothing() {
    let (panel, sent) = makePanel(keyed: false)
    panel.clickSave()
    panel.doubleClick(option: 0)
    XCTAssertTrue(sent.calls.isEmpty)
  }

  // MARK: - Pop-up

  func testPopUpListsEveryProfileWithAnImageAndStartsOnTheGivenDirectory() throws {
    let (panel, _) = makePanel(picked: "P3")
    let button = try XCTUnwrap(panel.live.popUp ?? popUpFromView(panel))
    XCTAssertEqual(button.itemTitles, ["name1", "name2", "name3"])
    for item in button.itemArray { XCTAssertNotNil(item.image) }
    XCTAssertEqual(button.selectedItem?.title, "name3")
    XCTAssertEqual(button.itemArray.first?.image?.size, NSSize(width: 16, height: 16))
  }

  func testPopUpStartsOnTheFirstProfileWhenThePickerHeldAnotherRow() throws {
    let (panel, _) = makePanel(picked: nil)
    XCTAssertEqual(panel.model.profileDirectory, "P1")
    let button = try XCTUnwrap(panel.live.popUp ?? popUpFromView(panel))
    XCTAssertEqual(button.selectedItem?.title, "name1")
  }

  func testAChoiceInThePopUpSetsTheDirectoryAndHoldsTheSelection() {
    let (panel, _) = makePanel()
    panel.choose(directory: "P2")
    XCTAssertEqual(panel.model.profileDirectory, "P2")
    XCTAssertTrue(panel.model.popUpSelected)
    panel.choose(directory: "nope")
    XCTAssertEqual(panel.model.profileDirectory, "P2")
  }

  func testAvatarImageDrawsPictureAndInitial() {
    let initial = AvatarImage.make(colorARGB: 0xFF33_66CC, initial: "N", picture: nil)
    let grey = AvatarImage.make(colorARGB: nil, initial: "N", picture: nil)
    let pic = NSImage(size: NSSize(width: 40, height: 40), flipped: false) { r in
      NSColor.red.setFill()
      r.fill()
      return true
    }
    let ringed = AvatarImage.make(colorARGB: 0xFF33_66CC, initial: "N", picture: pic)
    for image in [initial, grey, ringed] {
      XCTAssertEqual(image.size, NSSize(width: 16, height: 16))
      XCTAssertNotNil(image.tiffRepresentation)
    }
  }

  private func popUpFromView(_ panel: SaveRulePanel) -> NSPopUpButton? {
    panel.hostingView.layoutSubtreeIfNeeded()
    return find(NSPopUpButton.self, in: panel.hostingView)
  }

  private func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
    if let v = view as? T { return v }
    for sub in view.subviews { if let v = find(type, in: sub) { return v } }
    return nil
  }

  // MARK: - Error note

  func testShowErrorShowsTheNoteForEachOutcome() {
    let cases: [(SaveRuleError, String)] = [
      (
        .fileBroken(line: 4, column: 7),
        "The rules file has an error at line 4, column 7. Fix it before saving a rule."
      ),
      (.writeFailed, "The rule could not be saved."),
      (.tooLarge, "The rules file is too large to add a rule."),
      (
        .notConfirmed,
        "The rule was written but could not be confirmed. Check the rules file."
      ),
    ]
    for (error, text) in cases {
      let (panel, sent) = makePanel()
      panel.keyDown(with: ret)
      XCTAssertEqual(sent.calls.count, 1)
      panel.showError(error)
      XCTAssertEqual(panel.model.error, error)
      XCTAssertEqual(panel.live.errorText, text)
      // The window takes input again after an outcome.
      panel.keyDown(with: ret)
      XCTAssertEqual(sent.calls.count, 2)
    }
  }

  // MARK: - Placement

  func testPlacementIsSixteenPointsRightAndBelowAndStaysInside() {
    let visible = NSRect(x: 0, y: 25, width: 1000, height: 800)
    let parent = NSRect(x: 100, y: 400, width: 340, height: 300)
    let size = NSSize(width: 400, height: 250)
    let o = SaveRulePanel.origin(parent: parent, size: size, visible: visible)
    XCTAssertEqual(o.x, 116)
    XCTAssertEqual(o.y + size.height, 700 - 16)
    let right = SaveRulePanel.origin(
      parent: NSRect(x: 900, y: 400, width: 340, height: 300), size: size, visible: visible)
    XCTAssertEqual(right.x, 600)
    let low = SaveRulePanel.origin(
      parent: NSRect(x: 100, y: 0, width: 340, height: 200), size: size, visible: visible)
    XCTAssertEqual(low.y, 25)
  }

  // MARK: - Chosen look (S-3)

  func testTheChosenLookIsOnTheLastOptionWhilePopUpHoldsTheSelection() {
    let (panel, _) = makePanel()
    panel.keyDown(with: digit(5))
    panel.keyDown(with: tab)
    XCTAssertTrue(panel.model.popUpSelected)
    let m = panel.model
    let look = SaveRowLook.of(index: 4, model: m, hovered: 4, pressed: nil)
    XCTAssertEqual(look, .chosen)
    XCTAssertTrue(look.showsCheckmark)
    XCTAssertEqual(look.keycapDigit, .labelColor)
    XCTAssertEqual(look.keycapStroke, .labelColor)
    XCTAssertEqual(
      look.fill, NSColor.selectedContentBackgroundColor.withAlphaComponent(0.2))
    XCTAssertEqual(look.pattern, .labelColor)
    XCTAssertEqual(look.scope, .secondaryLabelColor)
    for other in [SaveRowLook.plain, .hover, .pressed, .selected, .chosen] {
      XCTAssertNotEqual(other.keycapDigit, .controlAccentColor)
      XCTAssertNotEqual(other.keycapStroke, .controlAccentColor)
    }
    XCTAssertEqual(SaveRowLook.of(index: 0, model: m, hovered: 0, pressed: nil), .hover)
    var selected = m
    selected.popUpSelected = false
    XCTAssertEqual(SaveRowLook.of(index: 4, model: selected, hovered: 4, pressed: nil), .selected)
    XCTAssertFalse(SaveRowLook.selected.showsCheckmark)
  }

  func testPrimaryLabelContrastOnTheChosenTintHoldsForEveryAccent() throws {
    let accents: [(String, NSColor)] = [
      ("blue", .systemBlue), ("purple", .systemPurple), ("pink", .systemPink),
      ("red", .systemRed), ("orange", .systemOrange), ("yellow", .systemYellow),
      ("green", .systemGreen), ("graphite", .systemGray),
    ]
    let appearances: [(String, NSAppearance)] = [
      ("light", try XCTUnwrap(NSAppearance(named: .aqua))),
      ("dark", try XCTUnwrap(NSAppearance(named: .darkAqua))),
    ]
    for (aName, accent) in accents {
      for (mName, appearance) in appearances {
        let ratio = ChosenLook.contrast(
          foreground: .labelColor, accent: accent, appearance: appearance)
        XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(aName) \(mName)")
      }
    }
  }
}
