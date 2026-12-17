import Foundation

/// Appends the timed event lines of D-18. It takes only a fixed event and integers,
/// so no URL, host, rule or profile can be written (R-13, TH-6).
public final class EventLog: @unchecked Sendable {
    public enum Event: String, CaseIterable {
        case processStarted = "process-started"
        case urlArrived = "url-arrived"
        case linkRefused = "link-refused"
        case pickerShown = "picker-shown"
        case ruleMatched = "rule-matched"
        case launchFailed = "launch-failed"
        case accessSettingsOpened = "access-settings-opened"
        case ruleSaved = "rule-saved"
        case handoffStarted = "handoff-started"
        case handoffSocket = "handoff-socket"
        case handoffOpen = "handoff-open"
        case chromeActive = "chrome-active"
    }

    static let maxBytes: UInt64 = 1_048_576
    static let checkEvery = 1000

    private let folder: URL
    private let now: () -> Date
    private let lock = NSLock()
    private var handle: FileHandle?
    private var linesSinceCheck = 0

    private var logURL: URL { folder.appendingPathComponent("events.log") }
    private var rotatedURL: URL { folder.appendingPathComponent("events.log.1") }

    public init(folder: URL, now: @escaping () -> Date = { Date() }) {
        self.folder = folder
        self.now = now
        lock.lock()
        defer { lock.unlock() }
        rotateIfNeeded()
    }

    /// `<seconds.micro> <event> seq=<n>`
    public func write(_ event: Event, seq: Int) {
        append(event, "seq=\(seq)")
    }

    /// `<seconds.micro> process-started pid=<n> kernel-start=<seconds.micro>`
    public func writeProcessStarted(pid: Int, kernelStartMicroseconds: Int) {
        append(.processStarted, "pid=\(pid) kernel-start=\(Self.format(micro: kernelStartMicroseconds))")
    }

    /// The same, from the kernel start time of `ProcessStart`.
    public func writeProcessStarted(pid: Int, kernelStart: Date) {
        let micro = Int((kernelStart.timeIntervalSince1970 * 1_000_000).rounded())
        writeProcessStarted(pid: pid, kernelStartMicroseconds: micro)
    }

    static func format(micro: Int) -> String {
        let sec = micro / 1_000_000
        let frac = micro % 1_000_000
        let f = String(frac)
        return "\(sec)." + String(repeating: "0", count: 6 - f.count) + f
    }

    private func append(_ event: Event, _ fields: String) {
        lock.lock()
        defer { lock.unlock() }
        let micro = Int((now().timeIntervalSince1970 * 1_000_000).rounded())
        let line = "\(Self.format(micro: micro)) \(event.rawValue) \(fields)\n"
        if handle == nil { openHandle() }
        guard let handle else { return }
        do { try handle.write(contentsOf: Data(line.utf8)) } catch { return }
        linesSinceCheck += 1
        if linesSinceCheck >= Self.checkEvery { rotateIfNeeded() }
    }

    private func openHandle() {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            if !fm.fileExists(atPath: logURL.path) {
                guard fm.createFile(atPath: logURL.path, contents: nil) else { return }
            }
            let h = try FileHandle(forWritingTo: logURL)
            try h.seekToEnd()
            handle = h
        } catch {
            handle = nil
        }
    }

    /// Checks the size; a log over 1 MB is renamed to events.log.1 and started afresh.
    private func rotateIfNeeded() {
        linesSinceCheck = 0
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let size = (try? fm.attributesOfItem(atPath: logURL.path)[.size] as? NSNumber)?.uint64Value ?? 0
        guard size > Self.maxBytes else { return }
        try? handle?.close()
        handle = nil
        try? fm.removeItem(at: rotatedURL)
        try? fm.moveItem(at: logURL, to: rotatedURL)
        openHandle()
    }
}
