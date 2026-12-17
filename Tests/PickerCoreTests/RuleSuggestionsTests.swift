import XCTest

@testable import PickerCore

final class RuleSuggestionsTests: XCTestCase {
  func patterns(_ url: String) -> [String] {
    RuleSuggestions.make(link: Link(urlString: url)!).map(\.pattern)
  }

  func testTrailingDotHostGivesSameOptions() {
    let dotted = patterns("https://www.example.com./page")
    XCTAssertFalse(dotted.isEmpty)
    XCTAssertEqual(dotted, patterns("https://www.example.com/page"))
  }

  func testPathLink() {
    XCTAssertEqual(
      patterns("https://code.example/team/repo/pulls?q=1"),
      [
        "code.example", "code.example/team/repo/pulls", "code.example/team/repo/*",
        "code.example/team/*", "**.code.example",
      ])
  }

  func testScopes() {
    let o = RuleSuggestions.make(link: Link(urlString: "https://code.example/team/repo/pulls")!)
    XCTAssertEqual(o[0].scope, .host("code.example"))
    XCTAssertEqual(o[1].scope, .exactPath)
    XCTAssertEqual(o[2].scope, .pathPrefix("code.example/team/repo"))
    XCTAssertEqual(o[4].scope, .subdomains("code.example"))
  }

  func testSubdomains() {
    XCTAssertEqual(
      patterns("https://a.b.code.example/"),
      ["a.b.code.example", "**.a.b.code.example", "**.b.code.example", "**.code.example"])
  }

  func testFiveSegmentsGiveThreePrefixes() {
    let p = patterns("https://code.example/a/b/c/d/e").filter { $0.hasSuffix("/*") }
    XCTAssertEqual(p, ["code.example/a/b/c/*", "code.example/a/b/*", "code.example/a/*"])
  }

  func testNoPathOptions() {
    XCTAssertEqual(patterns("https://code.example/a*b"), ["code.example", "**.code.example"])
    XCTAssertEqual(patterns("https://code.example/team/../x"), ["code.example", "**.code.example"])
  }

  func testLocalhostHasNoSubdomainOption() {
    XCTAssertEqual(patterns("https://localhost/x"), ["localhost", "localhost/x"])
  }

  func testNoRuleHost() {
    XCTAssertEqual(patterns("https://user@code.example/"), [])
  }

  func testNeverCatchAllAndAllParse() {
    for url in [
      "https://code.example/", "https://localhost/", "https://a.b.c.d.e.f/x/y/z/w/v",
      "https://code.example/team/repo/pulls",
    ] {
      let o = patterns(url)
      XCTAssertLessThanOrEqual(o.count, 9)
      for p in o {
        XCTAssertNotEqual(p, "**")
        guard case .success = RulePattern.parse(match: p) else {
          return XCTFail("\(p) does not parse")
        }
      }
    }
  }
}
