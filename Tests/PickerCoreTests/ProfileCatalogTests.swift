import Foundation
import XCTest
@testable import PickerCore

final class ProfileCatalogTests: XCTestCase {
    private func parse(_ json: String) -> ProfileCatalog {
        ProfileCatalog.parse(.success(Data(json.utf8)))
    }

    private func list(_ c: ProfileCatalog, file: StaticString = #filePath, line: UInt = #line) -> [Profile] {
        guard case .profiles(let l) = c else { XCTFail("unreadable", file: file, line: line); return [] }
        return l
    }

    private func cache(_ entries: [(String, String)], order: [String]? = nil) -> String {
        let body = entries.map { "\"\($0.0)\": {\"name\": \"\($0.1)\"}" }.joined(separator: ",")
        let ord = order.map { ",\"profiles_order\": [" + $0.map { "\"\($0)\"" }.joined(separator: ",") + "]" } ?? ""
        return "{\"profile\": {\"info_cache\": {\(body)}\(ord)}}"
    }

    private func one(_ fields: String) -> Profile? {
        list(parse("{\"profile\":{\"info_cache\":{\"Default\":{\"name\":\"Ada\"\(fields)}}}}")).first
    }

    func testOrderFollowsList() {
        let c = parse(cache([("Default", "Ada"), ("Profile 1", "bob"), ("Profile 2", "Carol")],
                            order: ["Profile 2", "Default", "Profile 1"]))
        XCTAssertEqual(list(c).map(\.directory), ["Profile 2", "Default", "Profile 1"])
    }

    func testPartialListThenRestByNameIgnoringCase() {
        let c = parse(cache([("Default", "Zed"), ("Profile 1", "bob"), ("Profile 2", "Alice"), ("Profile 3", "Carol")],
                            order: ["Profile 3", "Default"]))
        XCTAssertEqual(list(c).map(\.name), ["Carol", "Zed", "Alice", "bob"])
    }

    func testNoListSortsIgnoringCase() {
        let c = parse(cache([("Default", "bob"), ("Profile 1", "Alice"), ("Profile 2", "Carol")]))
        XCTAssertEqual(list(c).map(\.name), ["Alice", "bob", "Carol"])
    }

    func testColourFromEachKey() {
        XCTAssertEqual(one(",\"profile_highlight_color\": 4278190335")?.colorARGB, 0xFF0000FF)
        XCTAssertEqual(one(",\"default_avatar_fill_color\": 4278255360")?.colorARGB, 0xFF00FF00)
        XCTAssertEqual(one(",\"profile_color_seed\": 4294901760")?.colorARGB, 0xFFFF0000)
    }

    func testFirstKeyWinsAndFallsBackPerProfile() {
        XCTAssertEqual(one(",\"profile_highlight_color\": 4278190335,\"profile_color_seed\": 4294901760")?.colorARGB, 0xFF0000FF)
        XCTAssertEqual(one(",\"profile_highlight_color\": \"x\",\"profile_color_seed\": 4294901760")?.colorARGB, 0xFFFF0000)
    }

    func testNegativeValueAndAlphaForcedOpaque() {
        XCTAssertEqual(one(",\"profile_highlight_color\": -14575885")?.colorARGB, 0xFF2196F3)
        XCTAssertEqual(one(",\"profile_highlight_color\": 1193046")?.colorARGB, 0xFF123456)
        XCTAssertEqual(one(",\"profile_highlight_color\": 2000000000")?.colorARGB, UInt32(2000000000) | 0xFF000000)
    }

    func testNoColourKeyGivesNone() {
        XCTAssertNil(one("")?.colorARGB)
    }

    func testPictureNameWithSlashDropped() {
        XCTAssertNil(one(",\"gaia_picture_file_name\": \"a/b.png\"")?.pictureFileName)
        XCTAssertNil(one(",\"gaia_picture_file_name\": \"\"")?.pictureFileName)
        XCTAssertEqual(one(",\"gaia_picture_file_name\": \"p.png\"")?.pictureFileName, "p.png")
    }

    func testUnreadable() {
        XCTAssertEqual(parse("not json"), .unreadable)
        XCTAssertEqual(parse("{\"profile\": {}}"), .unreadable)
        XCTAssertEqual(ProfileCatalog.parse(.success(Data())), .unreadable)
        XCTAssertEqual(ProfileCatalog.parse(.failure(.other)), .unreadable)
    }

    func testDeniedReadGivesDeniedAndAnswersLookupsAsUnreadable() {
        let c = ProfileCatalog.parse(.failure(.denied))
        XCTAssertEqual(c, .denied)
        XCTAssertNil(c.profile(directory: "Default"))
        XCTAssertTrue(c.profiles(named: "Ada").isEmpty)
        XCTAssertEqual(ProfileCatalog.parse(.failure(.other)), .unreadable)
    }

    func testEmptyInfoCache() {
        XCTAssertEqual(parse("{\"profile\":{\"info_cache\":{}}}"), .profiles([]))
    }

    func testLookups() {
        let c = parse(cache([("Default", "Ada"), ("Profile 1", "Ada"), ("Profile 2", "bob")]))
        XCTAssertEqual(c.profile(directory: "Profile 2")?.name, "bob")
        XCTAssertNil(c.profile(directory: "nope"))
        XCTAssertEqual(c.profiles(named: "Ada").count, 2)
        XCTAssertTrue(ProfileCatalog.unreadable.profiles(named: "Ada").isEmpty)
    }

    private func fixture(_ name: String) throws -> [Profile] {
        let data = try Data(contentsOf: FixturePaths.localState(name))
        return list(ProfileCatalog.parse(.success(data)))
    }

    func testFixturesGiveEveryProfile() throws {
        for (name, count) in [("chrome-1", 1), ("chrome-3", 3), ("chrome-12", 12)] {
            let profiles = try fixture(name)
            XCTAssertEqual(profiles.count, count, name)
            for p in profiles {
                XCTAssertTrue(FileManager.default.fileExists(
                    atPath: FixturePaths.chromeData(name).appendingPathComponent(p.directory)
                        .appendingPathComponent("Preferences").path), p.directory)
            }
        }
        let three = try fixture("chrome-3")
        XCTAssertEqual(three.map(\.directory), ["Profile 1", "Profile 2", "Default"])
        XCTAssertEqual(three[0].pictureFileName, "Google Profile Picture.png")
        XCTAssertNil(three[1].colorARGB)
    }

    func testUnreadableFixture() throws {
        let data = try Data(contentsOf: FixturePaths.localState("chrome-unreadable"))
        XCTAssertEqual(ProfileCatalog.parse(.success(data)), .unreadable)
    }
}
