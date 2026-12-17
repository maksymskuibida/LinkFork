import AppKit
import XCTest

@testable import LinkFork
@testable import PickerCore

final class ClipboardTests: XCTestCase {
  func testExactStringIsOnThePasteboard() {
    let board = NSPasteboard(
      name: NSPasteboard.Name("linkfork-test-" + UUID().uuidString))
    defer { board.releaseGlobally() }
    board.clearContents()
    board.setString("old", forType: .string)
    let url = "https://example.com/a%20b?q=1&r=%2F#frag%23"
    Clipboard(pasteboard: board).copy(Link(urlString: url)!)
    XCTAssertEqual(board.string(forType: .string), url)
  }
}
