import XCTest

@testable import PickerCore

@MainActor
final class RulesFileCoordinatorTests: XCTestCase {
  var root: URL!

  override func setUpWithError() throws {
    root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  }

  override func tearDown() { try? FileManager.default.removeItem(at: root) }

  private func assertPickerShowsBrokenNote(_ contents: Data) async throws {
    try contents.write(to: root.appendingPathComponent("rules.json"))
    let store = RulesFileStore(
      environment: AppEnvironment(
        environment: ["LINKFORK_SUPPORT_DIR": root.path], home: root))
    let chrome = FakeChrome()
    let presenter = FakePresenter()
    let c = LinkCoordinator(
      chrome: chrome, clipboard: FakeClipboard(), localState: FakeLocalState(), rules: store,
      events: FakeEvents(), presenter: presenter)
    c.receive(urlString: "https://a.example.com/")
    await eventually("picker") { presenter.presented.count == 1 }
    let notes = presenter.presented[0].notes.map(\.key)
    XCTAssertTrue(notes.contains(.pickerMessageRulesBroken))
    XCTAssertTrue(chrome.launched.isEmpty)
  }

  func testTwoMegabyteFileShowsThePickerWithTheNote() async throws {
    try await assertPickerShowsBrokenNote(Data(repeating: 0x20, count: 2 * 1024 * 1024))
  }

  func testHundredThousandDeepFileShowsThePickerWithTheNote() async throws {
    try await assertPickerShowsBrokenNote(Data(String(repeating: "[", count: 100_000).utf8))
  }
}
