import XCTest

@testable import LinkFork
@testable import PickerCore

/// A fake channel port: records what it is asked and told to send, answers with the bytes it is
/// given, and returns a channel only when it is given one. `send` runs on the launcher's own
/// background queue, as the real client does (D-40, C-23).
final class FakeSingleton: ChromeSingletonPort, @unchecked Sendable {
  struct Send {
    let message: Data
    let socket: URL
    let timeout: Duration
    let onMainThread: Bool
  }

  private let lock = NSLock()
  private var channelResult: URL?
  private var replyBytes: Data?
  private var delay: TimeInterval = 0
  private var asked: [URL] = []
  private var sent: [Send] = []

  init(channel: URL? = nil, reply: Data? = nil, sendDelay: TimeInterval = 0) {
    channelResult = channel
    replyBytes = reply
    delay = sendDelay
  }

  var channelAsks: [URL] { lock.withLock { asked } }
  var sends: [Send] { lock.withLock { sent } }

  func channel(chromeData: URL) -> URL? {
    lock.withLock {
      asked.append(chromeData)
      return channelResult
    }
  }

  func send(_ message: Data, to socket: URL, timeout: Duration) -> Data? {
    let (wait, answer): (TimeInterval, Data?) = lock.withLock {
      sent.append(
        Send(
          message: message, socket: socket, timeout: timeout, onMainThread: Thread.isMainThread))
      return (delay, replyBytes)
    }
    if wait > 0 { Thread.sleep(forTimeInterval: wait) }
    return answer
  }
}

/// Records event names with their seqs and when they came; a test waits for one by name.
final class HandoffEvents: EventPort, @unchecked Sendable {
  private let lock = NSLock()
  private var entries: [(event: EventLog.Event, seq: Int, at: ContinuousClock.Instant)] = []
  private var waiters: [(event: EventLog.Event, seq: Int, expectation: XCTestExpectation)] = []

  func write(_ event: EventLog.Event, seq: Int) {
    let ready: [XCTestExpectation] = lock.withLock {
      entries.append((event, seq, ContinuousClock.now))
      let hit = waiters.filter { $0.event == event && $0.seq == seq }.map(\.expectation)
      waiters.removeAll { $0.event == event && $0.seq == seq }
      return hit
    }
    ready.forEach { $0.fulfill() }
  }

  func names(seq: Int) -> [EventLog.Event] {
    lock.withLock { entries.filter { $0.seq == seq }.map(\.event) }
  }

  func time(of event: EventLog.Event, seq: Int) -> ContinuousClock.Instant? {
    lock.withLock { entries.first { $0.event == event && $0.seq == seq }?.at }
  }

  /// Fulfilled when the line is written, or at once when it already was.
  func expect(_ event: EventLog.Event, seq: Int) -> XCTestExpectation {
    let expectation = XCTestExpectation(description: "\(event.rawValue) seq=\(seq)")
    let already = lock.withLock {
      let have = entries.contains { $0.event == event && $0.seq == seq }
      if !have { waiters.append((event, seq, expectation)) }
      return have
    }
    if already { expectation.fulfill() }
    return expectation
  }
}

extension XCTestCase {
  /// Waits for the work already queued on the main queue, so a test asserts after a main-queue hop (P-5).
  func drainMainQueue() {
    let hop = expectation(description: "main queue hop")
    DispatchQueue.main.async { hop.fulfill() }
    wait(for: [hop], timeout: 5)
  }

  /// Lets the run loop run for `seconds` while nothing is expected.
  func runLoop(for seconds: TimeInterval) {
    let quiet = expectation(description: "quiet")
    quiet.isInverted = true
    wait(for: [quiet], timeout: seconds)
  }
}

/// C-24, D-40, R-28, R-30: the channel route, the fallback, the focus rules on both, the per-hand-off
/// deadline and the activation watch.
@MainActor
final class ChromeHandoffTests: XCTestCase {
  private var folder: URL!
  private var chromeData: URL!
  private var idle = true
  private var queued = false
  private var onIdleRead: (() -> Void)?

  override func setUpWithError() throws {
    folder = FileManager.default.temporaryDirectory.appendingPathComponent(
      "ch-" + UUID().uuidString, isDirectory: true)
    chromeData = folder.appendingPathComponent("chrome-data", isDirectory: true)
    try FileManager.default.createDirectory(at: chromeData, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws {
    try? FileManager.default.removeItem(at: folder)
  }

  private let socket = URL(fileURLWithPath: "/tmp/fake-chrome-socket")
  private var missing: String { folder.appendingPathComponent("no-such-open").path }
  private let ack = Data("ACK".utf8)

  /// The only place in this file that builds a launcher. `executable` has no default, so a case
  /// must name its stand-in and none can run the system opener; the home folder and the Chrome data
  /// folder are under the test's folder, so none reaches the human's own Chrome (P-1, P-2, F-199).
  private func makeLauncher(
    executable: String, focus: FakeFocus, port: FakeSingleton, events: HandoffEvents,
    extra: [String: String] = [:], handoffTimeout: Duration? = nil
  ) -> ChromeLauncher {
    var environment = ["LINKFORK_CHROME_DATA": chromeData.path]
    environment.merge(extra) { _, new in new }
    return ChromeLauncher(
      environment: AppEnvironment(environment: environment, home: folder),
      executable: URL(fileURLWithPath: executable), focus: focus,
      isIdle: { [unowned self] in
        self.onIdleRead?()
        return self.idle
      },
      hasQueuedLinks: { [unowned self] in self.queued },
      events: events, singleton: port,
      handoffTimeout: handoffTimeout)
  }

  private func link(_ string: String = "https://example.com/a?b=1#c") -> Link {
    Link(urlString: string)!
  }

  private func commands() -> [LaunchCommand] {
    let link = link()
    return [
      .profile(directory: "Profile 1", link: link), .incognito(link: link), .open(link: link),
    ]
  }

  /// A message split at its NULs: START, folder, program, then the arguments.
  private func parts(_ message: Data) -> [String] {
    message.split(separator: 0, omittingEmptySubsequences: false).map {
      String(decoding: $0, as: UTF8.self)
    }
  }

  // MARK: (a) the channel acknowledges

  func testAcknowledgedHandoffStartsNoProcessForEveryCommand() throws {
    for (index, command) in commands().enumerated() {
      let seq = index + 1
      let focus = FakeFocus()
      let port = FakeSingleton(channel: socket, reply: ack)
      let events = HandoffEvents()
      let launcher = makeLauncher(
        executable: missing, focus: focus, port: port, events: events)
      let done = events.expect(.handoffSocket, seq: seq)
      XCTAssertTrue(launcher.launch(command, seq: seq))
      wait(for: [done], timeout: 5)
      drainMainQueue()

      XCTAssertEqual(port.channelAsks.map(\.path), [chromeData.path])
      let sends = port.sends
      XCTAssertEqual(sends.count, 1)
      let message = try XCTUnwrap(sends.first).message
      XCTAssertEqual(sends.first?.socket, socket)
      XCTAssertEqual(sends.first?.onMainThread, false)
      let fields = parts(message)
      XCTAssertEqual(fields.first, "START")
      XCTAssertEqual(fields[1], "/")
      XCTAssertTrue(
        fields[2] == "Google Chrome" || fields[2].hasSuffix("/Contents/MacOS/Google Chrome"),
        fields[2])
      XCTAssertEqual(
        message,
        SingletonMessage.encode(
          program: fields[2], currentDirectory: "/", arguments: command.chromeArguments))
      XCTAssertEqual(Array(fields.dropFirst(3)), command.chromeArguments)
      XCTAssertEqual(events.names(seq: seq), [.handoffStarted, .handoffSocket])
      XCTAssertEqual(
        focus.calls, ["watchActivation", "noteFrontmost", "yield", "bringForward"])
    }
  }

  // MARK: (b) and (c)

  func testAcknowledgedHandoffWhileNotIdleCallsNoFocusAfterwards() {
    idle = false
    let focus = FakeFocus()
    let port = FakeSingleton(channel: socket, reply: ack)
    let events = HandoffEvents()
    let launcher = makeLauncher(executable: missing, focus: focus, port: port, events: events)
    let done = events.expect(.handoffSocket, seq: 1)
    XCTAssertTrue(launcher.launch(.open(link: link()), seq: 1))
    wait(for: [done], timeout: 5)
    drainMainQueue()
    XCTAssertEqual(focus.calls, ["watchActivation", "noteFrontmost", "yield"])
  }

  func testAcknowledgedHandoffWithQueuedLinkSendsButDoesNotYield() {
    queued = true
    let focus = FakeFocus()
    let port = FakeSingleton(channel: socket, reply: ack)
    let events = HandoffEvents()
    let launcher = makeLauncher(executable: missing, focus: focus, port: port, events: events)
    let done = events.expect(.handoffSocket, seq: 1)
    XCTAssertTrue(launcher.launch(.open(link: link()), seq: 1))
    wait(for: [done], timeout: 5)
    drainMainQueue()
    XCTAssertEqual(port.sends.count, 1)
    XCTAssertEqual(focus.calls, ["watchActivation", "bringForward"])
  }

  // MARK: (d) a reply that is not an acknowledgement

  func testReplyThatIsNotAnAcknowledgementFallsBackToOpen() {
    let replies: [Data?] = [Data("SHUTDOWN".utf8), nil, Data()]
    for reply in replies {
      let focus = FakeFocus()
      let port = FakeSingleton(channel: socket, reply: reply)
      let events = HandoffEvents()
      let launcher = makeLauncher(
        executable: "/usr/bin/true", focus: focus, port: port, events: events)
      let done = expectation(description: "bringForward")
      focus.onBringForward = { done.fulfill() }
      XCTAssertTrue(launcher.launch(.open(link: link()), seq: 1))
      wait(for: [done], timeout: 5)
      XCTAssertEqual(port.sends.count, 1)
      XCTAssertEqual(events.names(seq: 1), [.handoffStarted, .handoffOpen])
      XCTAssertEqual(
        focus.calls, ["watchActivation", "noteFrontmost", "yield", "bringForward"])
    }
  }

  // MARK: (d2) U-40's focus rules on the delayed fallback (R-30, finding F-185)

  private func fallback(
    executable: String, idleAtExit: Bool, queuedAtStart: Bool = false
  ) -> FakeFocus {
    idle = idleAtExit
    queued = queuedAtStart
    let focus = FakeFocus()
    let port = FakeSingleton(channel: socket, reply: Data("SHUTDOWN".utf8))
    let events = HandoffEvents()
    let launcher = makeLauncher(executable: executable, focus: focus, port: port, events: events)
    // The exit handler reads `isIdle` on the main queue; reading it proves the process ran and exited.
    let exited = expectation(description: "open exited")
    exited.assertForOverFulfill = false
    onIdleRead = { exited.fulfill() }
    XCTAssertTrue(launcher.launch(.open(link: link()), seq: 1))
    wait(for: [exited], timeout: 5)
    drainMainQueue()
    XCTAssertEqual(events.names(seq: 1), [.handoffStarted, .handoffOpen])
    return focus
  }

  func testFallbackExitZeroWhileNotIdleCallsNothing() {
    let focus = fallback(executable: "/usr/bin/true", idleAtExit: false)
    XCTAssertEqual(focus.calls, ["watchActivation", "noteFrontmost", "yield"])
  }

  func testFallbackFailureWhileIdleGivesBackOnly() {
    let focus = fallback(executable: "/usr/bin/false", idleAtExit: true)
    XCTAssertEqual(focus.calls, ["watchActivation", "noteFrontmost", "yield", "giveBack"])
  }

  func testFallbackFailureWhileNotIdleCallsNothing() {
    let focus = fallback(executable: "/usr/bin/false", idleAtExit: false)
    XCTAssertEqual(focus.calls, ["watchActivation", "noteFrontmost", "yield"])
  }

  func testFallbackWithQueuedLinkSkipsYieldButBringsForwardWhenIdle() {
    let focus = fallback(executable: "/usr/bin/true", idleAtExit: true, queuedAtStart: true)
    XCTAssertEqual(focus.calls, ["watchActivation", "bringForward"])
  }

  // MARK: (e) a failed channel attempt and no `open`

  func testFailedAttemptWithMissingExecutableLogsLaunchFailedAndGivesBackWhenIdle() {
    for idleNow in [true, false] {
      idle = idleNow
      let focus = FakeFocus()
      let port = FakeSingleton(channel: socket, reply: nil)
      let events = HandoffEvents()
      let launcher = makeLauncher(executable: missing, focus: focus, port: port, events: events)
      let failed = events.expect(.launchFailed, seq: 3)
      XCTAssertTrue(launcher.launch(.open(link: link()), seq: 3))
      wait(for: [failed], timeout: 5)
      drainMainQueue()
      XCTAssertEqual(events.names(seq: 3), [.handoffStarted, .handoffOpen, .launchFailed])
      let expected = ["watchActivation", "noteFrontmost", "yield"] + (idleNow ? ["giveBack"] : [])
      XCTAssertEqual(focus.calls, expected)
    }
  }

  // MARK: (f) no channel

  func testNoChannelRunsOpenAtOnceAndAsksNothingToSend() {
    let focus = FakeFocus()
    let port = FakeSingleton(channel: nil, reply: ack)
    let events = HandoffEvents()
    let launcher = makeLauncher(
      executable: "/usr/bin/true", focus: focus, port: port, events: events)
    let done = expectation(description: "bringForward")
    focus.onBringForward = { done.fulfill() }
    XCTAssertTrue(launcher.launch(.open(link: link()), seq: 1))
    // Written before `launch` returned.
    XCTAssertEqual(events.names(seq: 1), [.handoffStarted, .handoffOpen])
    wait(for: [done], timeout: 5)
    XCTAssertTrue(port.sends.isEmpty)
    XCTAssertEqual(port.channelAsks.map(\.path), [chromeData.path])
  }

  func testNoChannelWithMissingExecutableReturnsFalse() {
    let focus = FakeFocus()
    let port = FakeSingleton(channel: nil, reply: ack)
    let events = HandoffEvents()
    let launcher = makeLauncher(executable: missing, focus: focus, port: port, events: events)
    XCTAssertFalse(launcher.launch(.open(link: link()), seq: 1))
    drainMainQueue()
    XCTAssertTrue(port.sends.isEmpty)
    // The coordinator writes `launch-failed` for a false return, not the launcher.
    XCTAssertEqual(events.names(seq: 1), [.handoffStarted, .handoffOpen])
  }

  // MARK: (g) a message that cannot be built

  func testOverlongLinkGoesByOpenAndNeverSends() {
    let focus = FakeFocus()
    let port = FakeSingleton(channel: socket, reply: ack)
    let events = HandoffEvents()
    let launcher = makeLauncher(
      executable: "/usr/bin/true", focus: focus, port: port, events: events)
    let done = expectation(description: "bringForward")
    focus.onBringForward = { done.fulfill() }
    let long = link("https://example.com/" + String(repeating: "a", count: 33_000))
    XCTAssertTrue(launcher.launch(.open(link: long), seq: 1))
    wait(for: [done], timeout: 5)
    XCTAssertTrue(port.sends.isEmpty)
    XCTAssertEqual(events.names(seq: 1), [.handoffStarted, .handoffOpen])
  }

  // MARK: (h) a recorded launch

  func testRecordedLaunchTouchesNeitherChannelNorFocus() {
    let file = folder.appendingPathComponent("rec.jsonl")
    let focus = FakeFocus()
    let port = FakeSingleton(channel: socket, reply: ack)
    let events = HandoffEvents()
    let launcher = makeLauncher(
      executable: missing, focus: focus, port: port, events: events,
      extra: ["LINKFORK_LAUNCH_RECORD": file.path])
    XCTAssertTrue(launcher.launch(.open(link: link()), seq: 6))
    drainMainQueue()
    XCTAssertTrue(port.channelAsks.isEmpty)
    XCTAssertTrue(port.sends.isEmpty)
    XCTAssertEqual(focus.calls, [])
    XCTAssertEqual(events.names(seq: 6), [.handoffStarted])
  }

  // MARK: (i) the activation report

  func testActivationClosureWritesChromeActiveForTheLaunchsSeq() throws {
    let focus = FakeFocus()
    let port = FakeSingleton(channel: socket, reply: ack)
    let events = HandoffEvents()
    let launcher = makeLauncher(executable: missing, focus: focus, port: port, events: events)
    let done = events.expect(.handoffSocket, seq: 9)
    XCTAssertTrue(launcher.launch(.open(link: link()), seq: 9))
    wait(for: [done], timeout: 5)
    XCTAssertFalse(events.names(seq: 9).contains(.chromeActive))
    let activation = try XCTUnwrap(focus.activation)
    activation()
    XCTAssertEqual(events.names(seq: 9), [.handoffStarted, .handoffSocket, .chromeActive])
  }

  // MARK: (j) ActivationWatch

  private func makeWatch(window: Duration = .milliseconds(300)) -> (
    ActivationWatch, NotificationCenter
  ) {
    let center = NotificationCenter()
    let watch = ActivationWatch(
      center: center, name: Self.testName, window: window,
      matches: { $0.userInfo?["match"] as? Bool == true })
    return (watch, center)
  }

  private static let testName = Notification.Name("ChromeHandoffTests.activation")

  func testWatchFiresOnceForTwoMatchingNotifications() {
    let (watch, center) = makeWatch()
    var fired = 0
    let first = expectation(description: "fired")
    first.assertForOverFulfill = false
    watch.start {
      fired += 1
      first.fulfill()
    }
    center.post(name: Self.testName, object: nil, userInfo: ["match": true])
    center.post(name: Self.testName, object: nil, userInfo: ["match": true])
    wait(for: [first], timeout: 5)
    runLoop(for: 0.2)
    XCTAssertEqual(fired, 1)
  }

  func testWatchIgnoresANotificationThatDoesNotMatch() {
    let (watch, center) = makeWatch()
    var fired = 0
    watch.start { fired += 1 }
    center.post(name: Self.testName, object: nil, userInfo: ["match": false])
    center.post(name: Self.testName, object: nil)
    runLoop(for: 0.2)
    XCTAssertEqual(fired, 0)
  }

  func testWatchIgnoresAMatchAfterItsWindow() {
    let (watch, center) = makeWatch()
    var fired = 0
    watch.start { fired += 1 }
    runLoop(for: 0.6)
    center.post(name: Self.testName, object: nil, userInfo: ["match": true])
    runLoop(for: 0.2)
    XCTAssertEqual(fired, 0)
  }

  func testWatchWindowDefaultIsThreeSeconds() {
    XCTAssertEqual(ActivationWatch.defaultWindow, .seconds(3))
  }

  // MARK: (k) the deadline counts from each launch call (R-30, finding F-193)

  func testSecondHandoffBehindASilentOneSendsNothingAndFallsBackInTime() throws {
    let focus = FakeFocus()
    let port = FakeSingleton(channel: socket, reply: nil, sendDelay: 0.4)
    let events = HandoffEvents()
    let launcher = makeLauncher(
      executable: "/usr/bin/true", focus: focus, port: port, events: events,
      handoffTimeout: .milliseconds(300))
    let first = events.expect(.handoffOpen, seq: 1)
    let second = events.expect(.handoffOpen, seq: 2)
    XCTAssertTrue(launcher.launch(.open(link: link("https://one.example/")), seq: 1))
    let secondCall = ContinuousClock.now
    XCTAssertTrue(launcher.launch(.open(link: link("https://two.example/")), seq: 2))
    wait(for: [first, second], timeout: 5)

    let sends = port.sends
    XCTAssertEqual(sends.count, 1)
    let sent = try XCTUnwrap(sends.first)
    XCTAssertLessThanOrEqual(sent.timeout, .milliseconds(300))
    XCTAssertEqual(parts(sent.message).last, "https://one.example/")
    XCTAssertEqual(events.names(seq: 1), [.handoffStarted, .handoffOpen])
    XCTAssertEqual(events.names(seq: 2), [.handoffStarted, .handoffOpen])
    let openedAt = try XCTUnwrap(events.time(of: .handoffOpen, seq: 2))
    XCTAssertLessThan(openedAt - secondCall, .seconds(1))
  }

  func testSecondHandoffGetsOnlyWhatIsLeftOfItsOwnDeadline() throws {
    let focus = FakeFocus()
    let port = FakeSingleton(channel: socket, reply: nil, sendDelay: 0.15)
    let events = HandoffEvents()
    let launcher = makeLauncher(
      executable: "/usr/bin/true", focus: focus, port: port, events: events,
      handoffTimeout: .milliseconds(300))
    let first = events.expect(.handoffOpen, seq: 1)
    let second = events.expect(.handoffOpen, seq: 2)
    XCTAssertTrue(launcher.launch(.open(link: link("https://one.example/")), seq: 1))
    XCTAssertTrue(launcher.launch(.open(link: link("https://two.example/")), seq: 2))
    wait(for: [first, second], timeout: 5)

    let sends = port.sends
    XCTAssertEqual(sends.count, 2)
    XCTAssertEqual(parts(sends[1].message).last, "https://two.example/")
    XCTAssertLessThan(sends[1].timeout, .milliseconds(200))
  }

  func testShippedHandoffTimeoutIsTwoSeconds() throws {
    let focus = FakeFocus()
    let port = FakeSingleton(channel: socket, reply: ack)
    let events = HandoffEvents()
    let launcher = makeLauncher(executable: missing, focus: focus, port: port, events: events)
    let done = events.expect(.handoffSocket, seq: 1)
    XCTAssertTrue(launcher.launch(.open(link: link()), seq: 1))
    wait(for: [done], timeout: 5)
    let sent = try XCTUnwrap(port.sends.first)
    XCTAssertGreaterThan(sent.timeout, .milliseconds(1900))
    XCTAssertLessThanOrEqual(sent.timeout, .seconds(2))
  }
}
