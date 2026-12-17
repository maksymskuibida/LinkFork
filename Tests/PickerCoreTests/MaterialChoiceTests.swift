import XCTest
@testable import PickerCore

final class MaterialChoiceTests: XCTestCase {
    func testVersions() {
        XCTAssertEqual(MaterialChoice.for(major: 14, minor: 0), .vibrancy)
        XCTAssertEqual(MaterialChoice.for(major: 15, minor: 7), .vibrancy)
        XCTAssertEqual(MaterialChoice.for(major: 25, minor: 9), .vibrancy)
        XCTAssertEqual(MaterialChoice.for(major: 26, minor: 0), .liquidGlass)
        XCTAssertEqual(MaterialChoice.for(major: 26, minor: 1), .liquidGlass)
        XCTAssertEqual(MaterialChoice.for(major: 27, minor: 0), .liquidGlass)
    }
}
