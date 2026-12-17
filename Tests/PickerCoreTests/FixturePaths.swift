import Foundation

enum FixturePaths {
    /// The repository's Fixtures folder, found from this file's own path (tests are never in the bundle).
    static var root: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures", isDirectory: true)
    }

    static func chromeData(_ name: String) -> URL {
        root.appendingPathComponent(name, isDirectory: true)
    }

    static func localState(_ name: String) -> URL {
        chromeData(name).appendingPathComponent("Local State")
    }
}
