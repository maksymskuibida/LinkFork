import Foundation

/// The error outcome the save window shows (S-3).
public enum SaveRuleError: Equatable, Sendable {
  case fileBroken(line: Int, column: Int)
  case writeFailed
  case tooLarge
  case notConfirmed
}

/// A key of the save window.
public enum SaveRuleKey: Equatable, Sendable {
  case digit(Int)
  case down
  case up
  case tab(shift: Bool)
  case returnKey
  case space
  case escape
}

/// A key-down with the two facts TH-10 needs.
public struct SaveRuleEvent: Equatable, Sendable {
  public var key: SaveRuleKey
  public var isARepeat: Bool
  public var timestamp: TimeInterval

  public init(key: SaveRuleKey, isARepeat: Bool, timestamp: TimeInterval) {
    self.key = key
    self.isARepeat = isARepeat
    self.timestamp = timestamp
  }
}

public enum SaveRuleAction: Equatable, Sendable {
  case select(Int)
  case focusPopUp
  case openProfileMenu
  case save(match: String, directory: String)
  case back
  case nothing
}

/// C-18: the save window's state.
public struct SaveRuleModel: Equatable, Sendable {
  public var options: [RuleOption]
  /// The chosen option; 0, the exact host, on open. It stays while the pop-up holds the selection.
  public var selectedIndex: Int
  public var popUpSelected: Bool
  /// The chosen profile's directory; nil only when there are no profiles.
  public var profileDirectory: String?
  public var profiles: [Profile]
  public var error: SaveRuleError?
  /// The time the window became key (TH-10).
  public var keyTime: TimeInterval

  /// `pickerSelectedDirectory` is the picker's selected profile row, nil when it was another row.
  public init(
    link: Link, profiles: [Profile], pickerSelectedDirectory: String?, keyTime: TimeInterval
  ) {
    self.options = RuleSuggestions.make(link: link)
    self.selectedIndex = 0
    self.popUpSelected = false
    self.profiles = profiles
    if let chosen = pickerSelectedDirectory, profiles.contains(where: { $0.directory == chosen }) {
      self.profileDirectory = chosen
    } else {
      self.profileDirectory = profiles.first?.directory
    }
    self.error = nil
    self.keyTime = keyTime
  }

  /// Applies the action a mapping gave.
  public mutating func apply(_ action: SaveRuleAction) {
    switch action {
    case .select(let index):
      guard options.indices.contains(index) else { return }
      selectedIndex = index
      popUpSelected = false
    case .focusPopUp:
      popUpSelected = true
    default:
      break
    }
  }

  /// The match text of the selected option, nil when there is none.
  public var selectedMatch: String? {
    options.indices.contains(selectedIndex) ? options[selectedIndex].pattern : nil
  }
}

/// C-18, S-3, TH-10: maps a key or a click to one action. The model is only read; the caller applies it.
public enum SaveRuleKeys {
  public static func map(event: SaveRuleEvent, model: SaveRuleModel) -> SaveRuleAction {
    guard !event.isARepeat, event.timestamp >= model.keyTime else { return .nothing }
    let last = model.options.count - 1
    switch event.key {
    case .escape:
      return .back
    case .down, .tab(shift: false):
      if model.popUpSelected { return .nothing }
      return model.selectedIndex < last ? .select(model.selectedIndex + 1) : .focusPopUp
    case .up, .tab(shift: true):
      if model.popUpSelected { return last >= 0 ? .select(model.selectedIndex) : .nothing }
      return model.selectedIndex > 0 ? .select(model.selectedIndex - 1) : .nothing
    case .digit(let n):
      return n >= 1 && n <= model.options.count ? .select(n - 1) : .nothing
    case .returnKey:
      return model.popUpSelected ? .openProfileMenu : save(model)
    case .space:
      return model.popUpSelected ? .openProfileMenu : .nothing
    }
  }

  /// A click on an option selects it.
  public static func click(option index: Int, model: SaveRuleModel) -> SaveRuleAction {
    model.options.indices.contains(index) ? .select(index) : .nothing
  }

  /// A double click on an option saves that option.
  public static func doubleClick(option index: Int, model: SaveRuleModel) -> SaveRuleAction {
    guard model.options.indices.contains(index), let directory = model.profileDirectory else {
      return .nothing
    }
    return .save(match: model.options[index].pattern, directory: directory)
  }

  /// A click on Save and Open saves the selected option.
  public static func clickSave(model: SaveRuleModel) -> SaveRuleAction { save(model) }

  private static func save(_ model: SaveRuleModel) -> SaveRuleAction {
    guard let match = model.selectedMatch, let directory = model.profileDirectory else {
      return .nothing
    }
    return .save(match: match, directory: directory)
  }
}
