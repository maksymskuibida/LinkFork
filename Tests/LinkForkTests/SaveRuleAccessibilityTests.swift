import AppKit
import PickerCore
import XCTest

@testable import LinkFork

@MainActor
final class SaveRuleAccessibilityTests: XCTestCase {
  private var saved: Bundle!

  override func setUpWithError() throws {
    saved = L10n.bundle
    let path = FileManager.default.currentDirectoryPath + "/Resources"
    L10n.bundle = try XCTUnwrap(Bundle(path: path))
    PickerHost.enableAccessibility()
  }

  override func tearDown() { L10n.bundle = saved }

  final class Recorder {
    var calls: [(String, NSAccessibilityPriorityLevel)] = []
  }

  private func settle(_ panel: SaveRulePanel) {
    for _ in 0..<5 {
      RunLoop.current.run(until: Date().addingTimeInterval(0.05))
      panel.hostingView.layoutSubtreeIfNeeded()
    }
  }

  private func elements(_ panel: SaveRulePanel) -> [Any] {
    settle(panel)
    return PickerAccessibilityTests.elements(in: panel.hostingView)
  }

  private func element(withIdentifier id: String, in all: [Any]) -> Any? {
    all.first { PickerAccessibilityTests.value($0, "accessibilityIdentifier") as? String == id }
  }

  func testEveryElementCarriesItsCatalogLabelInEachState() throws {
    let states: [(String, PickerCore.Link, String?)] = [
      ("filled", SaveRulePanelTests.filledLink, "P2"),
      ("host", SaveRulePanelTests.hostLink, nil),
    ]
    for (name, link, picked) in states {
      let panel = SaveRulePanel(
        host: link.headerHost, profiles: SaveRulePanelTests.profiles(), pictures: [:],
        pickerSelectedDirectory: picked, link: link, choice: .vibrancy)
      let all = elements(panel)
      let labels = Set(all.map(PickerAccessibilityTests.label(of:)).filter { !$0.isEmpty })
      XCTAssertTrue(
        labels.contains(L10n.string(.saveA11yTitle, link.headerHost)), "\(name) title \(labels)")
      XCTAssertEqual(L10n.string(.saveA11yTitle, "example.com"), "Save a rule for example.com")
      for (i, option) in panel.model.options.enumerated() {
        let want = SaveRuleView.optionLabel(number: i + 1, option: option)
        XCTAssertFalse(want.isEmpty)
        XCTAssertTrue(labels.contains(want), "\(name) option \(want) in \(labels)")
      }
      let profileName = picked == nil ? "name1" : "name2"
      let button = try XCTUnwrap(findPopUp(in: panel.hostingView), "\(name) pop-up")
      XCTAssertEqual(button.accessibilityLabel(), L10n.string(.saveA11yProfile, profileName))
      XCTAssertFalse((button.accessibilityLabel() ?? "").isEmpty)
      XCTAssertTrue(labels.contains("Cancel"), "\(name) \(labels)")
      XCTAssertTrue(labels.contains("Save and Open"), "\(name) \(labels)")
    }
  }

  private func findPopUp(in view: NSView) -> NSPopUpButton? {
    if let v = view as? NSPopUpButton { return v }
    for sub in view.subviews { if let v = findPopUp(in: sub) { return v } }
    return nil
  }

  func testTheChosenOptionCarriesTheSelectedTrait() throws {
    let panel = SaveRulePanel(
      host: "code.example", profiles: SaveRulePanelTests.profiles(), pictures: [:],
      pickerSelectedDirectory: nil, link: SaveRulePanelTests.filledLink, choice: .vibrancy)
    panel.live.model.apply(.select(2))
    panel.live.model.apply(.focusPopUp)
    let all = elements(panel)
    for i in 0..<5 {
      let e = try XCTUnwrap(element(withIdentifier: "save.option.\(i)", in: all), "option \(i)")
      let selected = PickerAccessibilityTests.value(e, "isAccessibilitySelected") as? Bool
      XCTAssertEqual(selected, i == 2, "option \(i)")
    }
  }

  func testTheWarningSymbolIsHiddenFromAccessibility() throws {
    let panel = SaveRulePanel(
      host: "code.example", profiles: SaveRulePanelTests.profiles(), pictures: [:],
      pickerSelectedDirectory: nil, link: SaveRulePanelTests.filledLink, choice: .vibrancy)
    panel.showError(.writeFailed)
    let all = elements(panel)
    XCTAssertNil(element(withIdentifier: "save.warning", in: all))
    let text = "The rule could not be saved."
    let dump = all.map {
      "\(PickerAccessibilityTests.label(of: $0))|\(PickerAccessibilityTests.value($0, "accessibilityIdentifier") ?? "")|\(PickerAccessibilityTests.value($0, "accessibilityValue") ?? "")"
    }
    XCTAssertTrue(dump.contains { $0.contains(text) }, "\(dump)")
    let note = try XCTUnwrap(element(withIdentifier: "save.note", in: all), "note \(dump)")
    let spoken = [
      PickerAccessibilityTests.label(of: note),
      PickerAccessibilityTests.value(note, "accessibilityValue") as? String ?? "",
    ].filter { !$0.isEmpty }.joined(separator: " ")
    XCTAssertEqual(spoken, text, "the note speaks its text alone, with no symbol name merged in")
  }

  func testShowErrorAnnouncesOnceAndAgainOnlyWhenTheTextChanges() {
    let recorder = Recorder()
    let panel = SaveRulePanel(
      host: "code.example", profiles: SaveRulePanelTests.profiles(), pictures: [:],
      pickerSelectedDirectory: nil, link: SaveRulePanelTests.filledLink, choice: .vibrancy,
      announce: { recorder.calls.append(($0, $1)) })
    panel.showError(.writeFailed)
    XCTAssertEqual(recorder.calls.count, 1)
    XCTAssertEqual(recorder.calls[0].0, "The rule could not be saved.")
    XCTAssertEqual(recorder.calls[0].1, .high)
    panel.showError(.writeFailed)
    XCTAssertEqual(recorder.calls.count, 1)
    panel.showError(.tooLarge)
    XCTAssertEqual(recorder.calls.count, 2)
    XCTAssertEqual(recorder.calls[1].0, "The rules file is too large to add a rule.")
  }
}
