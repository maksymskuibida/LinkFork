import AppKit
import PickerCore
import QuartzCore
import SwiftUI

/// The one callback out of the save window (C-19); the panel never writes the file.
enum SaveRuleCallback: Equatable {
  case save(match: String, directory: String)
  case back
}

/// C-19, S-3: a borderless, non-activating key panel over the picker.
@MainActor
final class SaveRulePanel: NSPanel, NSWindowDelegate {
  let live: SaveRuleLive
  let hostingView: NSHostingView<SaveRuleView>
  /// Hands one `save` or `back` to the presenter.
  var dispatch: ((SaveRuleCallback) -> Void)?
  /// True after a `save` went out, until `showError` says it came back.
  private(set) var saveSent = false
  private var closing = false

  init(
    host: String, profiles: [Profile], pictures: [String: Data] = [:],
    pickerSelectedDirectory: String?, link: PickerCore.Link,
    choice: MaterialChoice = PickerBackground.runningChoice,
    announce: @escaping (String, NSAccessibilityPriorityLevel) -> Void = SaveRuleLive
      .postAnnouncement
  ) {
    let model = SaveRuleModel(
      link: link, profiles: profiles, pickerSelectedDirectory: pickerSelectedDirectory,
      keyTime: .infinity)
    live = SaveRuleLive(model: model, host: host, pictures: pictures, announce: announce)
    hostingView = NSHostingView(rootView: SaveRuleView(live: live))
    super.init(
      contentRect: NSRect(x: 0, y: 0, width: 360, height: 300),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    isOpaque = false
    backgroundColor = .clear
    hasShadow = true
    level = .popUpMenu
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    hidesOnDeactivate = false
    isReleasedWhenClosed = false
    isMovable = false
    delegate = self
    let content = PickerBackground.make(hosting: hostingView, choice: choice)
    content.wantsLayer = true
    contentView = content

    live.onOption = { [weak self] in self?.click(option: $0) }
    live.onDoubleClick = { [weak self] in self?.doubleClick(option: $0) }
    live.onSave = { [weak self] in self?.clickSave() }
    live.onCancel = { [weak self] in self?.cancel() }
    live.onChoose = { [weak self] in self?.choose(directory: $0) }
    live.openMenu = { [weak self] in self?.live.popUp?.performClick(nil) }
    hostingView.layoutSubtreeIfNeeded()
    fit()
  }

  var model: SaveRuleModel { live.model }

  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }

  // MARK: - Placement and showing (S-3)

  /// Top-left 16 pt right of and below the parent's top-left corner, moved only as far as needed to sit in `visible`.
  static func origin(parent: NSRect, size: NSSize, visible: NSRect) -> NSPoint {
    var x = parent.minX + 16
    var top = parent.maxY - 16
    if x + size.width > visible.maxX { x = visible.maxX - size.width }
    if x < visible.minX { x = visible.minX }
    if top - size.height < visible.minY { top = visible.minY + size.height }
    if top > visible.maxY { top = visible.maxY }
    return NSPoint(x: x, y: top - size.height)
  }

  func fit() {
    hostingView.layoutSubtreeIfNeeded()
    let size = hostingView.fittingSize
    guard size.width > 0, size.height > 0 else { return }
    let top = frame.maxY
    setContentSize(size)
    setFrameOrigin(NSPoint(x: frame.minX, y: top - frame.height))
  }

  func place(over parent: NSWindow, visible: NSRect? = nil) {
    fit()
    let area = visible ?? parent.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? parent.frame
    setFrameOrigin(Self.origin(parent: parent.frame, size: frame.size, visible: area))
  }

  /// Adds the panel above `parent` and makes it key at once, with the picker's fade and scale.
  func show(
    over parent: NSWindow, visible: NSRect? = nil, animates: Bool = true, onScreen: Bool = true
  ) {
    place(over: parent, visible: visible)
    guard onScreen else { return }
    if animates { alphaValue = 0 }
    parent.addChildWindow(self, ordered: .above)
    makeKeyAndOrderFront(nil)
    guard animates else { return }
    NSAnimationContext.runAnimationGroup { ctx in
      ctx.duration = 0.12
      animator().alphaValue = 1
    }
    if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let layer = contentView?.layer {
      let bounds = layer.bounds
      let a = CGPoint(
        x: layer.anchorPoint.x * bounds.width, y: layer.anchorPoint.y * bounds.height)
      let c = CGPoint(x: bounds.midX, y: bounds.midY)
      let s: CGFloat = 0.98
      let from = CATransform3DScale(
        CATransform3DMakeTranslation((1 - s) * (c.x - a.x), (1 - s) * (c.y - a.y), 0), s, s, 1)
      let anim = CABasicAnimation(keyPath: "transform")
      anim.fromValue = NSValue(caTransform3D: from)
      anim.toValue = NSValue(caTransform3D: CATransform3DIdentity)
      anim.duration = 0.12
      anim.timingFunction = CAMediaTimingFunction(name: .easeOut)
      layer.add(anim, forKey: "save.scale")
    }
  }

  /// Closes the window with an 80 ms fade and hands key back to the parent.
  func hide(animates: Bool = true) {
    closing = true
    dispatch = nil
    let parent = parent
    let finish = { [weak self] in
      guard let self else { return }
      parent?.removeChildWindow(self)
      self.orderOut(nil)
      self.alphaValue = 1
      parent?.makeKey()
    }
    if animates, isVisible {
      NSAnimationContext.runAnimationGroup(
        { ctx in
          ctx.duration = 0.08
          animator().alphaValue = 0
        }, completionHandler: { MainActor.assumeIsolated { finish() } })
    } else {
      finish()
    }
  }

  // MARK: - Key status (TH-10)

  func windowDidBecomeKey(_ notification: Notification) {
    live.model.keyTime = ProcessInfo.processInfo.systemUptime
  }

  // MARK: - Keys

  override func sendEvent(_ event: NSEvent) {
    if event.type == .keyDown, !event.modifierFlags.contains(.command) {
      keyDown(with: event)
      return
    }
    super.sendEvent(event)
  }

  static func key(for event: NSEvent) -> SaveRuleKey? {
    if event.keyCode == 49, event.modifierFlags.isDisjoint(with: [.command, .control, .option]) {
      return .space
    }
    guard let key = PickerPanel.key(for: event) else { return nil }
    switch key {
    case .digit(let n): return .digit(n)
    case .down: return .down
    case .up: return .up
    case .tab(let shift): return .tab(shift: shift)
    case .returnKey: return .returnKey
    case .escape: return .escape
    default: return nil
    }
  }

  override func keyDown(with event: NSEvent) {
    guard let key = Self.key(for: event) else { return }
    forward(SaveRuleEvent(key: key, isARepeat: event.isARepeat, timestamp: event.timestamp))
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    guard event.type == .keyDown, let key = Self.key(for: event) else { return false }
    forward(SaveRuleEvent(key: key, isARepeat: event.isARepeat, timestamp: event.timestamp))
    return true
  }

  override func cancelOperation(_ sender: Any?) {
    forward(
      SaveRuleEvent(
        key: .escape, isARepeat: false, timestamp: ProcessInfo.processInfo.systemUptime))
  }

  private func forward(_ event: SaveRuleEvent) {
    guard !closing else { return }
    perform(SaveRuleKeys.map(event: event, model: live.model))
  }

  private func perform(_ action: SaveRuleAction) {
    guard !closing else { return }
    switch action {
    case .nothing:
      return
    case .select, .focusPopUp:
      live.model.apply(action)
    case .openProfileMenu:
      live.openMenu()
    case .save(let match, let directory):
      guard !saveSent else { return }
      saveSent = true
      dispatch?(.save(match: match, directory: directory))
    case .back:
      dispatch?(.back)
    }
  }

  // MARK: - Pointer

  /// The pointer is a key-like input: it counts only once the window is key (TH-10).
  private var isKeyed: Bool { live.model.keyTime.isFinite }

  func click(option index: Int) {
    guard isKeyed else { return }
    perform(SaveRuleKeys.click(option: index, model: live.model))
  }

  func doubleClick(option index: Int) {
    guard isKeyed else { return }
    perform(SaveRuleKeys.doubleClick(option: index, model: live.model))
  }

  func clickSave() {
    guard isKeyed else { return }
    perform(SaveRuleKeys.clickSave(model: live.model))
  }

  func cancel() { perform(.back) }

  /// A choice in the pop-up's menu sets the chosen directory; the pop-up holds the selection.
  func choose(directory: String) {
    guard live.model.profiles.contains(where: { $0.directory == directory }) else { return }
    live.model.profileDirectory = directory
    live.model.apply(.focusPopUp)
  }

  // MARK: - Outcome

  /// Shows a save outcome in the error note; the window takes input again.
  func showError(_ error: SaveRuleError) {
    saveSent = false
    live.showError(error)
    DispatchQueue.main.async { [weak self] in
      MainActor.assumeIsolated { self?.fit() }
    }
  }
}
