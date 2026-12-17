import AppKit
import PickerCore

/// R-9: clears the pasteboard and writes the exact link string.
final class Clipboard: ClipboardPort {
  private let pasteboard: NSPasteboard

  init(pasteboard: NSPasteboard = .general) {
    self.pasteboard = pasteboard
  }

  func copy(_ link: Link) {
    pasteboard.clearContents()
    pasteboard.setString(link.exactString, forType: .string)
  }
}
