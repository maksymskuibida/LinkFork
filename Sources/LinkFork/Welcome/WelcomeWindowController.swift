import AppKit
import PickerCore
import SwiftUI

/// The welcome window: closes on Esc and on Command-W, which an agent app has no File menu for (C-20).
final class WelcomeWindow: NSWindow {
  override func cancelOperation(_ sender: Any?) { performClose(nil) }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    if event.type == .keyDown, flags == .command, event.charactersIgnoringModifiers == "w" {
      performClose(nil)
      return true
    }
    return super.performKeyEquivalent(with: event)
  }
}

/// C-20, D-27: owns at most one welcome window and what it shows.
@MainActor
final class WelcomeWindowController: NSObject, NSWindowDelegate {
  static let shownKey = "welcomeShown"

  typealias Announce = (String, NSAccessibilityPriorityLevel) -> Void

  /// The default announcement: a VoiceOver announcement at the given priority.
  static let postAnnouncement: Announce = { text, priority in
    guard let app = NSApp else { return }
    NSAccessibility.post(
      element: app, notification: .announcementRequested,
      userInfo: [.announcement: text, .priority: priority.rawValue])
  }

  private(set) var window: NSWindow?
  let model: WelcomeModel

  private let system: SystemIntegrating
  private let localState: LocalStatePort
  private let rules: RulesFileOpening
  private let defaults: UserDefaults
  private let isTestInstance: Bool
  private let announce: Announce
  private let showRulesAlert: (Error, URL) -> Void
  private var reading = false
  private var generation = 0
  private(set) var readTask: Task<Void, Never>?
  private var opened = false
  private var lastDefaultLine: String?
  private var lastAccessLine: String?

  init(
    environment: AppEnvironment = .current(),
    system: SystemIntegrating? = nil,
    localState: LocalStatePort? = nil,
    rules: RulesFileOpening? = nil,
    defaults: UserDefaults = .standard,
    announce: Announce? = nil,
    showRulesAlert: ((Error, URL) -> Void)? = nil
  ) {
    self.system = system ?? SystemIntegration(environment: environment)
    self.localState = localState ?? LocalStateSource(environment: environment)
    self.rules = rules ?? RulesFileActions(environment: environment)
    self.defaults = defaults
    self.isTestInstance = environment.isTestInstance
    self.announce = announce ?? WelcomeWindowController.postAnnouncement
    self.showRulesAlert = showRulesAlert ?? StatusMenu.presentAlert
    model = WelcomeModel(state: WelcomeState(), icon: NSApplication.shared.applicationIconImage)
    super.init()
    model.perform = { [weak self] in self?.perform($0) }
    model.done = { [weak self] in self?.window?.performClose(nil) }
  }

  /// Makes the window if needed, brings the app and the window forward, stays an agent app (R-1).
  func show() {
    loadWindow()
    NSApp.activate()
    window?.makeKeyAndOrderFront(nil)
  }

  /// Reads the three facts again; `showChecking` puts the access step back to checking first.
  @discardableResult
  func refresh(showChecking: Bool = false) -> Task<Void, Never> {
    var next = model.state
    next.isDefault = system.isDefaultBrowser()
    let found = system.isChromeFound()
    if !found {
      generation += 1
      reading = false
      next.access = .chromeNotFound
      apply(next)
      return Task {}
    }
    if showChecking || !opened || next.access == .chromeNotFound { next.access = .checking }
    apply(next)
    if reading { return readTask ?? Task {} }
    reading = true
    let mine = generation
    let task = Task { [weak self, localState] in
      let (catalog, _) = await localState.read()
      guard let self, self.generation == mine else { return }
      self.reading = false
      var settled = self.model.state
      switch catalog {
      case .profiles(let list): settled.access = .readable(list.count)
      case .denied: settled.access = .denied
      case .unreadable: settled.access = .unreadable
      }
      self.apply(settled)
    }
    readTask = task
    return task
  }

  /// Stores the state and announces a state line that changed after the window opened.
  private func apply(_ state: WelcomeState) {
    model.state = state
    let defaultLine = WelcomeCard.defaultLine(state)
    if opened, defaultLine != nil, defaultLine != lastDefaultLine, let defaultLine {
      announce(defaultLine, .medium)
    }
    lastDefaultLine = defaultLine
    if state.access != .checking {
      let line = WelcomeCard.accessLine(state.access)
      if opened, line != lastAccessLine { announce(line, .medium) }
      lastAccessLine = line
    }
  }

  /// Builds the window and reads the first state, without showing anything; `show()` calls it.
  func loadWindow() {
    if window != nil { return }
    let window = WelcomeWindow(
      contentRect: NSRect(x: 0, y: 0, width: WelcomeView.width, height: 560),
      styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
    window.titlebarAppearsTransparent = true
    window.title = L10n.string(.welcomeTitle)
    window.titleVisibility = .hidden
    window.standardWindowButton(.miniaturizeButton)?.isEnabled = false
    window.standardWindowButton(.zoomButton)?.isEnabled = false
    window.isReleasedWhenClosed = false
    window.delegate = self
    let hosting = NSHostingView(rootView: WelcomeView(model: model))
    window.contentView = hosting
    window.setContentSize(hosting.fittingSize)
    center(window)
    self.window = window
    model.state = WelcomeState()
    opened = false
    lastDefaultLine = nil
    lastAccessLine = nil
    refresh()
    opened = true
  }

  /// Centred on the screen holding the pointer.
  private func center(_ window: NSWindow) {
    let pointer = NSEvent.mouseLocation
    let screen = NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main
    guard let area = screen?.visibleFrame else {
      window.center()
      return
    }
    let size = window.frame.size
    window.setFrameOrigin(
      NSPoint(x: area.midX - size.width / 2, y: area.midY - size.height / 2))
  }

  func windowDidBecomeKey(_ notification: Notification) {
    if opened { refresh() }
  }

  func windowWillClose(_ notification: Notification) {
    if !isTestInstance { defaults.set(true, forKey: Self.shownKey) }
    window?.delegate = nil
    window = nil
  }

  private func perform(_ button: WelcomeButton) {
    switch button {
    case .makeDefault:
      system.makeDefault { [weak self] error in
        guard let self else { return }
        if let error {
          var state = self.model.state
          state.lastError = String(describing: error)
          self.apply(state)
          DefaultFailedAlert(system: self.system).present(on: self.window)
        } else {
          self.refresh()
        }
      }
    case .openPrivacy:
      system.openAccessSettings()
    case .checkAgain:
      refresh(showChecking: true)
    case .openRules:
      if let error = rules.open() { showRulesAlert(error, rules.rulesPath) }
    }
  }
}
