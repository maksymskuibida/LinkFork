import Foundation

/// One argument of a localised string.
public enum L10nArgument: Equatable {
  case string(String)
  case int(Int)
}

public enum HeaderSymbol: Equatable {
  case link
  case document
}

public struct PickerHeader: Equatable {
  public var symbol: HeaderSymbol
  /// The host, or the file's name for a file link; empty when there is none.
  public var host: String
  /// The second line.
  public var detail: String
}

public struct PickerNoteView: Equatable {
  public var key: L10nKey
  public var arguments: [L10nArgument]
}

public enum PickerRowKind: Equatable {
  case profile(directory: String)
  case placeholder
  case openInChrome
  case incognito
  case copyLink
  case grantAccess
  case saveRule
}

/// A row to draw. It holds keys and the profile's own data, never English (R-12).
public struct PickerRow: Equatable {
  public var kind: PickerRowKind
  /// The label's key; nil for a profile row (its label is `name`) and a placeholder.
  public var labelKey: L10nKey?
  public var accessibilityKey: L10nKey?
  public var accessibilityArguments: [L10nArgument]
  /// The profile's display name.
  public var name: String?
  /// 1 to 9 on the first nine profile rows.
  public var numberHint: Int?
  /// Shortcut hint key of the incognito and copy-link rows.
  public var shortcutKey: L10nKey?
  public var colorARGB: UInt32?
  public var initial: String?
  public var pictureName: String?
  /// The picture's bytes, read by profile directory (R-4); nil when the profile has none.
  public var pictureData: Data? = nil
}

public enum PickerAction: Equatable {
  case chooseProfile(directory: String)
  case incognito
  case openInChrome
  case copyLink
  case grantAccess
  case openSaveRule
  case saveRule(match: String, directory: String)
  case close
  case nothing
}

/// A key held while the rows load (S-1).
public enum HeldKey: Equatable {
  case digit(Int)
  case returnKey
}

/// C-4: the picker's rows, notes, header, selection, hover and held keys. No I/O.
public struct PickerModel: Equatable {
  public private(set) var link: Link
  public private(set) var header: PickerHeader
  public private(set) var notes: [PickerNoteView]
  public private(set) var rows: [PickerRow]
  public private(set) var isLoading: Bool
  public internal(set) var selectedIndex: Int
  public private(set) var hoveredIndex: Int?
  public private(set) var pressedIndex: Int?
  public var queueCount: Int
  /// The time the panel became key; nil while it is not key (nothing acts then, TH-10).
  public var keyTime: TimeInterval?
  public internal(set) var heldKey: HeldKey?
  /// The placeholder row that was selected when a Return was held.
  public internal(set) var heldReturnIndex: Int?

  /// The filled picker.
  public init(
    link: Link, profiles: ProfileCatalog, notes: [PickerNote], queueCount: Int = 0,
    keyTime: TimeInterval? = nil, pictures: [String: Data] = [:]
  ) {
    self.link = link
    self.header = PickerModel.header(for: link)
    self.queueCount = queueCount
    self.keyTime = keyTime
    self.isLoading = false
    self.selectedIndex = 0
    self.notes = []
    self.rows = []
    fill(profiles: profiles, notes: notes, pictures: pictures)
  }

  /// The loading state: header, three placeholder rows, and the incognito and copy-link rows.
  /// With Chrome not found (`chromeFound` false) the incognito row is left out (C-4).
  public init(
    loadingLink link: Link, queueCount: Int = 0, keyTime: TimeInterval? = nil,
    chromeFound: Bool = true
  ) {
    self.link = link
    self.header = PickerModel.header(for: link)
    self.queueCount = queueCount
    self.keyTime = keyTime
    self.isLoading = true
    self.selectedIndex = 0
    self.notes = []
    self.rows =
      (0..<3).map { _ in PickerRow.placeholder }
      + (chromeFound ? [PickerRow.incognito] : []) + [PickerRow.copyLink]
  }

  /// The rows arrive: the placeholders are replaced and the first row is selected.
  /// Returns the action of a held key, which is dropped when there is no profile row to act on.
  public mutating func rowsArrived(
    profiles: ProfileCatalog, notes: [PickerNote], pictures: [String: Data] = [:]
  ) -> PickerAction {
    let held = heldKey
    let heldIndex = heldReturnIndex
    heldKey = nil
    heldReturnIndex = nil
    isLoading = false
    hoveredIndex = nil
    pressedIndex = nil
    fill(profiles: profiles, notes: notes, pictures: pictures)
    guard let held = held else { return .nothing }
    switch held {
    case .digit(let n):
      return PickerKeys.profileAction(rows: rows, number: n)
    case .returnKey:
      // Only the row that was selected at the press, and only when it is a profile.
      guard let i = heldIndex, rows.indices.contains(i), case .profile = rows[i].kind else {
        return .nothing
      }
      return PickerKeys.action(for: rows[i])
    }
  }

  public mutating func setHovered(_ index: Int?) {
    hoveredIndex = index.flatMap { rows.indices.contains($0) ? $0 : nil }
  }

  public mutating func setPressed(_ index: Int?) {
    pressedIndex = index.flatMap { rows.indices.contains($0) ? $0 : nil }
  }

  // MARK: - Building

  private mutating func fill(
    profiles: ProfileCatalog, notes: [PickerNote], pictures: [String: Data]
  ) {
    let chromeFound = !notes.contains(.chromeNotFound)
    var built: [PickerRow] = []
    if chromeFound {
      switch profiles {
      case .profiles(let list) where !list.isEmpty:
        for (i, p) in list.enumerated() {
          var row = PickerRow.profile(p, number: i < 9 ? i + 1 : nil)
          row.pictureData = pictures[p.directory]
          built.append(row)
        }
      default:
        built.append(PickerRow.openInChrome)
        if case .denied = profiles { built.append(PickerRow.grantAccess) }
      }
      built.append(PickerRow.incognito)
    }
    built.append(PickerRow.copyLink)
    if PickerModel.offersSaveRule(link: link, profiles: profiles, notes: notes) {
      built.append(PickerRow.saveRule)
    }
    rows = built
    selectedIndex = 0
    self.notes = notes.prefix(2).map(PickerModel.view(of:))
  }

  /// R-26: no rule note, no broken file, Chrome found, profiles read and not empty, a rule host.
  private static func offersSaveRule(link: Link, profiles: ProfileCatalog, notes: [PickerNote])
    -> Bool
  {
    guard link.ruleHost != nil, case .profiles(let list) = profiles, !list.isEmpty else {
      return false
    }
    for note in notes {
      switch note {
      case .chromeNotFound, .rulesBroken, .ruleProfileMissing, .ruleProfileAmbiguous:
        return false
      case .profilesUnreadable, .profilesDenied, .noProfiles:
        continue
      }
    }
    return true
  }

  private static func header(for link: Link) -> PickerHeader {
    PickerHeader(
      symbol: link.fileName == nil ? .link : .document, host: link.headerHost,
      detail: link.headerDetail)
  }

  private static func view(of note: PickerNote) -> PickerNoteView {
    switch note {
    case .chromeNotFound: return PickerNoteView(key: .pickerMessageChromeNotFound, arguments: [])
    case .profilesUnreadable:
      return PickerNoteView(key: .pickerMessageProfilesUnreadable, arguments: [])
    case .profilesDenied:
      return PickerNoteView(key: .pickerMessageProfilesDenied, arguments: [])
    case .noProfiles: return PickerNoteView(key: .pickerMessageNoProfiles, arguments: [])
    case .rulesBroken(let line, let column):
      return PickerNoteView(key: .pickerMessageRulesBroken, arguments: [.int(line), .int(column)])
    case .ruleProfileMissing(let rule):
      return PickerNoteView(
        key: .pickerMessageRuleProfileMissing,
        arguments: [.string(rule.source), .string(rule.profile)])
    case .ruleProfileAmbiguous(let rule):
      return PickerNoteView(
        key: .pickerMessageRuleProfileAmbiguous,
        arguments: [.string(rule.source), .string(rule.profile)])
    }
  }
}

extension PickerRow {
  static let placeholder = PickerRow(
    kind: .placeholder, labelKey: nil, accessibilityKey: nil, accessibilityArguments: [],
    name: nil, numberHint: nil, shortcutKey: nil, colorARGB: nil, initial: nil, pictureName: nil)
  static let openInChrome = PickerRow(
    kind: .openInChrome, labelKey: .pickerRowOpenInChrome,
    accessibilityKey: .pickerA11yOpenInChromeRow, accessibilityArguments: [],
    name: nil, numberHint: nil, shortcutKey: nil, colorARGB: nil, initial: nil, pictureName: nil)
  static let grantAccess = PickerRow(
    kind: .grantAccess, labelKey: .pickerRowGrantAccess,
    accessibilityKey: .pickerA11yGrantAccessRow, accessibilityArguments: [],
    name: nil, numberHint: nil, shortcutKey: nil, colorARGB: nil, initial: nil, pictureName: nil)
  static let saveRule = PickerRow(
    kind: .saveRule, labelKey: .pickerRowSaveRule,
    accessibilityKey: .pickerA11ySaveRuleRow, accessibilityArguments: [],
    name: nil, numberHint: nil, shortcutKey: .pickerShortcutSaveRule,
    colorARGB: nil, initial: nil, pictureName: nil)
  static let incognito = PickerRow(
    kind: .incognito, labelKey: .pickerRowIncognito,
    accessibilityKey: .pickerA11yIncognitoRow, accessibilityArguments: [],
    name: nil, numberHint: nil, shortcutKey: .pickerShortcutIncognito,
    colorARGB: nil, initial: nil, pictureName: nil)
  static let copyLink = PickerRow(
    kind: .copyLink, labelKey: .pickerRowCopyLink,
    accessibilityKey: .pickerA11yCopyLinkRow, accessibilityArguments: [],
    name: nil, numberHint: nil, shortcutKey: .pickerShortcutCopyLink,
    colorARGB: nil, initial: nil, pictureName: nil)

  static func profile(_ p: Profile, number: Int?) -> PickerRow {
    let initial = p.name.first.map { String($0).uppercased() } ?? ""
    let key: L10nKey = number == nil ? .pickerA11yProfileRow : .pickerA11yProfileRowNumbered
    var args: [L10nArgument] = [.string(p.name)]
    if let n = number { args.append(.int(n)) }
    return PickerRow(
      kind: .profile(directory: p.directory), labelKey: nil, accessibilityKey: key,
      accessibilityArguments: args, name: p.name, numberHint: number, shortcutKey: nil,
      colorARGB: p.colorARGB, initial: initial, pictureName: p.pictureFileName)
  }
}
