import AppKit
import PickerCore
import SwiftUI

/// The picker's material (D-10, R-11): Liquid Glass or the popover vibrancy, each holding the same hosting view.
enum PickerBackground {
  /// The material of the running macOS.
  static var runningChoice: MaterialChoice {
    let v = ProcessInfo.processInfo.operatingSystemVersion
    return MaterialChoice.for(major: v.majorVersion, minor: v.minorVersion)
  }

  static func make(hosting: NSView, choice: MaterialChoice = runningChoice) -> NSView {
    hosting.translatesAutoresizingMaskIntoConstraints = false
    if choice == .liquidGlass, #available(macOS 26, *) {
      let glass = NSGlassEffectView()
      glass.style = .regular
      glass.contentView = hosting
      return glass
    }
    let effect = NSVisualEffectView()
    effect.material = .popover
    effect.blendingMode = .behindWindow
    effect.state = .active
    effect.wantsLayer = true
    effect.layer?.cornerRadius = 12
    effect.layer?.cornerCurve = .continuous
    effect.layer?.masksToBounds = true
    effect.addSubview(hosting)
    NSLayoutConstraint.activate([
      hosting.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
      hosting.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
      hosting.topAnchor.constraint(equalTo: effect.topAnchor),
      hosting.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
    ])
    return effect
  }
}
