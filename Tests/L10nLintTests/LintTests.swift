import Foundation
import XCTest

@testable import L10nLint

final class LintTests: XCTestCase {
  private func run(
    source: String, catalog: String = "\"picker.open.chrome\" = \"Open\";\n",
    info: String? = nil
  ) throws -> [Violation] {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let src = dir.appendingPathComponent("Sources")
    let cat = dir.appendingPathComponent("en.lproj")
    try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: cat, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    try source.write(to: src.appendingPathComponent("A.swift"), atomically: true, encoding: .utf8)
    try catalog.write(
      to: cat.appendingPathComponent("Localizable.strings"), atomically: true, encoding: .utf8)
    if let info {
      try info.write(
        to: cat.appendingPathComponent("InfoPlist.strings"), atomically: true, encoding: .utf8)
    }
    return Lint.run(sources: src, catalog: cat)
  }

  func testEnglishLiteralInTextFails() throws {
    XCTAssertFalse(try run(source: "Text(\"Open in Chrome\")\n").isEmpty)
  }

  func testCatalogKeyInTextPasses() throws {
    XCTAssertEqual(try run(source: "Text(\"picker.open.chrome\")\n"), [])
  }

  func testKeyMissingFromCatalogFails() throws {
    XCTAssertFalse(try run(source: "Text(\"picker.other.thing\")\n").isEmpty)
  }

  func testMenuItemTitleFails() throws {
    XCTAssertFalse(
      try run(source: "let i = NSMenuItem(title: \"Quit\", action: nil, keyEquivalent: \"q\")\n")
        .isEmpty)
  }

  func testLocalisationValueFails() throws {
    XCTAssertFalse(
      try run(source: "b.localizedString(forKey: k, value: \"Quit\", table: nil)\n").isEmpty)
  }

  func testNonDottedCatalogKeyFails() throws {
    XCTAssertFalse(try run(source: "", catalog: "\"Open\" = \"Open\";\n").isEmpty)
  }

  func testInfoPlistKeysPass() throws {
    XCTAssertEqual(try run(source: "", info: "\"CFBundleDisplayName\" = \"Name\";\n"), [])
  }

  func testKeyEnumRawValueWithoutEnglishFails() throws {
    let src = "enum L10nKey: String {\n    case a = \"picker.missing.value\"\n}\n"
    XCTAssertFalse(try run(source: src).isEmpty)
    let ok = "enum L10nKey: String {\n    case a = \"picker.open.chrome\"\n}\n"
    XCTAssertEqual(try run(source: ok), [])
  }

  func testWrappedMenuItemFails() throws {
    XCTAssertFalse(
      try run(
        source: "let i = NSMenuItem(\n    title: \"Quit\", action: nil, keyEquivalent: \"q\")\n"
      ).isEmpty)
  }

  func testWrappedTextFails() throws {
    let v = try run(source: "let x = 1\nText(\n    \"Open in Chrome\")\n")
    XCTAssertEqual(v.count, 1)
    XCTAssertEqual(v.first?.line, 2)
  }

  func testWrappedLocalisationValueFails() throws {
    XCTAssertFalse(
      try run(source: "b.localizedString(\n  forKey: k,\n  value: \"Quit\",\n  table: nil)\n")
        .isEmpty)
  }

  func testNonLiteralValueFails() throws {
    XCTAssertFalse(
      try run(source: "b.localizedString(forKey: k, value: english, table: nil)\n").isEmpty)
  }

  func testValueNilPasses() throws {
    XCTAssertEqual(try run(source: "b.localizedString(forKey: k, value: nil, table: nil)\n"), [])
  }

  func testStringLocalizedDefaultValueFails() throws {
    XCTAssertFalse(
      try run(source: "let s = String(localized: \"picker.open.chrome\", defaultValue: \"Quit\")\n")
        .isEmpty)
  }

  func testWrappedStringLocalizedDefaultValueFails() throws {
    XCTAssertFalse(
      try run(
        source:
          "let s = String(\n    localized: \"picker.open.chrome\",\n    defaultValue: \"Quit\")\n"
      ).isEmpty)
  }

  func testStringLocalizedWithoutDefaultPasses() throws {
    XCTAssertEqual(try run(source: "let s = String(localized: \"picker.open.chrome\")\n"), [])
  }

  func testTextVerbatimLiteralFails() throws {
    XCTAssertFalse(try run(source: "Text(verbatim: \"Open in Chrome\")\n").isEmpty)
  }

  func testMissingFoldersFail() throws {
    let nope = URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)")
    XCTAssertFalse(Lint.run(sources: nope, catalog: nope).isEmpty)
  }
}
