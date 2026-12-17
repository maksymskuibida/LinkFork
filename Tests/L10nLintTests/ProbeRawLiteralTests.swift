import Foundation
import XCTest

@testable import L10nLint

/// Probe p2: a raw or multi-line string literal passed to Text( must fail the lint like a plain one (R-12).
final class ProbeRawLiteralTests: XCTestCase {
  private func lint(_ source: String) throws -> [Violation] {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let src = dir.appendingPathComponent("Sources")
    let cat = dir.appendingPathComponent("en.lproj")
    try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: cat, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    try source.write(to: src.appendingPathComponent("A.swift"), atomically: true, encoding: .utf8)
    try "\"picker.open.chrome\" = \"Open\";\n".write(
      to: cat.appendingPathComponent("Localizable.strings"), atomically: true, encoding: .utf8)
    return Lint.run(sources: src, catalog: cat)
  }

  func testProbeP2RawStringLiteralInTextFails() throws {
    XCTAssertFalse(try lint("Text(#\"Open in Chrome\"#)\n").isEmpty)
  }

  func testProbeP2MultiLineLiteralInTextFails() throws {
    XCTAssertFalse(try lint("Text(\"\"\"\nOpen in Chrome\n\"\"\")\n").isEmpty)
  }

  func testRawLiteralWithInnerQuoteIsReported() throws {
    XCTAssertFalse(try lint("Text(#\"say \"hi\" now\"#)\n").isEmpty)
  }

  func testRawLiteralEndingInBackslashIsReported() throws {
    XCTAssertFalse(try lint("Text(#\"Open\\\"#)\n").isEmpty)
  }

  func testRawLiteralHoldingACatalogKeyPasses() throws {
    XCTAssertEqual(try lint("Text(#\"picker.open.chrome\"#)\n"), [])
  }
}
