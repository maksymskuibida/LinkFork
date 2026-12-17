import XCTest

@testable import PickerCore

final class RulesJSONTests: XCTestCase {
  private func parse(_ text: String) -> Result<JSONNode, JSONPosition> {
    RulesJSON.parse(Array(text.utf8))
  }

  func testValuesKeepTheirPositionsAcrossLines() throws {
    let node = try parse("{\n  \"a\": [1,\n    \"x\"],\n  \"b\": true\n}").get()
    XCTAssertEqual(node.at, JSONPosition(line: 1, column: 1))
    guard case .object(let members) = node.value else { return XCTFail("object") }
    XCTAssertEqual(members[0].keyAt, JSONPosition(line: 2, column: 3))
    XCTAssertEqual(members[0].value.at, JSONPosition(line: 2, column: 8))
    guard case .array(let items) = members[0].value.value else { return XCTFail("array") }
    XCTAssertEqual(items[0].at, JSONPosition(line: 2, column: 9))
    XCTAssertEqual(items[1].at, JSONPosition(line: 3, column: 5))
    XCTAssertEqual(members[1].value.at, JSONPosition(line: 4, column: 8))
  }

  func testByteOffsetsOfEveryValueWithMultiByteCharacters() throws {
    // "é" is two bytes, "€" three; offsets count bytes, columns count characters.
    let text = "{\"é\": [\"€\", 12, true],\n \"b\": null}"
    let bytes = Array(text.utf8)
    let node = try RulesJSON.parse(bytes).get()
    func slice(_ n: JSONNode) -> String {
      String(decoding: bytes[n.startOffset..<n.endOffset], as: UTF8.self)
    }
    XCTAssertEqual(slice(node), text)
    XCTAssertEqual(node.startOffset, 0)
    XCTAssertEqual(node.endOffset, bytes.count)
    guard case .object(let members) = node.value else { return XCTFail("object") }
    XCTAssertEqual(slice(members[0].value), "[\"€\", 12, true]")
    XCTAssertEqual(members[0].value.startOffset, 7)
    XCTAssertEqual(members[0].value.endOffset, 7 + "[\"€\", 12, true]".utf8.count)
    XCTAssertEqual(slice(members[1].value), "null")
    guard case .array(let items) = members[0].value.value else { return XCTFail("array") }
    XCTAssertEqual(items.map(slice), ["\"€\"", "12", "true"])
    XCTAssertEqual(items[1].startOffset, 7 + 1 + 5 + 2)
  }

  func testByteOffsetsCountAByteOrderMark() throws {
    let bytes: [UInt8] = [0xEF, 0xBB, 0xBF] + Array("[1]".utf8)
    let node = try RulesJSON.parse(bytes).get()
    XCTAssertEqual(node.startOffset, 3)
    XCTAssertEqual(node.endOffset, 6)
  }

  func testSyntaxFaultPosition() {
    XCTAssertEqual(parse("{\n  \"a\": ,\n}"), .failure(JSONPosition(line: 2, column: 8)))
    XCTAssertEqual(parse("[1, 2"), .failure(JSONPosition(line: 1, column: 6)))
    XCTAssertEqual(parse("[] x"), .failure(JSONPosition(line: 1, column: 4)))
    XCTAssertEqual(parse(""), .failure(JSONPosition(line: 1, column: 1)))
  }

  func testHundredThousandNestedArraysAreBrokenAtTheFirstValuePastTheLimit() {
    let text = String(repeating: "[", count: 100_000)
    XCTAssertEqual(parse(text), .failure(JSONPosition(line: 1, column: 65)))
  }

  func testSixtyFourNestedArraysParse() {
    let text = String(repeating: "[", count: 64) + String(repeating: "]", count: 64)
    XCTAssertNoThrow(try parse(text).get())
    let over = String(repeating: "[", count: 65) + String(repeating: "]", count: 65)
    XCTAssertEqual(parse(over), .failure(JSONPosition(line: 1, column: 65)))
  }

  func testInvalidUTF8IsAFaultAtItsPosition() {
    let bytes: [UInt8] = Array("[\n\"".utf8) + [0xFF] + Array("\"]".utf8)
    XCTAssertEqual(RulesJSON.parse(bytes), .failure(JSONPosition(line: 2, column: 2)))
  }
}
