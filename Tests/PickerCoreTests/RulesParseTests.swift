import XCTest

@testable import PickerCore

final class RulesParseTests: XCTestCase {
  private func parse(_ text: String) -> Rules { Rules.parse(Data(text.utf8)) }

  func testNoFileIsNone() { XCTAssertEqual(Rules.parse(nil), .none) }

  func testExampleFileGivesOneRule() {
    let text =
      "{\n  \"rules\": [\n    { \"host\": \"*.example.com\", \"profile\": \"Work\" }\n  ]\n}\n"
    XCTAssertEqual(
      parse(text),
      .rules([
        Rule(
          pattern: RulePattern.parse(match: "**.example.com").unwrapped, source: "*.example.com",
          profile: "Work", line: 3, column: 5)
      ]))
  }

  func testNotUTF8() {
    XCTAssertEqual(Rules.parse(Data([0x7B, 0xFF])), .broken(line: 1, column: 2))
  }

  func testInvalidUTF8AfterByteOrderMarkIsCountedWithoutIt() {
    XCTAssertEqual(
      Rules.parse(Data([0xEF, 0xBB, 0xBF, 0x7B, 0xFF])), .broken(line: 1, column: 2))
  }

  func testNotJSON() { XCTAssertEqual(parse("{\"rules\": [}"), .broken(line: 1, column: 12)) }

  func testPastDepthLimit() {
    XCTAssertEqual(
      Rules.parse(Data(String(repeating: "[", count: 100_000).utf8)), .broken(line: 1, column: 65))
    XCTAssertEqual(
      Rules.parse(
        Data((String(repeating: "[", count: 64) + String(repeating: "]", count: 64)).utf8)),
      .broken(line: 1, column: 1))
  }

  func testShapeFaults() {
    XCTAssertEqual(parse("[]"), .broken(line: 1, column: 1))
    XCTAssertEqual(parse("{\"rules\": 3}"), .broken(line: 1, column: 11))
    XCTAssertEqual(parse("{\"rules\": [1]}"), .broken(line: 1, column: 12))
    XCTAssertEqual(parse("{\"rules\": [{\"profile\": \"a\"}]}"), .broken(line: 1, column: 12))
    XCTAssertEqual(parse("{\"rules\": [{\"host\": \"a.com\"}]}"), .broken(line: 1, column: 12))
    XCTAssertEqual(
      parse("{\"rules\": [{\"host\": 5, \"profile\": \"a\"}]}"), .broken(line: 1, column: 21))
    XCTAssertEqual(
      parse("{\"rules\": [{\"host\": \"\", \"profile\": \"a\"}]}"), .broken(line: 1, column: 21))
    XCTAssertEqual(
      parse("{\"rules\": [{\"host\": \"a.com\", \"profile\": \"\"}]}"), .broken(line: 1, column: 41)
    )
    XCTAssertEqual(
      parse("{\"rules\": [{\"host\": \"a.com\", \"profile\": 1}]}"), .broken(line: 1, column: 41))
  }

  func testHostCharacters() {
    for host in [
      "a*.com", "*", "*.", "a.*.com", "ex ample.com", "exämple.com", "a_b.com", "a.com/x",
    ] {
      let result = parse("{\"rules\": [{\"host\": \"\(host)\", \"profile\": \"a\"}]}")
      XCTAssertEqual(result, .broken(line: 1, column: 21), host)
    }
    XCTAssertEqual(
      parse("{\"rules\": [{\"host\": \"*.a-1.com\", \"profile\": \"a\"}]}").isRules, true)
  }

  func testMatchForm() {
    let text =
      "{\"rules\": [{\"match\": \"example.com/docs/*\", \"kind\": \"equals\", \"profile\": \"W\"}]}"
    XCTAssertEqual(
      parse(text), .rules([Rule(match: "example.com/docs/*", profile: "W", line: 1, column: 12)!]))
    XCTAssertEqual(
      parse("{\"rules\": [{\"match\": \"**\", \"profile\": \"W\"}]}"),
      .rules([Rule(match: "**", profile: "W", line: 1, column: 12)!]))
  }

  func testOldAndNewRuleInOneFile() {
    let text =
      "{\"rules\": [{\"host\": \"*.a.com\", \"profile\": \"A\"}, {\"match\": \"b.com/x\", \"profile\": \"B\"}]}"
    guard case .rules(let list) = parse(text) else { return XCTFail("rules") }
    XCTAssertEqual(list.map(\.source), ["*.a.com", "b.com/x"])
    XCTAssertEqual(list.map(\.profile), ["A", "B"])
    XCTAssertEqual(
      list[0].pattern, Rule(match: "**.a.com", profile: "", line: 0, column: 0)!.pattern)
  }

  func testMatchAndKindFaultsAtTheirPositions() {
    // The rule object starts at column 12; the first value of a field sits after its key.
    let rule = 12
    XCTAssertEqual(
      parse("{\"rules\": [{\"match\": \"a.com\", \"host\": \"a.com\", \"profile\": \"a\"}]}"),
      .broken(line: 1, column: rule))
    XCTAssertEqual(
      parse("{\"rules\": [{\"kind\": \"equals\", \"profile\": \"a\"}]}"),
      .broken(line: 1, column: rule))
    XCTAssertEqual(
      parse("{\"rules\": [{\"match\": 5, \"profile\": \"a\"}]}"), .broken(line: 1, column: 22))
    XCTAssertEqual(
      parse("{\"rules\": [{\"match\": \"*.com\", \"profile\": \"a\"}]}"),
      .broken(line: 1, column: 22))
    XCTAssertEqual(
      parse("{\"rules\": [{\"match\": \"a.com\", \"kind\": \"regex\", \"profile\": \"a\"}]}"),
      .broken(line: 1, column: 39))
    XCTAssertEqual(
      parse("{\"rules\": [{\"match\": \"a.com\", \"kind\": 1, \"profile\": \"a\"}]}"),
      .broken(line: 1, column: 39))
    XCTAssertEqual(
      parse("{\"rules\": [{\"match\": \"a.com\", \"kind\": \"equals\"}]}"),
      .broken(line: 1, column: rule))
  }

  func testCatchAllFaultsCarryTheirReason() {
    for match in ["**/**", "**/*", "**/", "**/docs"] {
      XCTAssertEqual(
        parse("{\"rules\": [{\"match\": \"\(match)\", \"profile\": \"a\"}]}"),
        .broken(line: 1, column: 22, reason: .catchAll), match)
    }
    XCTAssertEqual(
      parse("{\"rules\": [{\"host\": \"**\", \"profile\": \"a\"}]}"),
      .broken(line: 1, column: 21, reason: .catchAll))
    XCTAssertEqual(
      parse("{\"rules\": [{\"match\": \"*.com\", \"profile\": \"a\"}]}"),
      .broken(line: 1, column: 22, reason: .other))
  }

  func testThousandRulesInOrder() {
    var text = "{\"rules\": [\n"
    text += (0..<1000).map { "{\"host\": \"h\($0).com\", \"profile\": \"p\($0)\"}" }.joined(
      separator: ",\n")
    text += "\n]}"
    guard case .rules(let rules) = parse(text) else { return XCTFail("rules") }
    XCTAssertEqual(rules.count, 1000)
    XCTAssertEqual(rules.map(\.source), (0..<1000).map { "h\($0).com" })
    XCTAssertEqual(rules[7].line, 9)
  }

  func testUnknownKeysAreIgnored() {
    let text =
      "{\"version\": 2, \"rules\": [{\"host\": \"a.com\", \"profile\": \"P\", \"note\": [1, {\"x\": null}]}], \"other\": {}}"
    XCTAssertEqual(parse(text), .rules([Rule(match: "a.com", profile: "P", line: 1, column: 26)!]))
  }
}

extension Result where Failure == RulesBrokenReason {
  fileprivate var unwrapped: Success {
    guard case .success(let value) = self else { fatalError("pattern") }
    return value
  }
}

extension Rules {
  fileprivate var isRules: Bool { if case .rules = self { return true } else { return false } }
}
