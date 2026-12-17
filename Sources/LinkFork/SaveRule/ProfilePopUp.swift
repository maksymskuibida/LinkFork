import AppKit
import PickerCore
import SwiftUI

/// Q-6, S-3: a native pop-up button with one item per profile, its 16 pt avatar and name.
struct ProfilePopUp: NSViewRepresentable {
  let profiles: [Profile]
  let pictures: [String: Data]
  let chosenDirectory: String?
  let focused: Bool
  /// The accessibility label, `save.a11y.profile` with the chosen name.
  let label: String
  var onChoose: (String) -> Void
  var register: (NSPopUpButton) -> Void = { _ in }

  /// The pop-up button of these profiles, on the chosen one.
  @MainActor
  static func makeButton(
    profiles: [Profile], pictures: [String: Data], chosenDirectory: String?
  ) -> NSPopUpButton {
    let button = NSPopUpButton(frame: .zero, pullsDown: false)
    button.autoenablesItems = false
    fill(button, profiles: profiles, pictures: pictures, chosenDirectory: chosenDirectory)
    return button
  }

  @MainActor
  static func fill(
    _ button: NSPopUpButton, profiles: [Profile], pictures: [String: Data],
    chosenDirectory: String?
  ) {
    button.removeAllItems()
    for profile in profiles {
      let item = NSMenuItem(title: profile.name, action: nil, keyEquivalent: "")
      let picture = pictures[profile.directory].flatMap { NSImage(data: $0) }
      item.image = AvatarImage.make(
        colorARGB: profile.colorARGB,
        initial: profile.name.first.map { String($0).uppercased() } ?? "", picture: picture)
      item.representedObject = profile.directory
      button.menu?.addItem(item)
    }
    if let chosenDirectory,
      let index = profiles.firstIndex(where: { $0.directory == chosenDirectory })
    {
      button.selectItem(at: index)
    }
  }

  final class Coordinator: NSObject {
    var onChoose: (String) -> Void = { _ in }
    @objc func chosen(_ sender: NSPopUpButton) {
      guard let directory = sender.selectedItem?.representedObject as? String else { return }
      onChoose(directory)
    }
  }

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeNSView(context: Context) -> NSPopUpButton {
    let button = Self.makeButton(
      profiles: profiles, pictures: pictures, chosenDirectory: chosenDirectory)
    button.target = context.coordinator
    button.action = #selector(Coordinator.chosen(_:))
    button.setAccessibilityLabel(label)
    button.setAccessibilityIdentifier("save.profile")
    context.coordinator.onChoose = onChoose
    register(button)
    return button
  }

  func updateNSView(_ button: NSPopUpButton, context: Context) {
    context.coordinator.onChoose = onChoose
    let current = button.selectedItem?.representedObject as? String
    if current != chosenDirectory || button.numberOfItems != profiles.count {
      Self.fill(
        button, profiles: profiles, pictures: pictures, chosenDirectory: chosenDirectory)
    }
    button.setAccessibilityLabel(label)
    // The system draws its focus ring while the button is the first responder.
    if let window = button.window {
      if focused, window.firstResponder !== button {
        window.makeFirstResponder(button)
      } else if !focused, window.firstResponder === button {
        window.makeFirstResponder(nil)
      }
    }
  }

  func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSPopUpButton, context: Context)
    -> CGSize?
  {
    nsView.fittingSize
  }
}
