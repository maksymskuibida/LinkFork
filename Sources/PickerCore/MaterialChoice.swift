import Foundation

/// The picker's background material, chosen at run time from the macOS version (D-10, R-11).
public enum MaterialChoice: Equatable, Sendable {
    case liquidGlass
    case vibrancy

    /// Liquid Glass for macOS 26.0 and later, the popover vibrancy material before.
    public static func `for`(major: Int, minor: Int) -> MaterialChoice {
        major >= 26 ? .liquidGlass : .vibrancy
    }
}
