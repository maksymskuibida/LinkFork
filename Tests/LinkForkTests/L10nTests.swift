import Foundation
import XCTest
import PickerCore
@testable import LinkFork

final class L10nTests: XCTestCase {
    private var saved: Bundle!
    override func setUp() { saved = L10n.bundle }
    override func tearDown() { L10n.bundle = saved }

    func testKnownKeyGivesFormattedEnglish() throws {
        let path = FileManager.default.currentDirectoryPath + "/Resources"
        L10n.bundle = try XCTUnwrap(Bundle(path: path))
        XCTAssertEqual(L10n.string(.pickerQueueWaiting, 3), "3 more waiting")
        XCTAssertEqual(L10n.string(.statusMenuQuit), "Quit")
    }

    func testMissingKeyGivesEmptyString() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let lproj = dir.appendingPathComponent("en.lproj")
        try FileManager.default.createDirectory(at: lproj, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try "\"status.menu.quit\" = \"Quit\";\n".write(to: lproj.appendingPathComponent("Localizable.strings"), atomically: true, encoding: .utf8)
        L10n.bundle = try XCTUnwrap(Bundle(path: dir.path))
        XCTAssertEqual(L10n.string(.statusMenuQuit), "Quit")
        XCTAssertEqual(L10n.string(.statusAlertOk), "")
    }
}
