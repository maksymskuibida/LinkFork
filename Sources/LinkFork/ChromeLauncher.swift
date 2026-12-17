import AppKit
import PickerCore

/// The replaceable focus step around a launch (D-13, D-17, finding r9.1); tests pass a fake.
@MainActor
protocol ChromeFocus: AnyObject {
  /// Keeps the frontmost application for this launch.
  func noteFrontmost()
  /// Yields this app's activation to Chrome; does nothing when this app is not active.
  func yield()
  /// Brings the earliest-started running Chrome to the front.
  func bringForward()
  /// Hides this app when it is still active, so focus returns to the app the user was in.
  func giveBack()
  /// Calls `onActive` once, at the first report that Chrome became the active application, and
  /// for at most 3 seconds after this call (D-40, R-28).
  func watchActivation(_ onActive: @escaping @MainActor () -> Void)
}

/// Watches one notification for at most `window` and fires once (D-40, R-28, finding F-183).
/// It adds one observer on the main queue and one work item after `window`, and removes both
/// at the first match or at the end of the window, so a second notification, or one after the
/// window, calls nothing. While it runs, the observer and the work item keep it alive.
@MainActor
final class ActivationWatch {
  nonisolated static let defaultWindow: Duration = .seconds(3)

  private let center: NotificationCenter
  private let name: Notification.Name
  private let window: Duration
  private let matches: (Notification) -> Bool
  private var observer: NSObjectProtocol?
  private var timeout: DispatchWorkItem?

  init(
    center: NotificationCenter, name: Notification.Name,
    window: Duration = ActivationWatch.defaultWindow,
    matches: @escaping (Notification) -> Bool
  ) {
    self.center = center
    self.name = name
    self.window = window
    self.matches = matches
  }

  func start(_ onFire: @escaping @MainActor () -> Void) {
    end()
    observer = center.addObserver(forName: name, object: nil, queue: .main) { [self] note in
      MainActor.assumeIsolated {
        guard observer != nil, matches(note) else { return }
        end()
        onFire()
      }
    }
    let item = DispatchWorkItem { [self] in
      MainActor.assumeIsolated { end() }
    }
    timeout = item
    let parts = window.components
    let seconds = Double(parts.seconds) + Double(parts.attoseconds) / 1e18
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
  }

  private func end() {
    if let observer { center.removeObserver(observer) }
    observer = nil
    timeout?.cancel()
    timeout = nil
  }
}

/// The system focus step: real activation, never used by tests.
@MainActor
final class SystemChromeFocus: ChromeFocus {
  private var noted: NSRunningApplication?
  private var observer: NSObjectProtocol?
  private var timeout: DispatchWorkItem?
  private let isIdle: @MainActor () -> Bool

  init(isIdle: @escaping @MainActor () -> Bool) {
    self.isIdle = isIdle
  }

  func noteFrontmost() {
    noted = NSWorkspace.shared.frontmostApplication
  }

  func yield() {
    NSApp.yieldActivation(toApplicationWithBundleIdentifier: ChromeLauncher.bundleIdentifier)
  }

  func bringForward() {
    if let chrome = Self.earliestChrome() {
      chrome.activate(options: [])
      return
    }
    watchForLaunch()
  }

  func giveBack() {
    if NSApp.isActive { NSApp.hide(nil) }
  }

  /// One watch per call, kept alive by its own observer until it ends (R-28, F-183); apart from
  /// the cold-start watch below.
  func watchActivation(_ onActive: @escaping @MainActor () -> Void) {
    ActivationWatch(
      center: NSWorkspace.shared.notificationCenter,
      name: NSWorkspace.didActivateApplicationNotification,
      matches: { note in
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        return app?.bundleIdentifier == ChromeLauncher.bundleIdentifier
      }
    ).start(onActive)
  }

  /// The earliest-started, not terminated Chrome: the long-running one that opened the window,
  /// not the short-lived copy `open -n` may still list.
  private static func earliestChrome() -> NSRunningApplication? {
    NSRunningApplication.runningApplications(
      withBundleIdentifier: ChromeLauncher.bundleIdentifier
    )
    .filter { !$0.isTerminated }
    .min { ($0.launchDate ?? .distantFuture) < ($1.launchDate ?? .distantFuture) }
  }

  /// Cold start with no Chrome listed yet: watch for it for at most 5 seconds.
  private func watchForLaunch() {
    stopWatching()
    observer = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
    ) { [weak self] note in
      let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
      guard app?.bundleIdentifier == ChromeLauncher.bundleIdentifier else { return }
      MainActor.assumeIsolated { self?.chromeAppeared() }
    }
    let item = DispatchWorkItem { [weak self] in
      MainActor.assumeIsolated { self?.stopWatching() }
    }
    timeout = item
    DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: item)
  }

  private func chromeAppeared() {
    stopWatching()
    guard isIdle() else { return }
    let front = NSWorkspace.shared.frontmostApplication
    let me = NSRunningApplication.current
    guard front == nil || front == noted || front == me else { return }
    Self.earliestChrome()?.activate(options: [])
  }

  private func stopWatching() {
    if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    observer = nil
    timeout?.cancel()
    timeout = nil
  }
}

/// C-5, C-24: finds Chrome and hands a link to it. A running Chrome gets the link through its own
/// single-instance channel first (D-40); everything else, and a cold start, goes by today's
/// `/usr/bin/open` with a `LaunchCommand` array, never a shell (D-13, TH-1).
final class ChromeLauncher: ChromePort {
  static let bundleIdentifier = "com.google.Chrome"

  private let forcedAbsent: Bool
  private let recordFile: URL?
  private let executable: URL
  private let lock = NSLock()
  private let customFocus: ChromeFocus?
  private var systemFocus: ChromeFocus?
  private let events: EventPort?
  private let singleton: ChromeSingletonPort
  private let handoffTimeout: Duration
  /// One serial queue for every send, so a send never runs on the main queue (D-40).
  private let handoffQueue = DispatchQueue(label: "linkfork.chrome-handoff")

  /// The only folder this launcher ever asks the channel about.
  let chromeData: URL

  /// Read when `open` exits, so no focus call lands over a picker or a queued link (D-17).
  var isIdle: @MainActor () -> Bool
  var hasQueuedLinks: @MainActor () -> Bool

  init(
    environment: AppEnvironment,
    executable: URL = URL(fileURLWithPath: "/usr/bin/open"),
    focus: ChromeFocus? = nil,
    isIdle: @escaping @MainActor () -> Bool = { true },
    hasQueuedLinks: @escaping @MainActor () -> Bool = { false },
    events: EventPort? = nil,
    singleton: ChromeSingletonPort? = nil,
    handoffTimeout: Duration? = nil
  ) {
    self.customFocus = focus
    self.isIdle = isIdle
    self.hasQueuedLinks = hasQueuedLinks
    self.forcedAbsent = environment.chromeForcedAbsent
    self.recordFile = environment.launchRecordFile
    self.executable = executable
    self.events = events
    // nil means the shipped wiring: the real client and its 2-second default (D-40). The caller
    // can pass nil to ask for exactly that, so a test proves the defaults by leaving them out.
    self.singleton = singleton ?? ChromeSingletonClient()
    self.handoffTimeout = handoffTimeout ?? ChromeSingletonClient.defaultTimeout
    self.chromeData = environment.chromeDataFolder
  }

  func isChromeFound() -> Bool {
    if forcedAbsent { return false }
    return NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleIdentifier) != nil
  }

  /// D-40's order: log, record branch, watch for Chrome active, yield, build the message, ask for
  /// the channel, send on the launcher's queue, then the route's outcome on the main queue.
  func launch(_ command: LaunchCommand, seq: Int) -> Bool {
    events?.write(.handoffStarted, seq: seq)
    if let recordFile { return record(command.arguments, to: recordFile) }
    // The coordinator calls from the main actor. A queued link means the next picker shows at
    // once, so no yield then (F-153).
    let focus: ChromeFocus = MainActor.assumeIsolated {
      let focus = customFocus ?? systemFocusStep()
      let events = self.events
      focus.watchActivation { events?.write(.chromeActive, seq: seq) }
      if !hasQueuedLinks() {
        focus.noteFrontmost()
        focus.yield()
      }
      return focus
    }
    guard
      let message = SingletonMessage.encode(
        program: chromeProgramPath(), currentDirectory: "/", arguments: command.chromeArguments),
      let socket = singleton.channel(chromeData: chromeData)
    else { return runOpen(command, seq: seq, focus: focus) }

    // C-24: this hand-off's time counts from here, not from the start of its send (F-193).
    let deadline = ContinuousClock.now + handoffTimeout
    let singleton = self.singleton
    handoffQueue.async { [self] in
      let left = deadline - ContinuousClock.now
      var reply: Data?
      if left > .zero { reply = singleton.send(message, to: socket, timeout: left) }
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          self.finishHandoff(reply: reply, command: command, seq: seq, focus: focus)
        }
      }
    }
    return true
  }

  @MainActor
  private func finishHandoff(reply: Data?, command: LaunchCommand, seq: Int, focus: ChromeFocus) {
    if let reply, SingletonMessage.isAcknowledgement(reply) {
      events?.write(.handoffSocket, seq: seq)
      if isIdle() { focus.bringForward() }
      return
    }
    // Any other reply, no reply or no time left: today's launch, up to `handoffTimeout` later.
    if !runOpen(command, seq: seq, focus: focus) {
      events?.write(.launchFailed, seq: seq)
      if isIdle() { focus.giveBack() }
    }
  }

  /// Chrome's executable, as the process of `chromeArguments` names itself in the message.
  private func chromeProgramPath() -> String {
    let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleIdentifier)
    return app?.appendingPathComponent("Contents/MacOS/Google Chrome").path ?? "Google Chrome"
  }

  /// Today's launch, the only `open` process the launcher runs (D-40): both the fallback and a
  /// launch with no channel come here. Returns whether the process started.
  private func runOpen(_ command: LaunchCommand, seq: Int, focus: ChromeFocus) -> Bool {
    events?.write(.handoffOpen, seq: seq)
    let process = Process()
    process.executableURL = executable
    process.arguments = command.arguments
    process.terminationHandler = { [weak self] finished in
      let status = finished.terminationStatus
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          guard let self, self.isIdle() else { return }
          if status == 0 { focus.bringForward() } else { focus.giveBack() }
        }
      }
    }
    do {
      try process.run()
      return true
    } catch {
      return false
    }
  }

  @MainActor
  private func systemFocusStep() -> ChromeFocus {
    if let systemFocus { return systemFocus }
    let made = SystemChromeFocus(isIdle: { [weak self] in self?.isIdle() ?? true })
    systemFocus = made
    return made
  }

  /// D-19: one JSON line per launch instead of starting Chrome.
  private func record(_ arguments: [String], to file: URL) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    guard
      var line = try? JSONSerialization.data(
        withJSONObject: arguments, options: [.withoutEscapingSlashes])
    else { return false }
    line.append(0x0A)
    let fm = FileManager.default
    do {
      try fm.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      if !fm.fileExists(atPath: file.path) { _ = fm.createFile(atPath: file.path, contents: nil) }
      let handle = try FileHandle(forWritingTo: file)
      defer { try? handle.close() }
      try handle.seekToEnd()
      try handle.write(contentsOf: line)
      return true
    } catch {
      return false
    }
  }
}
