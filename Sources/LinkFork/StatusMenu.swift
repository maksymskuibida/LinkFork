import AppKit
import PickerCore

/// What the rules items do (R-19); `RulesFileActions` is the real one. Each returns a creation error.
@MainActor
protocol RulesFileOpening {
  var rulesPath: URL { get }
  func open() -> Error?
  func reveal() -> Error?
}

extension RulesFileActions: RulesFileOpening {}

/// What the Welcome item opens (C-20); `WelcomeWindowController` is the real one.
@MainActor
protocol WelcomeShowing: AnyObject {
  func show()
}

extension WelcomeWindowController: WelcomeShowing {}

/// C-12: the status item with its template icon and a menu rebuilt each time it opens (S-2).
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
  let statusItem: NSStatusItem
  let menu = NSMenu()

  private let rules: RulesPort
  private let actions: RulesFileOpening
  private let showAlert: (Error, URL) -> Void
  private let system: SystemIntegrating
  private let welcome: WelcomeShowing
  private let showDefaultFailed: (Error) -> Void

  init(
    statusBar: NSStatusBar = .system,
    environment: AppEnvironment = .current(),
    rules: RulesPort? = nil,
    actions: RulesFileOpening? = nil,
    showAlert: ((Error, URL) -> Void)? = nil,
    system: SystemIntegrating? = nil,
    welcome: WelcomeShowing? = nil,
    showDefaultFailed: ((Error) -> Void)? = nil
  ) {
    let system = system ?? SystemIntegration(environment: environment)
    self.system = system
    self.welcome = welcome ?? WelcomeWindowController(environment: environment, system: system)
    self.showDefaultFailed =
      showDefaultFailed ?? { _ in DefaultFailedAlert(system: system).present(on: nil) }
    self.rules = rules ?? RulesFileStore(environment: environment)
    self.actions = actions ?? RulesFileActions(environment: environment)
    self.showAlert = showAlert ?? StatusMenu.presentAlert
    statusItem = statusBar.statusItem(withLength: NSStatusItem.variableLength)
    super.init()
    let description = L10n.string(.statusA11yIcon)
    if let button = statusItem.button {
      let image = NSImage(
        systemSymbolName: "person.crop.circle.badge.questionmark",
        accessibilityDescription: description)
      image?.isTemplate = true
      button.image = image
      button.setAccessibilityLabel(description)
    }
    menu.autoenablesItems = false
    menu.delegate = self
    rebuild()
    statusItem.menu = menu
  }

  deinit {
    MainActor.assumeIsolated { NSStatusBar.system.removeStatusItem(statusItem) }
  }

  func menuNeedsUpdate(_ menu: NSMenu) { rebuild() }

  private func rebuild() {
    menu.removeAllItems()
    if case .broken(let line, let column, _) = rules.load() {
      menu.addItem(errorItem(line: line, column: column))
      menu.addItem(.separator())
    }
    let open = NSMenuItem(
      title: L10n.string(.statusMenuOpenRules), action: #selector(openRules), keyEquivalent: ",")
    open.keyEquivalentModifierMask = .command
    open.target = self
    menu.addItem(open)
    let reveal = NSMenuItem(
      title: L10n.string(.statusMenuShowRulesInFinder), action: #selector(revealRules),
      keyEquivalent: "")
    reveal.target = self
    menu.addItem(reveal)
    menu.addItem(.separator())
    if system.isDefaultBrowser() {
      let item = NSMenuItem(
        title: L10n.string(.statusMenuIsDefault), action: nil, keyEquivalent: "")
      item.state = .on
      item.isEnabled = false
      menu.addItem(item)
    } else {
      let item = NSMenuItem(
        title: L10n.string(.statusMenuMakeDefault), action: #selector(makeDefault),
        keyEquivalent: "")
      item.target = self
      menu.addItem(item)
    }
    let welcomeItem = NSMenuItem(
      title: L10n.string(.statusMenuWelcome), action: #selector(openWelcome), keyEquivalent: "")
    welcomeItem.target = self
    menu.addItem(welcomeItem)
    menu.addItem(.separator())
    let quit = NSMenuItem(
      title: L10n.string(.statusMenuQuit), action: #selector(NSApplication.terminate(_:)),
      keyEquivalent: "q")
    quit.keyEquivalentModifierMask = .command
    quit.target = NSApp
    menu.addItem(quit)
  }

  private func errorItem(line: Int, column: Int) -> NSMenuItem {
    let head = L10n.string(.statusMenuRulesError)
    let detail = L10n.string(.statusMenuRulesErrorDetail, line, column)
    let item = NSMenuItem(
      title: head + "\n" + detail, action: #selector(openRules), keyEquivalent: "")
    item.target = self
    let text = NSMutableAttributedString(
      string: head + "\n", attributes: [.font: NSFont.menuFont(ofSize: 0)])
    text.append(
      NSAttributedString(
        string: detail,
        attributes: [
          .font: NSFont.menuFont(ofSize: NSFont.smallSystemFontSize),
          .foregroundColor: NSColor.secondaryLabelColor,
        ]))
    item.attributedTitle = text
    if let symbol = NSImage(
      systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)
    {
      item.image = symbol.withSymbolConfiguration(.init(paletteColors: [.systemYellow]))
    }
    return item
  }

  @objc func openRules() {
    if let error = actions.open() { showAlert(error, actions.rulesPath) }
  }

  @objc func revealRules() {
    if let error = actions.reveal() { showAlert(error, actions.rulesPath) }
  }

  @objc func makeDefault() {
    system.makeDefault { [weak self] error in
      if let error { MainActor.assumeIsolated { self?.showDefaultFailed(error) } }
    }
  }

  @objc func openWelcome() { welcome.show() }

  /// The native alert of S-2: warning symbol, title, message with the path, one OK button.
  static func presentAlert(_ error: Error, _ path: URL) {
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = L10n.string(.statusAlertRulesCreateFailedTitle)
    alert.informativeText = L10n.string(.statusAlertRulesCreateFailedMessage, path.path)
    alert.addButton(withTitle: L10n.string(.statusAlertOk))
    NSApp.activate(ignoringOtherApps: true)
    alert.runModal()
  }
}
