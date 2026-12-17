import Foundation
import XCTest

@testable import PickerCore

/// Fakes of the coordinator's ports; U-16's tests reuse them.
final class FakeChrome: ChromePort {
  var found = true
  var startResult = true
  private(set) var launched: [LaunchCommand] = []
  func isChromeFound() -> Bool { found }
  private(set) var seqs: [Int] = []
  func launch(_ command: LaunchCommand, seq: Int) -> Bool {
    launched.append(command)
    seqs.append(seq)
    return startResult
  }
}

final class FakeClipboard: ClipboardPort {
  private(set) var copied: [Link] = []
  func copy(_ link: Link) { copied.append(link) }
}

/// A Local State source whose read can be held back until `release()`.
final class FakeLocalState: LocalStatePort, @unchecked Sendable {
  var catalog: ProfileCatalog
  var folders: Set<String> = []
  var pictures: [String: Data] = [:]
  private var gated: Bool
  private var waiting: [CheckedContinuation<Void, Never>] = []
  private(set) var reads = 0
  /// How long a read takes before it answers (a slow Local State).
  var delay: Duration?

  init(
    catalog: ProfileCatalog = .profiles([
      Profile(directory: "Default", name: "Personal", colorARGB: nil, pictureFileName: nil),
      Profile(directory: "Profile 1", name: "Work", colorARGB: nil, pictureFileName: nil),
    ]), gated: Bool = false
  ) {
    self.catalog = catalog
    self.gated = gated
  }

  @MainActor func read() async -> (ProfileCatalog, [String: Data]) {
    reads += 1
    if gated { await withCheckedContinuation { waiting.append($0) } }
    if let delay { try? await Task.sleep(for: delay) }
    return (catalog, pictures)
  }

  func isProfileFolder(_ name: String) -> Bool { folders.contains(name) }

  @MainActor func release() {
    gated = false
    let w = waiting
    waiting = []
    w.forEach { $0.resume() }
  }
}

final class FakeRules: RulesPort {
  var rules: Rules
  init(_ rules: Rules = .none) { self.rules = rules }
  func load() -> Rules { rules }
}

/// A rules writer that answers a chosen outcome and records its calls (H-17).
final class FakeWriter: RulesWriterPort {
  var outcome: SaveOutcome
  private(set) var calls: [(match: String, profile: String, link: Link)] = []
  init(_ outcome: SaveOutcome = .writeFailed) { self.outcome = outcome }
  func append(match: String, profile: String, link: Link) -> SaveOutcome {
    calls.append((match, profile, link))
    return outcome
  }
}

final class FakeSystem: SystemPort {
  private(set) var opened = 0
  func openAccessSettings() { opened += 1 }
}

final class FakeEvents: EventPort {
  private(set) var lines: [(event: EventLog.Event, seq: Int)] = []
  func write(_ event: EventLog.Event, seq: Int) { lines.append((event, seq)) }
  var names: [EventLog.Event] { lines.map(\.event) }
  func names(seq: Int) -> [EventLog.Event] { lines.filter { $0.seq == seq }.map(\.event) }
}

@MainActor
final class FakePresenter: PresenterPort {
  var autoFirstFrame = true
  private(set) var presented: [PickerModel] = []
  private(set) var updates: [PickerModel] = []
  private(set) var queueCounts: [Int] = []
  /// The presenter's live model, as the panel would own it (D-17).
  private(set) var live: PickerModel?
  private(set) var closes = 0
  private(set) var rowsArrivedCalls = 0
  /// The `closes` count seen at the moment each `rowsArrived` call returned.
  private(set) var closesAtRowsArrivedReturn: [Int] = []
  private(set) var yields = 0
  private var onFirstFrame: (() -> Void)?
  private var onAction: ((PickerAction) -> Void)?
  /// What the picker showed when each yield happened: presented count at that moment.
  private(set) var presentedAtYield: [Int] = []

  func present(
    _ model: PickerModel, onFirstFrame: @escaping () -> Void,
    onAction: @escaping (PickerAction) -> Void
  ) {
    presented.append(model)
    live = model
    self.onFirstFrame = onFirstFrame
    self.onAction = onAction
    if autoFirstFrame { onFirstFrame() }
  }
  private(set) var arrivedPictures: [[String: Data]] = []
  func rowsArrived(
    profiles: ProfileCatalog, pictures: [String: Data], notes: [PickerNote], queueCount: Int
  ) {
    arrivedPictures.append(pictures)
    rowsArrivedCalls += 1
    defer { closesAtRowsArrivedReturn.append(closes) }
    guard var model = live else { return }
    let action = model.rowsArrived(profiles: profiles, notes: notes, pictures: pictures)
    model.queueCount = queueCount
    live = model
    updates.append(model)
    if action != .nothing { onAction?(action) }
  }
  func updateQueueCount(_ count: Int) {
    queueCounts.append(count)
    live?.queueCount = count
  }
  /// Stands for the panel turning a key press into a model call.
  func holdDigit(_ n: Int) { live?.heldKey = .digit(n) }
  func close() { closes += 1 }
  private(set) var saveFailures: [SaveOutcome] = []
  func saveFailed(_ outcome: SaveOutcome) { saveFailures.append(outcome) }
  func yieldFocus() {
    yields += 1
    presentedAtYield.append(presented.count)
  }

  func firstFrame() { onFirstFrame?() }
  func act(_ action: PickerAction) { onAction?(action) }
}

/// Lets the coordinator's tasks run until the condition holds.
@MainActor
func eventually(
  _ message: String = "condition", file: StaticString = #filePath, line: UInt = #line,
  _ condition: () -> Bool
) async {
  for _ in 0..<3000 {
    if condition() { return }
    try? await Task.sleep(for: .milliseconds(1))
  }
  XCTFail("timed out waiting for \(message)", file: file, line: line)
}

/// Lets queued work finish when there is nothing to wait for.
@MainActor
func settle() async {
  for _ in 0..<30 { await Task.yield() }
  try? await Task.sleep(for: .milliseconds(20))
}
