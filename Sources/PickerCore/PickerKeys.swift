import Foundation

/// A key the picker understands. Digits are 0 to 9 from the main row or the keypad;
/// Return covers keypad Enter.
public enum PickerKey: Equatable {
  case digit(Int)
  case down
  case up
  case tab(shift: Bool)
  case returnKey
  case escape
  case commandC
  case commandShiftN
  case commandS
}

/// A key-down with the two facts TH-10 needs.
public struct KeyEvent: Equatable {
  public var key: PickerKey
  public var isARepeat: Bool
  public var timestamp: TimeInterval

  public init(key: PickerKey, isARepeat: Bool, timestamp: TimeInterval) {
    self.key = key
    self.isARepeat = isARepeat
    self.timestamp = timestamp
  }
}

/// C-4: maps a key event or a click to one action (R-6, R-8, R-9, S-1, TH-10).
public enum PickerKeys {
  public static func handle(_ event: KeyEvent, model: inout PickerModel) -> PickerAction {
    // TH-10: before any other mapping.
    guard !event.isARepeat, let keyTime = model.keyTime, event.timestamp >= keyTime else {
      return .nothing
    }

    switch event.key {
    case .escape:
      return .close
    case .commandC:
      return .copyLink
    case .commandShiftN:
      return model.rows.contains { $0.kind == .incognito } ? .incognito : .nothing
    case .commandS:
      guard !model.isLoading, model.rows.contains(where: { $0.kind == .saveRule }) else {
        return .nothing
      }
      return .openSaveRule
    case .down, .tab(shift: false):
      move(&model, by: 1)
      return .nothing
    case .up, .tab(shift: true):
      move(&model, by: -1)
      return .nothing
    case .digit(let n):
      if model.isLoading {
        if (1...9).contains(n), model.heldKey == nil { model.heldKey = .digit(n) }
        return .nothing
      }
      return profileAction(rows: model.rows, number: n)
    case .returnKey:
      if model.isLoading {
        // Return acts on the row selected at the press: a real row acts at once,
        // a placeholder is held with its index.
        let selected = model.rows[model.selectedIndex]
        if selected.kind != .placeholder { return action(for: selected) }
        if model.heldKey == nil {
          model.heldKey = .returnKey
          model.heldReturnIndex = model.selectedIndex
        }
        return .nothing
      }
      return action(for: model.rows[model.selectedIndex])
    }
  }

  /// A click on a row chooses that row.
  public static func click(row index: Int, model: PickerModel) -> PickerAction {
    guard model.rows.indices.contains(index) else { return .nothing }
    return action(for: model.rows[index])
  }

  static func action(for row: PickerRow) -> PickerAction {
    switch row.kind {
    case .profile(let directory): return .chooseProfile(directory: directory)
    case .openInChrome: return .openInChrome
    case .incognito: return .incognito
    case .copyLink: return .copyLink
    case .grantAccess: return .grantAccess
    case .saveRule: return .openSaveRule
    case .placeholder: return .nothing
    }
  }

  static func profileAction(rows: [PickerRow], number: Int) -> PickerAction {
    guard let row = rows.first(where: { $0.numberHint == number }) else { return .nothing }
    return action(for: row)
  }

  private static func move(_ model: inout PickerModel, by delta: Int) {
    let next = model.selectedIndex + delta
    model.selectedIndex = min(max(next, 0), model.rows.count - 1)
  }
}
