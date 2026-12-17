import Foundation

/// The ports the LinkCoordinator drives (C-9). Adapters of U-9, U-11 and U-16 conform to them (H-6, H-7).

/// The Chrome finder and launcher.
public protocol ChromePort {
  func isChromeFound() -> Bool
  /// True when the process was started (or the launch was recorded). The seq is the link's, for the
  /// launcher's event lines.
  func launch(_ command: LaunchCommand, seq: Int) -> Bool
}

public protocol ClipboardPort {
  func copy(_ link: Link)
}

public protocol LocalStatePort {
  /// The profiles and the picture data by profile directory.
  func read() async -> (ProfileCatalog, [String: Data])
  func isProfileFolder(_ name: String) -> Bool
}

public protocol RulesPort {
  func load() -> Rules
}

public protocol EventPort {
  func write(_ event: EventLog.Event, seq: Int)
}

extension EventLog: EventPort {}

/// What a save through the rules writer came to (H-16, H-17).
public enum SaveOutcome: Equatable, Sendable {
  case saved(Rules)
  case fileBroken(line: Int, column: Int)
  case tooLarge
  case writeFailed
  case notConfirmed
}

/// Appends one rule to the rules file (D-26). Synchronous, main actor, never throwing (H-17).
public protocol RulesWriterPort {
  func append(match: String, profile: String, link: Link) -> SaveOutcome
}

/// Opens the system's privacy setting for the user (C-21).
public protocol SystemPort {
  func openAccessSettings()
}

@MainActor
public protocol PresenterPort: AnyObject {
  func present(
    _ model: PickerModel, onFirstFrame: @escaping () -> Void,
    onAction: @escaping (PickerAction) -> Void)
  /// The Local State read ended while the loading picker is open. The presenter owns the live model
  /// (selection, hover, held keys), so it must not be replaced: apply the rows to it with
  /// `PickerModel.rowsArrived(profiles:notes:pictures:)` and hand a non-`.nothing` held-key action back
  /// through `onAction`.
  /// `pictures` are keyed by profile directory.
  func rowsArrived(
    profiles: ProfileCatalog, pictures: [String: Data], notes: [PickerNote], queueCount: Int)
  /// Another link joined the queue while this picker is open: set `queueCount` on the live model, nothing else.
  /// Called only when a link joins (never when one leaves).
  func updateQueueCount(_ count: Int)
  func close()
  /// A `.saveRule` did not end in a confirmed save: show the outcome in the save window and keep both
  /// windows open (H-16). Called at most once per `.saveRule`.
  func saveFailed(_ outcome: SaveOutcome)
  /// Gives activation back to the user's app (D-17). Called only when idle after a link that started no Chrome process.
  func yieldFocus()
}
