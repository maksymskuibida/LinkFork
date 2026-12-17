import XCTest

@testable import PickerCore

final class RulePatternTests: XCTestCase {
  private func m(_ text: String) -> RulePattern {
    guard case .success(let p) = RulePattern.parse(match: text) else {
      XCTFail("should parse: \(text)")
      return RulePattern(host: .catchAll, path: .any)
    }
    return p
  }

  private func hit(_ pattern: String, _ url: String) -> Bool {
    guard let link = Link(urlString: url), let host = link.ruleHost else { return false }
    return m(pattern).matches(host: host, path: path(of: url))
  }

  /// The path as written, with no query and no fragment; an empty path is "/".
  private func path(of url: String) -> String? {
    guard let parts = URLComponents(string: url) else { return nil }
    let p = parts.percentEncodedPath
    return p.isEmpty ? "/" : p
  }

  private func fault(_ text: String) -> RulesBrokenReason? {
    if case .failure(let r) = RulePattern.parse(match: text) { return r }
    return nil
  }

  func testPathPrefixAcceptance() {
    let p = "example.com/docs/*"
    for u in [
      "https://example.com/docs", "https://EXAMPLE.com/docs/", "https://example.com/docs/a/b",
    ] {
      XCTAssertTrue(hit(p, u), u)
    }
    for u in ["https://example.com/doc", "https://example.com/docsx", "https://example.com/other"] {
      XCTAssertFalse(hit(p, u), u)
    }
    XCTAssertTrue(hit("github.example/team/*", "https://github.example/team"))
    XCTAssertTrue(hit("github.example/team/*", "https://github.example/team/repo"))
    XCTAssertFalse(hit("github.example/team/*", "https://github.example/teams"))
  }

  func testExactPathAcceptance() {
    let p = "example.com/docs/a"
    XCTAssertTrue(hit(p, "https://example.com/docs/a?x=1#y"))
    XCTAssertFalse(hit(p, "https://example.com/docs/a/b"))
    XCTAssertFalse(hit(p, "https://example.com/Docs/a"))
    XCTAssertTrue(hit("example.com/", "https://example.com"))
    XCTAssertTrue(hit("example.com/", "https://example.com/"))
    XCTAssertFalse(hit("example.com/", "https://example.com/a"))
  }

  func testHostOnlyAcceptance() {
    XCTAssertTrue(hit("example.com", "https://example.com/any/path"))
    XCTAssertTrue(hit("example.com", "https://Example.COM:8443/x"))
    XCTAssertFalse(hit("example.com", "https://a.example.com"))
    for u in ["https://example.com", "https://a.example.com", "https://a.b.c.example.com"] {
      XCTAssertTrue(hit("**.example.com", u), u)
    }
    for u in ["https://notexample.com", "https://example.com.evil.example"] {
      XCTAssertFalse(hit("**.example.com", u), u)
    }
    XCTAssertTrue(hit("*.example.com", "https://a.example.com"))
    XCTAssertFalse(hit("*.example.com", "https://example.com"))
    XCTAssertFalse(hit("*.example.com", "https://a.b.example.com"))
    XCTAssertTrue(hit("api.*.example.com", "https://api.eu.example.com"))
    XCTAssertFalse(hit("api.*.example.com", "https://api.example.com"))
  }

  func testOldHostRuleIsReadAsDeepWildcard() {
    guard case .success(let p) = RulePattern.parse(host: "*.example.com") else {
      return XCTFail("parse")
    }
    XCTAssertEqual(p, m("**.example.com"))
    for h in ["example.com", "a.example.com", "a.b.example.com", "A.Example.COM"] {
      XCTAssertTrue(p.matches(host: h, path: "/x"), h)
    }
    for h in ["notexample.com", "example.com.evil.example", "com", ""] {
      XCTAssertFalse(p.matches(host: h, path: "/x"), h)
    }
    guard case .success(let exact) = RulePattern.parse(host: "a.example.com") else {
      return XCTFail("parse")
    }
    XCTAssertTrue(exact.matches(host: "a.example.com", path: "/any"))
    XCTAssertTrue(exact.matches(host: "a.example.com", path: nil))
    XCTAssertFalse(exact.matches(host: "b.a.example.com", path: nil))
  }

  func testOldHostFaults() {
    for text in [
      "*", "*.", "*.com", "a.*.com", "**.example.com", "a*.com", "a.com/x", "", "a b.com",
    ] {
      guard case .failure(let r) = RulePattern.parse(host: text) else {
        XCTFail("should fault: \(text)")
        continue
      }
      XCTAssertEqual(r, .other, text)
    }
    XCTAssertEqual(RulePattern.parse(host: "**"), .failure(.catchAll))
  }

  func testGrammarFaults() {
    let faults = [
      "", "/docs", "*", "*.com", "**.com", "a.*.com", "a.**.example.com",
      "**.", "a..com", "a.com.", ".com", "ex ample.com", "exämple.com", "a_b.com", "a*.com",
      "example.com/a*b", "example.com/a/*/b", "example.com/**", "example.com/a?b",
      "example.com/a#b",
      "example.com/a b", "example.com/é", "example.com/a\\b", "example.com/a**",
      String(repeating: "a", count: 64) + ".com",
      String(repeating: "a.", count: 130) + "com",
      "example.com/" + String(repeating: "a", count: 2100),
    ]
    for text in faults { XCTAssertEqual(fault(text), .other, String(text.prefix(40))) }
  }

  func testPathRuleMatchesNoAbsentRulePath() {
    XCTAssertFalse(m("example.com/a").matches(host: "example.com", path: nil))
    XCTAssertFalse(m("example.com/a/*").matches(host: "example.com", path: nil))
    XCTAssertTrue(m("example.com").matches(host: "example.com", path: nil))
    XCTAssertTrue(m("example.com/").matches(host: "example.com", path: ""))
  }

  func testDotSegmentsMatchNoPathRule() {
    let p = m("example.com/team/*")
    XCTAssertFalse(p.matches(host: "example.com", path: "/team/../other"))
    XCTAssertFalse(p.matches(host: "example.com", path: "/team/%2E%2e/other"))
    XCTAssertFalse(p.matches(host: "example.com", path: "/team/./x"))
    XCTAssertTrue(m("example.com").matches(host: "example.com", path: "/team/../other"))
    XCTAssertTrue(m("example.com").matches(host: "example.com", path: "/team/%2E%2E/other"))
  }

  // MARK: the catch-all

  func testCatchAllMatchesEveryPresentRuleHost() {
    let p = m("**")
    XCTAssertEqual(p.host, .catchAll)
    XCTAssertTrue(hit("**", "https://example.com/a"))
    XCTAssertTrue(hit("**", "https://a.b.example.org:8443/x?y=1"))
    XCTAssertTrue(p.matches(host: "example.com", path: nil))
    XCTAssertFalse(p.matches(host: "", path: "/a"))
  }

  func testCatchAllFaults() {
    for text in ["**/**", "**/*", "**/", "**/docs"] {
      XCTAssertEqual(fault(text), .catchAll, text)
    }
    XCTAssertEqual(RulePattern.parse(host: "**"), .failure(.catchAll))
  }

  // MARK: specificity

  private func ranks(
    _ lower: String, below higher: String, file: StaticString = #filePath, line: UInt = #line
  ) {
    XCTAssertLessThan(
      m(lower).specificity, m(higher).specificity, "\(lower) < \(higher)", file: file, line: line)
  }

  func testSpecificityOrder() {
    ranks("**.example.com", below: "example.com/docs/*")
    ranks("example.com", below: "example.com/docs/*")
    ranks("example.com/docs/*", below: "example.com/docs/a/*")
    ranks("example.com/docs/a/*", below: "example.com/docs/a")
    ranks("**.example.com", below: "a.example.com")
    ranks("*.example.com", below: "a.example.com")
    ranks("**.example.com", below: "*.example.com")
    ranks("**.example.com", below: "**.a.example.com")
    ranks("*.example.com", below: "a.*.example.com")
    XCTAssertEqual(m("a.*.example.com").specificity, m("*.b.example.com").specificity)
  }

  func testCatchAllRanksLowest() {
    for other in [
      "**.example.com", "example.com", "example.com/docs/*", "*.example.com", "example.com/a",
    ] {
      ranks("**", below: other)
    }
  }
}
