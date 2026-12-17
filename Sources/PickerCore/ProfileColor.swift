import Foundation

/// Chrome's stored colour values (D-16): signed 32-bit ARGB, shown with alpha forced opaque.
public enum ProfileColor {
    /// Converts a stored signed value to opaque ARGB.
    public static func opaqueARGB(fromStored value: Int64) -> UInt32 {
        UInt32(truncatingIfNeeded: value) | 0xFF00_0000
    }

    /// The colour of a profile entry: first of the keys that holds a number, else nil.
    static func argb(in entry: [String: Any]) -> UInt32? {
        for key in ["profile_highlight_color", "default_avatar_fill_color", "profile_color_seed"] {
            if let number = entry[key] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
                return opaqueARGB(fromStored: number.int64Value)
            }
        }
        return nil
    }
}
