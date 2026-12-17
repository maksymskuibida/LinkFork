import XCTest

@testable import PickerCore

final class RulesFileEditTests: XCTestCase {
  func append(_ file: Data?, match: String = "code.example", profile: String = "Profile 1")
    throws -> [UInt8]
  {
    [UInt8](try RulesFileEdit.appending(match: match, profile: profile, to: file).get())
  }

  /// The result keeps the old bytes before `at` and after it, with only the insertion between.
  func assertInsert(
    _ old: String, in new: [UInt8], file: StaticString = #filePath, line: UInt = #line
  ) {
    let o = [UInt8](old.utf8)
    var p = 0
    while p < o.count, p < new.count, o[p] == new[p] { p += 1 }
    var s = 0
    while s < o.count - p, o[o.count - 1 - s] == new[new.count - 1 - s] { s += 1 }
    XCTAssertEqual(p + s, o.count, "old bytes are not all kept", file: file, line: line)
    XCTAssertGreaterThan(new.count, o.count, file: file, line: line)
  }

  func rules(_ bytes: [UInt8]) -> [Rule] {
    guard case .rules(let r) = Rules.parse(Data(bytes)) else { return [] }
    return r
  }

  func check(_ old: String, expectLast: Bool = true) throws {
    let new = try append(Data(old.utf8))
    assertInsert(old, in: new)
    let before = rules(Array(old.utf8))
    let after = rules(new)
    XCTAssertEqual(after.count, before.count + 1)
    XCTAssertEqual(after.last?.source, "code.example")
    XCTAssertEqual(after.last?.profile, "Profile 1")
    XCTAssertEqual(after.dropLast().map(\.source), before.map(\.source))
  }

  func testCompact() throws {
    try check(#"{"rules":[{"match":"a.example","profile":"P1"}]}"#)
  }

  func testPretty() throws {
    let old =
      "{\n    \"rules\": [\n        {\"match\": \"a.example\", \"profile\": \"P1\"}\n    ]\n}\n"
    try check(old)
    let text = String(decoding: try append(Data(old.utf8)), as: UTF8.self)
    XCTAssertTrue(text.contains("},\n        {\"match\": \"code.example\""))
  }

  func testEmptyList() throws {
    try check(#"{"rules":[]}"#)
    try check("{\n  \"rules\": [\n  ]\n}\n")
    let text = String(decoding: try append(Data(#"{"rules": []}"#.utf8)), as: UTF8.self)
    XCTAssertEqual(
      text, "{\"rules\": [\n    {\"match\": \"code.example\", \"profile\": \"Profile 1\"}\n]}")
  }

  func testByteOrderMark() throws {
    let old =
      Data([0xEF, 0xBB, 0xBF]) + Data(#"{"rules":[{"match":"a.example","profile":"P1"}]}"#.utf8)
    let new = try append(old)
    XCTAssertEqual(Array(new.prefix(3)), [0xEF, 0xBB, 0xBF])
    XCTAssertEqual(rules(new).count, 2)
    XCTAssertEqual(
      Array(new.suffix(2)), [UInt8(ascii: "]"), UInt8(ascii: "}")])
  }

  func testCRLF() throws {
    let old =
      "{\r\n  \"rules\": [\r\n    {\"match\": \"a.example\", \"profile\": \"P1\"}\r\n  ]\r\n}\r\n"
    try check(old)
    let text = String(decoding: try append(Data(old.utf8)), as: UTF8.self)
    XCTAssertTrue(text.contains("},\r\n    {\"match\": \"code.example\""))
    XCTAssertFalse(text.replacingOccurrences(of: "\r\n", with: "").contains("\n"))
  }

  func testExtraKeys() throws {
    try check(
      #"{"version": 2, "rules":[{"match":"a.example","profile":"P1","note":"x"}], "other": [1,2]}"#)
  }

  func testEscapedMatchRoundTrips() throws {
    let old = #"{"rules":[]}"#
    let new = try append(Data(old.utf8), match: "a\"b/c", profile: "P\"1")
    XCTAssertTrue(String(decoding: new, as: UTF8.self).contains(#"\""#))
    let obj = try JSONSerialization.jsonObject(with: Data(new)) as? [String: Any]
    let list = obj?["rules"] as? [[String: String]]
    XCTAssertEqual(list, [["match": "a\"b/c", "profile": "P\"1"]])
  }

  func testSlashNotEscaped() throws {
    let text = String(decoding: try append(nil, match: "code.example/team/*"), as: UTF8.self)
    XCTAssertTrue(text.contains("code.example/team/*"))
  }

  func testNewFile() throws {
    let new = try append(nil)
    XCTAssertEqual(
      String(decoding: new, as: UTF8.self),
      "{\n    \"rules\": [\n        {\"match\": \"code.example\", \"profile\": \"Profile 1\"}\n    ]\n}\n"
    )
    XCTAssertEqual(rules(new).count, 1)
  }

  func testBroken() {
    XCTAssertEqual(
      RulesFileEdit.appending(match: "a", profile: "b", to: Data("{\"rules\": [}".utf8)),
      .failure(.fileBroken(line: 1, column: 12)))
    XCTAssertEqual(
      RulesFileEdit.appending(match: "a", profile: "b", to: Data("{}".utf8)),
      .failure(.fileBroken(line: 1, column: 1)))
  }

  func testTooLarge() {
    let pad = String(repeating: " ", count: RulesFileEdit.sizeLimit - 20)
    let old = Data("{\"rules\":[]\(pad)}".utf8)
    XCTAssertEqual(
      RulesFileEdit.appending(match: "a.example", profile: "P", to: old), .failure(.tooLarge))
  }
}
