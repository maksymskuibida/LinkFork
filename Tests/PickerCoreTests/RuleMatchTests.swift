import XCTest
@testable import PickerCore

final class RuleMatchTests: XCTestCase {
    private func rule(match: String) -> Rule { Rule(match: match, profile: "P", line: 1, column: 1)! }
    private func oldRule(_ host: String) -> Rule {
        guard case .rules(let list) = Rules.parse(Data("{\"rules\":[{\"host\":\"\(host)\",\"profile\":\"P\"}]}".utf8)) else {
            XCTFail("old rule"); return rule(match: "x.invalid")
        }
        return list[0]
    }

    func testOldWildcardMatches() {
        let r = oldRule("*.example.com")
        for host in ["example.com", "a.example.com", "A.Example.COM", "example.com.", "example.com:8443", "a.b.example.com"] {
            XCTAssertTrue(r.matches(host: host), host)
        }
    }

    func testOldWildcardWholeLabelsOnly() {
        let r = oldRule("*.example.com")
        for host in ["notexample.com", "example.com.evil.example", "com", ""] {
            XCTAssertFalse(r.matches(host: host), host)
        }
    }

    func testExactPattern() {
        let r = rule(match: "Example.com")
        XCTAssertTrue(r.matches(host: "example.com"))
        XCTAssertTrue(r.matches(host: "EXAMPLE.com."))
        XCTAssertFalse(r.matches(host: "a.example.com"))
        XCTAssertFalse(r.matches(host: "notexample.com"))
    }

    func testRuleAgreesWithItsPattern() {
        let cases: [(Rule, [(String, String?)])] = [
            (rule(match: "example.com/docs/*"), [("example.com", "/docs"), ("example.com", "/docs/a"), ("example.com", "/x"), ("example.com", nil)]),
            (rule(match: "**.example.com"), [("a.b.example.com", "/"), ("example.com", nil), ("notexample.com", "/")]),
            (oldRule("*.example.com"), [("a.example.com", "/p"), ("example.com", nil), ("example.com.evil.example", "/")]),
        ]
        for (r, links) in cases {
            for (host, path) in links {
                XCTAssertEqual(r.matches(host: host, path: path), r.pattern.matches(host: host, path: path), "\(r.source) \(host) \(path ?? "nil")")
            }
        }
        XCTAssertTrue(rule(match: "example.com/docs/*").matches(host: "example.com", path: "/docs/a"))
        XCTAssertFalse(rule(match: "example.com/docs/*").matches(host: "example.com"))
        XCTAssertTrue(rule(match: "example.com").matches(host: "example.com"))
    }
}
