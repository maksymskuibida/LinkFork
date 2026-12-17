/// The only argument arrays the launcher may run with `/usr/bin/open` (D-13, D-40, TH-1, TH-2).
/// Each starts with `-g`: the launcher brings Chrome to the front itself (D-13, finding r9.1).
/// `chromeArguments` is the list that follows `--args`; it is built once here, so the `open` array and the
/// single-instance message (D-40, C-22) can never disagree. No window switch is added (R-31, D-41).
public struct LaunchCommand: Equatable {
    /// What Chrome receives on its command line: the profile or incognito switch if any, then the exact link last.
    public let chromeArguments: [String]

    /// The full `/usr/bin/open` array: the shared prefix followed by `chromeArguments`.
    public var arguments: [String] {
        ["-g", "-na", "Google Chrome", "--args"] + chromeArguments
    }

    private init(chromeArguments: [String]) {
        self.chromeArguments = chromeArguments
    }

    public static func profile(directory: String, link: Link) -> LaunchCommand {
        LaunchCommand(chromeArguments: ["--profile-directory=" + directory, link.exactString])
    }

    public static func incognito(link: Link) -> LaunchCommand {
        LaunchCommand(chromeArguments: ["--incognito", link.exactString])
    }

    public static func open(link: Link) -> LaunchCommand {
        LaunchCommand(chromeArguments: [link.exactString])
    }
}
