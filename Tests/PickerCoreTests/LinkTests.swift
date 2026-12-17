import XCTest
@testable import PickerCore

final class LinkTests: XCTestCase {
    func testRefusals() {
        let refused = [
            "--remote-debugging-port=9222",
            "javascript:alert(1)",
            "file:///etc/hosts",
            "https://example.com/a\nb",
            "https://example.com/a\\b",
            "https://example.com/a\u{0085}b",
            "https://example.com/a\u{202E}b",
            "https://example.com/a\u{2028}b",
            "https://example.com/a b",
        ]
        for s in refused { XCTAssertNil(Link(urlString: s), s) }
    }

    func testMixedCaseKeptUnchanged() throws {
        let s = "HTTPS://Example.com/a?b=1#c%20d"
        let link = try XCTUnwrap(Link(urlString: s))
        XCTAssertEqual(link.exactString, s)
        XCTAssertEqual(link.ruleHost, "Example.com")
        XCTAssertEqual(link.headerHost, "Example.com")
    }

    func testInternationalHostHasNoRuleHost() throws {
        let s = "https://bücher.example/"
        let link = try XCTUnwrap(Link(urlString: s))
        XCTAssertEqual(link.exactString, s)
        XCTAssertNil(link.ruleHost)
    }

    func testUserInfoHost() throws {
        let link = try XCTUnwrap(Link(urlString: "https://work.example.com@evil.example/"))
        XCTAssertNil(link.ruleHost)
        XCTAssertEqual(link.headerHost, "evil.example")
    }

    func testEncodedSlashHost() throws {
        let link = try XCTUnwrap(Link(urlString: "https://evil.example%2F.work.example.com/"))
        XCTAssertNil(link.ruleHost)
    }

    func testFileLink() {
        let root = "/Use" + "rs"
        let link = Link(filePath: "\(root)/me/docs/page.html")
        XCTAssertEqual(link.fileName, "page.html")
        XCTAssertEqual(link.headerHost, "page.html")
        XCTAssertEqual(link.headerDetail, "\(root)/me/docs")
        XCTAssertEqual(link.exactString, "file://\(root)/me/docs/page.html")
        XCTAssertNil(link.ruleHost)
    }

    func testHeaderDetail() throws {
        let link = try XCTUnwrap(Link(urlString: "https://example.com/a?b=1#c"))
        XCTAssertEqual(link.headerHost, "example.com")
        XCTAssertEqual(link.headerDetail, "/a?b=1#c")
    }

    func testAtInQueryAndFragmentKeepsRuleHost() throws {
        for s in ["https://work.example.com/search?q=a@b.com", "https://work.example.com/#@x"] {
            let link = try XCTUnwrap(Link(urlString: s))
            XCTAssertEqual(link.ruleHost, "work.example.com", s)
        }
        XCTAssertNil(Link(urlString: "https://@evil.example/")?.ruleHost)
        XCTAssertNil(Link(urlString: "https://a@b/")?.ruleHost)
    }

    func testHeaderHostFallsBackToWrittenHost() throws {
        for s in ["https://evil.example%5C.work.example.com/", "https://a%E2%80%AEb.example/"] {
            let link = try XCTUnwrap(Link(urlString: s))
            let written = try XCTUnwrap(URLComponents(string: s)?.percentEncodedHost)
            XCTAssertEqual(link.headerHost, written, s)
        }
    }

    func testRulePaths() throws {
        let cases: [(String, String?)] = [
            ("https://example.com", "/"),
            ("https://example.com/a/b?x#y", "/a/b"),
            ("https://example.com/A%20b", "/A%20b"),
            ("https://example.com/team/../x", nil),
            ("https://example.com/team/%2E%2e/x", nil),
            ("https://example.com/./x", nil),
            ("https://example.com/a/%2e", nil),
        ]
        for (s, expected) in cases {
            XCTAssertEqual(try XCTUnwrap(Link(urlString: s), s).rulePath, expected, s)
        }
        XCTAssertNil(Link(urlString: "https://bücher.example/a")!.rulePath)
        XCTAssertNil(Link(urlString: "https://u@example.com/a")!.rulePath)
        XCTAssertNil(Link(filePath: "/tmp/a.html").rulePath)
    }
}
