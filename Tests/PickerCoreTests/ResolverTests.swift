import XCTest
@testable import PickerCore

final class ResolverTests: XCTestCase {
    private func p(_ d: String, _ n: String) -> Profile { Profile(directory: d, name: n, colorARGB: nil, pictureFileName: nil) }
    private func r(_ h: String, _ prof: String, line: Int = 2) -> Rule { Rule(match: h, profile: prof, line: line, column: 3)! }
    private func resolve(_ host: String? = "a.example.com", _ rules: Rules = .none,
                         _ cat: ProfileCatalog = .profiles([]), chrome: Bool = true,
                         path: String? = nil,
                         folder: @escaping (String) -> Bool = { _ in false }) -> Resolution {
        Resolver.resolve(host: host, path: path, rules: rules, profiles: cat, chromeFound: chrome, isProfileFolder: folder)
    }
    private var two: ProfileCatalog { .profiles([p("Profile 1", "Profile 2"), p("Profile 2", "Work")]) }

    func testMostSpecificWinsInBothFileOrders() {
        let a = r("**.example.com", "Profile 1"), b = r("a.example.com", "Profile 2")
        XCTAssertEqual(resolve("a.example.com", .rules([a, b]), two), .open(directory: "Profile 2", rule: b))
        XCTAssertEqual(resolve("a.example.com", .rules([b, a]), two), .open(directory: "Profile 2", rule: b))
        XCTAssertEqual(resolve("b.example.com", .rules([b, a]), two), .open(directory: "Profile 1", rule: a))
    }

    func testPathRulesBeatHostRulesAndLongerPrefixWins() {
        let wide = r("**.example.com", "Profile 1"), docs = r("example.com/docs/*", "Profile 2")
        for list in [[wide, docs], [docs, wide]] {
            XCTAssertEqual(resolve("example.com", .rules(list), two, path: "/docs/a"), .open(directory: "Profile 2", rule: docs))
            XCTAssertEqual(resolve("example.com", .rules(list), two, path: "/other"), .open(directory: "Profile 1", rule: wide))
            XCTAssertEqual(resolve("example.com", .rules(list), two), .open(directory: "Profile 1", rule: wide))
        }
        let short = r("example.com/docs/*", "Profile 1"), long = r("example.com/docs/a/*", "Profile 2")
        XCTAssertEqual(resolve("example.com", .rules([short, long]), two, path: "/docs/a/b"), .open(directory: "Profile 2", rule: long))
        XCTAssertEqual(resolve("example.com", .rules([long, short]), two, path: "/docs/a/b"), .open(directory: "Profile 2", rule: long))
    }

    func testEqualSpecificityGoesToTheFirstInTheFile() {
        let a = r("a.*.example.com", "Profile 1"), b = r("*.b.example.com", "Profile 2")
        XCTAssertEqual(resolve("a.b.example.com", .rules([a, b]), two), .open(directory: "Profile 1", rule: a))
        XCTAssertEqual(resolve("a.b.example.com", .rules([b, a]), two), .open(directory: "Profile 2", rule: b))
    }

    // MARK: the catch-all

    func testCatchAllAloneOpensItsProfile() {
        let all = r("**", "Profile 1")
        XCTAssertEqual(resolve("other.example", .rules([all]), two, path: "/b"), .open(directory: "Profile 1", rule: all))
    }

    func testCatchAllLosesToEveryOtherMatchInBothOrders() {
        let all = r("**", "Profile 1")
        for other in [r("example.com", "Profile 2"), r("**.example.com", "Profile 2"), r("example.com/docs/*", "Profile 2")] {
            for list in [[all, other], [other, all]] {
                XCTAssertEqual(resolve("example.com", .rules(list), two, path: "/docs/x"), .open(directory: "Profile 2", rule: other), other.source)
                XCTAssertEqual(resolve("other.example", .rules(list), two, path: "/"), .open(directory: "Profile 1", rule: all), other.source)
            }
        }
    }

    func testTwoCatchAllsGoToTheFirst() {
        let a = r("**", "Profile 1"), b = r("**", "Profile 2")
        XCTAssertEqual(resolve("x.example", .rules([a, b]), two), .open(directory: "Profile 1", rule: a))
        XCTAssertEqual(resolve("x.example", .rules([b, a]), two), .open(directory: "Profile 2", rule: b))
    }

    func testMoreSpecificRuleWithMissingProfileIsNotReplacedByCatchAll() {
        let all = r("**", "Profile 1"), bad = r("example.com", "Nope")
        for list in [[all, bad], [bad, all]] {
            XCTAssertEqual(resolve("example.com", .rules(list), two), .picker(notes: [.ruleProfileMissing(rule: bad)]))
        }
    }

    func testCatchAllMatchesNoAbsentRuleHost() {
        XCTAssertEqual(resolve(nil, .rules([r("**", "Profile 1")]), two), .picker(notes: []))
    }

    func testBrokenFileWithCatchAllGivesNoRule() {
        XCTAssertEqual(resolve("a.example.com", .broken(line: 1, column: 5, reason: .catchAll), two),
                       .picker(notes: [.rulesBroken(line: 1, column: 5)]))
    }

    func testDirectoryBeforeDisplayName() {
        let x = r("a.example.com", "Profile 2")
        XCTAssertEqual(resolve("a.example.com", .rules([x]), two), .open(directory: "Profile 2", rule: x))
    }

    func testDisplayNameOpens() {
        let x = r("a.example.com", "Work")
        XCTAssertEqual(resolve("a.example.com", .rules([x]), two), .open(directory: "Profile 2", rule: x))
    }

    func testSharedDisplayName() {
        let x = r("a.example.com", "Same")
        let cat = ProfileCatalog.profiles([p("A", "Same"), p("B", "Same")])
        XCTAssertEqual(resolve("a.example.com", .rules([x]), cat), .picker(notes: [.ruleProfileAmbiguous(rule: x)]))
    }

    func testMissingProfile() {
        let x = r("a.example.com", "Nope")
        XCTAssertEqual(resolve("a.example.com", .rules([x]), two), .picker(notes: [.ruleProfileMissing(rule: x)]))
    }

    func testNoMatchAndAbsentHost() {
        let x = r("other.com", "Profile 1")
        XCTAssertEqual(resolve("a.example.com", .rules([x]), two), .picker(notes: []))
        let y = r("*.example.com", "Profile 1")
        XCTAssertEqual(resolve(nil, .rules([y]), two), .picker(notes: []))
    }

    func testUnreadableDirectoryOpensWhenFolderExists() {
        let x = r("a.example.com", "Profile 1")
        XCTAssertEqual(resolve("a.example.com", .rules([x]), .unreadable, folder: { $0 == "Profile 1" }),
                       .open(directory: "Profile 1", rule: x))
    }

    func testUnreadableDisplayName() {
        let x = r("a.example.com", "Work")
        XCTAssertEqual(resolve("a.example.com", .rules([x]), .unreadable),
                       .picker(notes: [.profilesUnreadable, .ruleProfileMissing(rule: x)]))
    }

    func testDeniedCatalog() {
        XCTAssertEqual(resolve(nil, .none, .denied), .picker(notes: [.profilesDenied]))
        let byName = r("a.example.com", "Work"), byFolder = r("a.example.com", "Profile 1")
        XCTAssertEqual(resolve("a.example.com", .rules([byName]), .denied),
                       .picker(notes: [.profilesDenied, .ruleProfileMissing(rule: byName)]))
        XCTAssertEqual(resolve("a.example.com", .rules([byFolder]), .denied, folder: { $0 == "Profile 1" }),
                       .open(directory: "Profile 1", rule: byFolder))
        XCTAssertEqual(resolve(nil, .broken(line: 3, column: 4), .denied, chrome: false),
                       .picker(notes: [.chromeNotFound, .profilesDenied, .rulesBroken(line: 3, column: 4)]))
    }

    func testChromeNotFoundWithMatchingRule() {
        let x = r("a.example.com", "Profile 1")
        XCTAssertEqual(resolve("a.example.com", .rules([x]), two, chrome: false), .picker(notes: [.chromeNotFound]))
    }

    func testNoteLists() {
        XCTAssertEqual(resolve(nil, .none, .unreadable), .picker(notes: [.profilesUnreadable]))
        XCTAssertEqual(resolve(nil, .broken(line: 3, column: 4), two, chrome: false),
                       .picker(notes: [.chromeNotFound, .rulesBroken(line: 3, column: 4)]))
        XCTAssertEqual(resolve(nil, .none, .profiles([])), .picker(notes: [.noProfiles]))
    }
}
