import Foundation

/// Plain geometry in AppKit screen coordinates (y up), so this file needs no AppKit or CoreGraphics.
public struct PanelPoint: Equatable {
    public var x: Double
    public var y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
}

public struct PanelSize: Equatable {
    public var width: Double
    public var height: Double
    public init(width: Double, height: Double) { self.width = width; self.height = height }
}

public struct PanelRect: Equatable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
    public var minX: Double { x }
    public var minY: Double { y }
    public var maxX: Double { x + width }
    public var maxY: Double { y + height }

    func holdsInclusive(_ p: PanelPoint) -> Bool {
        p.x >= minX && p.x <= maxX && p.y >= minY && p.y <= maxY
    }
}

/// A screen's full frame and its visible frame (clear of the menu bar and the Dock).
public struct ScreenArea: Equatable {
    public var frame: PanelRect
    public var visibleFrame: PanelRect

    public init(frame: PanelRect, visibleFrame: PanelRect) {
        self.frame = frame
        self.visibleFrame = visibleFrame
    }
}

/// Where the panel goes (R-5, D-17): top-left corner 8 pt right of and 8 pt below the pointer,
/// moved only as far as needed to sit inside the visible frame of the pointer's screen.
public enum PanelPlacement {
    public static let offset: Double = 8

    /// The bottom-left origin of the panel.
    public static func origin(pointer: PanelPoint, size: PanelSize, screens: [ScreenArea]) -> PanelPoint {
        var x = pointer.x + offset
        var top = pointer.y - offset
        guard let screen = screens.first(where: { $0.frame.holdsInclusive(pointer) }) ?? screens.first else {
            return PanelPoint(x: x, y: top - size.height)
        }
        let visible = screen.visibleFrame
        if x + size.width > visible.maxX { x = visible.maxX - size.width }
        if x < visible.minX { x = visible.minX }
        if top - size.height < visible.minY { top = visible.minY + size.height }
        // A panel taller than the visible frame keeps its top edge in view.
        if top > visible.maxY { top = visible.maxY }
        return PanelPoint(x: x, y: top - size.height)
    }
}
