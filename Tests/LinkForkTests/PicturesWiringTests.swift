import AppKit
import PickerCore
import XCTest

@testable import LinkFork

private final class StubChrome: ChromePort {
  func isChromeFound() -> Bool { true }
  func launch(_ command: LaunchCommand, seq: Int) -> Bool { true }
}

private struct StubClipboard: ClipboardPort { func copy(_ link: Link) {} }
private struct StubRules: RulesPort { func load() -> Rules { .none } }
private final class StubEvents: EventPort { func write(_ event: EventLog.Event, seq: Int) {} }

/// R-4, S-1: the picture read from Local State reaches the row of its own profile directory.
@MainActor
final class PicturesWiringTests: XCTestCase {
  private var fixtures: URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("Fixtures/chrome-3")
  }

  private func run(delay: Duration?, loadingDelay: Duration) async throws -> PickerModel {
    let presenter = PickerPresenter(app: FakeApp(), pointer: { .zero }, screens: { [] }, animates: false)
    let coordinator = LinkCoordinator(
      chrome: StubChrome(), clipboard: StubClipboard(),
      localState: LocalStateSource(dataFolder: fixtures, delay: delay), rules: StubRules(),
      events: StubEvents(), presenter: presenter, loadingDelay: loadingDelay)
    coordinator.receive(urlString: "https://example.com/")
    for _ in 0..<3000 {
      if let m = presenter.liveModel, !m.isLoading { break }
      try await Task.sleep(for: .milliseconds(2))
    }
    let model = try XCTUnwrap(presenter.liveModel)
    addTeardownBlock { @MainActor in presenter.close() }
    return model
  }

  private func assertPicture(_ model: PickerModel, file: StaticString = #filePath, line: UInt = #line)
  {
    XCTAssertFalse(model.isLoading, file: file, line: line)
    let withPicture = model.rows.filter { $0.pictureData != nil }
    XCTAssertEqual(withPicture.map(\.kind), [.profile(directory: "Profile 1")], file: file, line: line)
    XCTAssertNotNil(withPicture.first.flatMap { $0.pictureData.flatMap { NSImage(data: $0) } }, file: file, line: line)
  }

  func testFilledPickerDrawsTheProfilePicture() async throws {
    assertPicture(try await run(delay: nil, loadingDelay: .milliseconds(150)))
  }

  func testPictureArrivesWithTheRowsOfALoadingPicker() async throws {
    assertPicture(try await run(delay: .milliseconds(300), loadingDelay: .milliseconds(10)))
  }
}
