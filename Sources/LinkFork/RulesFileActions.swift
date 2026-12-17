import AppKit
import PickerCore

/// R-19: opens or reveals the rules file after making sure it exists (C-7).
struct RulesFileActions {
  let store: RulesFileStore
  let rulesPath: URL

  init(environment: AppEnvironment) {
    store = RulesFileStore(environment: environment)
    rulesPath = environment.rulesPath
  }

  /// Opens the file with the user's default app for JSON files; returns a creation error for the alert (S-2).
  @discardableResult
  func open() -> Error? {
    if let error = store.ensureExists() { return error }
    NSWorkspace.shared.open(rulesPath)
    return nil
  }

  /// Reveals the file in Finder; returns a creation error for the alert (S-2).
  @discardableResult
  func reveal() -> Error? {
    if let error = store.ensureExists() { return error }
    NSWorkspace.shared.activateFileViewerSelecting([rulesPath])
    return nil
  }
}
