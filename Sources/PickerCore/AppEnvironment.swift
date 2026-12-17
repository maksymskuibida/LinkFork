import Foundation

/// The file of `LINKFORK_SYSTEM_RECORD` and whether system requests fail (D-19, D-27).
public struct SystemRecordSwitch: Equatable, Sendable {
    public let file: URL
    public let failRequests: Bool
    public init(file: URL, failRequests: Bool) {
        self.file = file
        self.failRequests = failRequests
    }
}

/// Whether the welcome window shows at launch (D-27).
public enum WelcomePolicy {
    public static func showAtLaunch(isTestInstance: Bool, forced: Bool, alreadyShown: Bool) -> Bool {
        forced || (!isTestInstance && !alreadyShown)
    }
}

/// The app's folders, file paths and test switches, read once at launch (C-1, D-19).
public struct AppEnvironment: Equatable {
    public let chromeDataFolder: URL
    public let localStatePath: URL
    public let supportFolder: URL
    public let rulesPath: URL
    public let logFolder: URL
    public let chromeForcedAbsent: Bool
    public let launchRecordFile: URL?
    public let localStateDelay: Duration?
    public let pickerTimeout: Duration?
    public let localStateForcedDenied: Bool
    public let systemRecord: SystemRecordSwitch?
    public let showWelcomeAtLaunch: Bool
    public let isTestInstance: Bool

    public init(environment: [String: String], home: URL) {
        func folder(_ name: String, _ fallback: String) -> URL {
            if let v = environment[name], !v.isEmpty {
                return Self.absolute(v)
            }
            return home.appendingPathComponent(fallback, isDirectory: true)
        }
        chromeDataFolder = folder("LINKFORK_CHROME_DATA", "Library/Application Support/Google/Chrome")
        localStatePath = chromeDataFolder.appendingPathComponent("Local State", isDirectory: false)
        supportFolder = folder("LINKFORK_SUPPORT_DIR", "Library/Application Support/LinkFork")
        rulesPath = supportFolder.appendingPathComponent("rules.json", isDirectory: false)
        logFolder = folder("LINKFORK_LOG_DIR", "Library/Logs/LinkFork")
        chromeForcedAbsent = environment["LINKFORK_CHROME"] == "absent"
        if let v = environment["LINKFORK_LAUNCH_RECORD"], !v.isEmpty {
            launchRecordFile = Self.absolute(v)
        } else {
            launchRecordFile = nil
        }
        localStateDelay = Self.milliseconds(environment["LINKFORK_LOCAL_STATE_DELAY_MS"])
        pickerTimeout = Self.milliseconds(environment["LINKFORK_PICKER_TIMEOUT_MS"])
        localStateForcedDenied = environment["LINKFORK_LOCAL_STATE_ERROR"] == "denied"
        showWelcomeAtLaunch = environment["LINKFORK_SHOW_WELCOME"] == "1"
        let rawRecord = environment["LINKFORK_SYSTEM_RECORD"] ?? ""
        let failPrefix = "fail:"
        let failing = rawRecord.hasPrefix(failPrefix)
        let recordPath = failing ? String(rawRecord.dropFirst(failPrefix.count)) : rawRecord
        systemRecord = recordPath.isEmpty
            ? nil : SystemRecordSwitch(file: Self.absolute(recordPath), failRequests: failing)
        func isSet(_ name: String) -> Bool { !(environment[name] ?? "").isEmpty }
        isTestInstance = ["LINKFORK_CHROME_DATA", "LINKFORK_SUPPORT_DIR", "LINKFORK_LOG_DIR",
                          "LINKFORK_LAUNCH_RECORD"].contains(where: isSet) || systemRecord != nil
    }

    /// Drops every `LINKFORK_*` key unless the build is a test build (D-19, TH-7, TH-13).
    public static func effectiveEnvironment(_ environment: [String: String], isTestBuild: Bool) -> [String: String] {
        if isTestBuild { return environment }
        return environment.filter { !$0.key.hasPrefix("LINKFORK_") }
    }

    /// The environment of this process and the current user's home folder (C-1).
    public static func current() -> AppEnvironment {
        AppEnvironment(
            environment: effectiveEnvironment(
                ProcessInfo.processInfo.environment,
                isTestBuild: Bundle.main.object(forInfoDictionaryKey: "LinkForkTestBuild") as? Bool == true),
            home: FileManager.default.homeDirectoryForCurrentUser)
    }

    /// A relative path is resolved against the working folder at launch, once.
    private static func absolute(_ path: String) -> URL {
        if path.hasPrefix("/") { return URL(fileURLWithPath: path) }
        return URL(fileURLWithPath: path, relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath)).absoluteURL
    }

    /// Counts only a whole value of ASCII digits that parses as a UInt32 (TH-7).
    private static func milliseconds(_ value: String?) -> Duration? {
        guard let value, !value.isEmpty,
              value.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }),
              let n = UInt32(value) else { return nil }
        return .milliseconds(Int64(n))
    }
}
