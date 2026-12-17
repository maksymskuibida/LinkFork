import AppKit
import PickerCore

/// C-20: the one owner of S-2's default-failed alert. The welcome window and the status menu both call it.
@MainActor
struct DefaultFailedAlert {
  let system: SystemIntegrating

  init(system: SystemIntegrating) { self.system = system }

  /// The native alert: title, text, then Open Desktop & Dock Settings and OK.
  func makeAlert() -> NSAlert {
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = L10n.string(.statusAlertDefaultFailedTitle)
    alert.informativeText = L10n.string(.statusAlertDefaultFailedMessage)
    alert.addButton(withTitle: L10n.string(.statusAlertOpenDesktopSettings))
    alert.addButton(withTitle: L10n.string(.statusAlertOk))
    return alert
  }

  /// A sheet on `window`, or a modal alert with none.
  func present(on window: NSWindow?) {
    let alert = makeAlert()
    if let window {
      alert.beginSheetModal(for: window) { response in
        MainActor.assumeIsolated { handle(response) }
      }
    } else {
      NSApp.activate()
      handle(alert.runModal())
    }
  }

  /// The first button opens the Desktop & Dock settings; OK does nothing.
  func handle(_ response: NSApplication.ModalResponse) {
    if response == .alertFirstButtonReturn { system.openDefaultBrowserSettings() }
  }
}
