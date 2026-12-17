import XCTest
@testable import PickerCore

final class PanelPlacementTests: XCTestCase {
    let main = ScreenArea(frame: PanelRect(x: 0, y: 0, width: 1000, height: 800),
                          visibleFrame: PanelRect(x: 0, y: 50, width: 1000, height: 725))
    let left = ScreenArea(frame: PanelRect(x: -800, y: 100, width: 800, height: 600),
                          visibleFrame: PanelRect(x: -800, y: 100, width: 800, height: 575))
    let size = PanelSize(width: 300, height: 200)

    private func place(_ x: Double, _ y: Double, screens: [ScreenArea]? = nil) -> PanelPoint {
        PanelPlacement.origin(pointer: PanelPoint(x: x, y: y), size: size, screens: screens ?? [main])
    }

    func testMiddle() {
        let o = place(500, 400)
        XCTAssertEqual(o.x, 508)
        XCTAssertEqual(o.y + size.height, 392)
    }

    func testRightEdge() {
        XCTAssertEqual(place(990, 400).x, 700)
    }

    func testLeftEdge() {
        let inset = ScreenArea(frame: PanelRect(x: 0, y: 0, width: 1000, height: 800),
                               visibleFrame: PanelRect(x: 20, y: 50, width: 980, height: 725))
        XCTAssertEqual(place(5, 400, screens: [inset]).x, 20)
    }

    func testTopEdge() {
        let o = place(500, 790)
        XCTAssertEqual(o.y + size.height, 775)
    }

    func testBottomEdge() {
        let o = place(500, 60)
        XCTAssertEqual(o.y, 50)
    }

    func testCorner() {
        let o = place(1000, 50)
        XCTAssertEqual(o.x, 700); XCTAssertEqual(o.y, 50)
    }

    func testSecondScreenNegativeOrigin() {
        let o = place(-400, 400, screens: [main, left])
        XCTAssertEqual(o.x, -392)
        XCTAssertEqual(o.y + size.height, 392)
        let edge = place(-10, 400, screens: [main, left])
        XCTAssertEqual(edge.x, -300)
        let low = place(-400, 110, screens: [main, left])
        XCTAssertEqual(low.y, 100)
    }
}
