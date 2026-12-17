import AppKit
@testable import PickerCore
import XCTest

@testable import LinkFork

@MainActor
private final class FakeReceiver: LinkReceiver {
  var urls: [String] = []
  var files: [String] = []
  func receive(urlString: String) { urls.append(urlString) }
  func receive(filePath: String) { files.append(filePath) }
}

@MainActor
private final class SpyWelcome: WelcomeShowing {
  var shown = 0
  func show() { shown += 1 }
}

@MainActor
final class AppDelegateTests: XCTestCase {
  private func event(_ string: String) -> NSAppleEventDescriptor {
    let e = NSAppleEventDescriptor(
      eventClass: AEEventClass(kInternetEventClass), eventID: AEEventID(kAEGetURL),
      targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
      transactionID: AETransactionID(kAnyTransactionID))
    e.setParam(NSAppleEventDescriptor(string: string), forKeyword: AEKeyword(keyDirectObject))
    return e
  }

  func testUrlWithQueryFragmentAndEscapesArrivesIdentical() {
    let fake = FakeReceiver()
    let url = "https://example.com/a%20b/%E2%9C%93?q=1&r=%2F%3F#frag%23ment"
    AppDelegate(receiver: fake).handleGetURL(
      event(url), withReplyEvent: NSAppleEventDescriptor.null())
    XCTAssertEqual(fake.urls, [url])
  }

  func testRefusedStringReachesTheCoordinatorUnchanged() {
    let fake = FakeReceiver()
    let s = "--user-data-dir=/tmp/x"
    AppDelegate(receiver: fake).handleGetURL(
      event(s), withReplyEvent: NSAppleEventDescriptor.null())
    XCTAssertEqual(fake.urls, [s])
  }

  func testOpenedFileArrivesAsItsPath() {
    let fake = FakeReceiver()
    let url = URL(fileURLWithPath: "/tmp/a b/page.html")
    AppDelegate(receiver: fake).application(NSApplication.shared, open: [url])
    XCTAssertEqual(fake.files, ["/tmp/a b/page.html"])
  }

  func testClosingTheLastWindowDoesNotQuit() {
    XCTAssertFalse(
      AppDelegate(receiver: FakeReceiver()).applicationShouldTerminateAfterLastWindowClosed(
        NSApplication.shared))
  }

  private func launch(_ variables: [String: String]) -> (SpyWelcome, UserDefaults, String) {
    let suite = "AppDelegateTests-" + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let env = AppEnvironment(
      environment: variables.merging(["LINKFORK_SUPPORT_DIR": home.path]) { a, _ in a }, home: home)
    let spy = SpyWelcome()
    let delegate = AppDelegate(
      receiver: FakeReceiver(), environment: env, system: FakeSystemIntegration(), welcome: spy,
      defaults: defaults)
    delegate.applicationDidFinishLaunching(
      Notification(name: NSApplication.didFinishLaunchingNotification))
    return (spy, defaults, suite)
  }

  func testTestInstanceWithoutTheSwitchShowsNoWelcomeAndLeavesTheKey() {
    let (spy, defaults, suite) = launch([:])
    defer { defaults.removePersistentDomain(forName: suite) }
    XCTAssertEqual(spy.shown, 0)
    XCTAssertNil(defaults.object(forKey: WelcomeWindowController.shownKey))
  }

  func testTheSwitchShowsTheWelcomeAndLeavesTheKey() {
    let (spy, defaults, suite) = launch(["LINKFORK_SHOW_WELCOME": "1"])
    defer { defaults.removePersistentDomain(forName: suite) }
    XCTAssertEqual(spy.shown, 1)
    XCTAssertNil(defaults.object(forKey: WelcomeWindowController.shownKey))
  }

  func testCoordinatorGetsAWriterAndASystemPort() {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let env = AppEnvironment(environment: ["LINKFORK_SUPPORT_DIR": home.path], home: home)
    let delegate = AppDelegate(environment: env, events: EventLog(folder: home))
    XCTAssertTrue(delegate.system is SystemIntegration)
    XCTAssertTrue(delegate.receiverForTesting is LinkCoordinator)
    let coordinator = delegate.receiverForTesting as? LinkCoordinator
    XCTAssertTrue(coordinator?.writer is RulesFileStore)
    XCTAssertTrue(coordinator?.system is SystemIntegration)
  }
}
