import AppKit
import PickerCore

/// What the delegate hands links to: the coordinator's two entries (C-9).
@MainActor
protocol LinkReceiver: AnyObject {
  func receive(urlString: String)
  func receive(filePath: String)
}

extension LinkCoordinator: LinkReceiver {}

/// C-10: takes links in from the get-URL Apple Event and from opened files.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  private let receiver: LinkReceiver
  var receiverForTesting: LinkReceiver { receiver }
  private var statusMenu: StatusMenu?
  let system: SystemIntegrating
  private let welcome: WelcomeShowing
  private let environment: AppEnvironment
  private let defaults: UserDefaults

  init(
    receiver: LinkReceiver, environment: AppEnvironment = .current(),
    system: SystemIntegrating? = nil, welcome: WelcomeShowing? = nil,
    defaults: UserDefaults = .standard
  ) {
    let system = system ?? SystemIntegration(environment: environment)
    self.receiver = receiver
    self.environment = environment
    self.system = system
    self.welcome = welcome ?? WelcomeWindowController(environment: environment, system: system)
    self.defaults = defaults
    super.init()
  }

  /// The one place the coordinator is built (H-9, H-17): one system integration, one rules store.
  convenience init(
    environment: AppEnvironment, events: EventLog, defaults: UserDefaults = .standard
  ) {
    let system = SystemIntegration(environment: environment)
    let store = RulesFileStore(environment: environment)
    let launcher = ChromeLauncher(environment: environment, events: events)
    let coordinator = LinkCoordinator(
      chrome: launcher,
      clipboard: Clipboard(),
      localState: LocalStateSource(environment: environment),
      rules: store,
      events: events,
      presenter: PickerPresenter(),
      pickerTimeout: environment.pickerTimeout,
      writer: store, system: system)
    launcher.isIdle = { [weak coordinator] in coordinator?.isIdle ?? true }
    launcher.hasQueuedLinks = { [weak coordinator] in coordinator?.hasQueuedLinks ?? false }
    self.init(
      receiver: coordinator, environment: environment, system: system,
      welcome: nil, defaults: defaults)
  }

  func applicationWillFinishLaunching(_ notification: Notification) {
    NSAppleEventManager.shared().setEventHandler(
      self, andSelector: #selector(handleGetURL(_:withReplyEvent:)),
      forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    statusMenu = StatusMenu(environment: environment, system: system, welcome: welcome)
    let shown = defaults.bool(forKey: WelcomeWindowController.shownKey)
    if WelcomePolicy.showAtLaunch(
      isTestInstance: environment.isTestInstance, forced: environment.showWelcomeAtLaunch,
      alreadyShown: shown)
    {
      welcome.show()
    }
  }

  func application(_ application: NSApplication, open urls: [URL]) {
    for url in urls { receiver.receive(filePath: url.path) }
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

  /// The event's exact direct-object string, untouched (D-12, TH-2).
  @objc func handleGetURL(
    _ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor
  ) {
    guard let string = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue
    else { return }
    receiver.receive(urlString: string)
  }
}
