import AppKit
import PickerCore
import XCTest

@testable import LinkFork

@MainActor
final class PickerAccessibilityTests: XCTestCase {
  private var saved: Bundle!
  override func setUpWithError() throws {
    saved = L10n.bundle
    let path = FileManager.default.currentDirectoryPath + "/Resources"
    L10n.bundle = try XCTUnwrap(Bundle(path: path))
  }
  override func tearDown() { L10n.bundle = saved }

  /// Every accessibility element below `root`, depth first.
  static func elements(in root: Any) -> [Any] {
    var out: [Any] = []
    func walk(_ e: Any, _ depth: Int) {
      guard depth < 12 else { return }
      out.append(e)
      for k in value(e, "accessibilityChildren") as? [Any] ?? [] { walk(k, depth + 1) }
    }
    walk(root, 0)
    return out
  }

  /// An accessibility attribute by its Objective-C name; SwiftUI's nodes do not conform to the protocol in Swift.
  static func value(_ e: Any, _ name: String) -> Any? {
    guard let o = e as? NSObject, o.responds(to: Selector(name)) else { return nil }
    return o.value(forKey: name)
  }

  static func label(of e: Any) -> String {
    value(e, "accessibilityLabel") as? String ?? ""
  }

  static func labels(in root: Any) -> [String] {
    elements(in: root).map(label(of:)).filter { !$0.isEmpty }
  }

  static func identifiers(in root: Any) -> [String] {
    elements(in: root).compactMap { value($0, "accessibilityIdentifier") as? String }.filter {
      !$0.isEmpty
    }
  }

  private func expectedLabels(_ model: PickerModel) -> [String] {
    model.rows.compactMap { row in
      row.accessibilityKey.map { L10n.string($0, model: row.accessibilityArguments) }
    }
  }

  func testEveryRowAndTheHeaderAreLabelledInEveryState() {
    for (name, model) in PickerFixtures.all {
      let host = PickerHost(model)
      let labels = Set(Self.labels(in: host.hosting))
      let header = L10n.string(.pickerA11yHeader, model.header.host)
      XCTAssertFalse(header.isEmpty, name)
      XCTAssertTrue(labels.contains(header), "\(name): header label \(header) in \(labels)")
      let expected = expectedLabels(model)
      XCTAssertFalse(expected.contains(""), name)
      for want in expected {
        XCTAssertTrue(labels.contains(want), "\(name): row label \(want) in \(labels)")
      }
    }
  }

  func testDeniedAndSaveRuleRowsCarryTheirLabels() {
    let denied = PickerModel(link: PickerFixtures.link, profiles: .denied, notes: [.profilesDenied])
    let labels = Set(Self.labels(in: PickerHost(denied).hosting))
    XCTAssertTrue(labels.contains(L10n.string(.pickerA11yGrantAccessRow)), "\(labels)")
    XCTAssertFalse(L10n.string(.pickerA11yGrantAccessRow).isEmpty)
    let save = PickerModel(
      link: PickerFixtures.link, profiles: PickerFixtures.profiles(2), notes: [])
    let saveLabels = Set(Self.labels(in: PickerHost(save).hosting))
    XCTAssertTrue(saveLabels.contains(L10n.string(.pickerA11ySaveRuleRow)), "\(saveLabels)")
  }

  func testRowLabelsAreTheCatalogValues() {
    let model = PickerModel(
      link: PickerFixtures.link, profiles: PickerFixtures.profiles(12), notes: [])
    let want = expectedLabels(model)
    XCTAssertEqual(want[0], "name1, key 1")
    XCTAssertEqual(want[9], "name10")
    XCTAssertEqual(want[12], "Open in an incognito window")
    XCTAssertEqual(want[13], "Copy link")
    XCTAssertEqual(want[14], L10n.string(.pickerA11ySaveRuleRow))
    XCTAssertFalse(want[14].isEmpty)
    let unreadable = PickerModel(
      link: PickerFixtures.link, profiles: .unreadable, notes: [.profilesUnreadable])
    XCTAssertEqual(expectedLabels(unreadable).first, "Open in Chrome")
  }

  func testRowsAreButtonsAndTheSelectedRowIsSelected() {
    let model = PickerModel(
      link: PickerFixtures.link, profiles: PickerFixtures.profiles(3), notes: [])
    let host = PickerHost(model)
    let rowLabels = Set(expectedLabels(model))
    let rows = Self.elements(in: host.hosting).filter { rowLabels.contains(Self.label(of: $0)) }
    XCTAssertFalse(rows.isEmpty)
    var selectedCount = 0
    for row in rows {
      let role = Self.value(row, "accessibilityRole") as? NSAccessibility.Role
      XCTAssertEqual(role, .button, Self.label(of: row))
      if Self.value(row, "isAccessibilitySelected") as? Bool == true {
        selectedCount += 1
        XCTAssertEqual(Self.label(of: row), expectedLabels(model)[0])
      }
    }
    XCTAssertEqual(selectedCount, 1)
  }
}
