import Foundation
import XCTest

@testable import PickerCore

final class L10nKeyTests: XCTestCase {
  private func catalog() throws -> [String: String] {
    let path = FileManager.default.currentDirectoryPath + "/Resources/en.lproj/Localizable.strings"
    let data = try Data(contentsOf: URL(fileURLWithPath: path))
    return try XCTUnwrap(
      try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
  }

  func testEveryKeyIsDottedLowerCaseWithEnglishValue() throws {
    let cat = try catalog()
    for key in L10nKey.allCases {
      XCTAssertNotNil(
        key.rawValue.range(
          of: "^[a-z][a-z0-9_]*(\\.[a-z][a-z0-9_]*)+$", options: .regularExpression), key.rawValue)
      XCTAssertFalse((cat[key.rawValue] ?? "").isEmpty, "no English value for \(key.rawValue)")
    }
    XCTAssertEqual(Set(L10nKey.allCases.map(\.rawValue)), Set(cat.keys))
  }

  func testEveryA4KeyTheScreensNameIsATypedKey() {
    let named = [
      "picker.message.profiles_denied",
      "picker.row.grant_access",
      "picker.row.save_rule",
      "picker.shortcut.save_rule",
      "picker.a11y.grant_access_row",
      "picker.a11y.save_rule_row",
      "status.menu.make_default",
      "status.menu.is_default",
      "status.menu.welcome",
      "status.alert.default_failed_title",
      "status.alert.default_failed_message",
      "status.alert.open_desktop_settings",
      "save.title",
      "save.a11y.title",
      "save.section.match",
      "save.scope.exact_path",
      "save.scope.path_prefix",
      "save.scope.host",
      "save.scope.subdomains",
      "save.a11y.option",
      "save.profile_label",
      "save.a11y.profile",
      "save.error.file_broken",
      "save.error.write_failed",
      "save.error.too_large",
      "save.error.not_confirmed",
      "save.button.cancel",
      "save.button.save",
      "welcome.title",
      "welcome.subtitle",
      "welcome.a11y.icon",
      "welcome.a11y.step",
      "welcome.a11y.step_numbered",
      "welcome.step.default.title",
      "welcome.step.default.body",
      "welcome.step.default.done",
      "welcome.step.picker.title",
      "welcome.step.picker.body",
      "welcome.step.access.title",
      "welcome.step.access.body",
      "welcome.step.access.checking",
      "welcome.step.access.ok",
      "welcome.step.access.denied",
      "welcome.step.access.unreadable",
      "welcome.step.access.no_chrome",
      "welcome.step.rules.title",
      "welcome.step.rules.body",
      "welcome.button.make_default",
      "welcome.button.open_privacy",
      "welcome.button.check_again",
      "welcome.button.open_rules",
      "welcome.button.done",
      "rules.error.catch_all",
    ]
    for key in named {
      XCTAssertNotNil(L10nKey(rawValue: key), "no L10nKey case for \(key)")
    }
  }
}
