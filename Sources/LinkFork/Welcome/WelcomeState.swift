import Foundation
import PickerCore

/// What the access step knows about reading Chrome's Local State (S-4).
enum WelcomeAccess: Equatable {
  case checking
  case readable(Int)
  case denied
  case unreadable
  case chromeNotFound
}

/// Everything the four step cards show (C-20).
struct WelcomeState: Equatable {
  var isDefault: Bool
  var access: WelcomeAccess
  /// The last error of Make default browser, if any.
  var lastError: String?

  init(isDefault: Bool = false, access: WelcomeAccess = .checking, lastError: String? = nil) {
    self.isDefault = isDefault
    self.access = access
    self.lastError = lastError
  }
}

/// A button of a step card.
enum WelcomeButton: Equatable {
  case makeDefault, openPrivacy, checkAgain, openRules

  var titleKey: L10nKey {
    switch self {
    case .makeDefault: return .welcomeButtonMakeDefault
    case .openPrivacy: return .welcomeButtonOpenPrivacy
    case .checkAgain: return .welcomeButtonCheckAgain
    case .openRules: return .welcomeButtonOpenRules
    }
  }
  var title: String { L10n.string(titleKey) }
}

/// The state symbol of a card.
enum WelcomeSymbol: Equatable {
  case number(Int)
  case done
  case attention
  case progress
}

/// The colour of a state line.
enum WelcomeTone: Equatable {
  case good, attention
}

/// One step card, derived from a `WelcomeState` (S-4).
struct WelcomeCard: Equatable {
  let number: Int
  let title: String
  let body: String
  let stateLine: String?
  let tone: WelcomeTone?
  let symbol: WelcomeSymbol
  let buttons: [WelcomeButton]

  /// The card's accessibility label: number, title and state line (S-4).
  var accessibilityLabel: String {
    if let stateLine, !stateLine.isEmpty {
      return L10n.string(.welcomeA11yStep, number, title, stateLine)
    }
    return L10n.string(.welcomeA11yStepNumbered, number, title)
  }

  static func cards(for state: WelcomeState) -> [WelcomeCard] {
    [defaultCard(state), pickerCard(), accessCard(state), rulesCard()]
  }

  static func defaultLine(_ state: WelcomeState) -> String? {
    state.isDefault ? L10n.string(.welcomeStepDefaultDone) : nil
  }

  static func accessLine(_ access: WelcomeAccess) -> String {
    switch access {
    case .checking: return L10n.string(.welcomeStepAccessChecking)
    case .readable(let count): return L10n.string(.welcomeStepAccessOk, count)
    case .denied: return L10n.string(.welcomeStepAccessDenied)
    case .unreadable: return L10n.string(.welcomeStepAccessUnreadable)
    case .chromeNotFound: return L10n.string(.welcomeStepAccessNoChrome)
    }
  }

  private static func defaultCard(_ state: WelcomeState) -> WelcomeCard {
    WelcomeCard(
      number: 1, title: L10n.string(.welcomeStepDefaultTitle),
      body: L10n.string(.welcomeStepDefaultBody), stateLine: defaultLine(state),
      tone: state.isDefault ? .good : nil, symbol: state.isDefault ? .done : .number(1),
      buttons: state.isDefault ? [] : [.makeDefault])
  }

  private static func pickerCard() -> WelcomeCard {
    WelcomeCard(
      number: 2, title: L10n.string(.welcomeStepPickerTitle),
      body: L10n.string(.welcomeStepPickerBody), stateLine: nil, tone: nil,
      symbol: .number(2), buttons: [])
  }

  private static func accessCard(_ state: WelcomeState) -> WelcomeCard {
    let symbol: WelcomeSymbol
    let tone: WelcomeTone?
    let buttons: [WelcomeButton]
    switch state.access {
    case .checking: (symbol, tone, buttons) = (.progress, nil, [])
    case .readable: (symbol, tone, buttons) = (.done, .good, [])
    case .denied: (symbol, tone, buttons) = (.attention, .attention, [.openPrivacy, .checkAgain])
    case .unreadable, .chromeNotFound: (symbol, tone, buttons) = (.attention, .attention, [.checkAgain])
    }
    return WelcomeCard(
      number: 3, title: L10n.string(.welcomeStepAccessTitle),
      body: L10n.string(.welcomeStepAccessBody), stateLine: accessLine(state.access),
      tone: tone, symbol: symbol, buttons: buttons)
  }

  private static func rulesCard() -> WelcomeCard {
    WelcomeCard(
      number: 4, title: L10n.string(.welcomeStepRulesTitle),
      body: L10n.string(.welcomeStepRulesBody), stateLine: nil, tone: nil,
      symbol: .number(4), buttons: [.openRules])
  }
}
