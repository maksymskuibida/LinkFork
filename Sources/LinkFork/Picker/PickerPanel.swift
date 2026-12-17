import AppKit
import PickerCore
import SwiftUI

/// The presenter's one live model, shared by the panel's input and the views (H-7).
/// `model` stays readable after `isLive` turns false so a closing panel keeps drawing.
@MainActor
final class LiveModel: ObservableObject {
  @Published var model: PickerModel
  var isLive = true
  init(_ model: PickerModel) { self.model = model }
}

/// What the hosted SwiftUI draws: the live model, as it changes.
struct PickerRoot: View {
  @ObservedObject var live: LiveModel
  var maxPanelHeight: CGFloat?
  var onRowFrames: ([Int: CGRect]) -> Void

  var body: some View {
    PickerView(
      model: live.model, maxPanelHeight: maxPanelHeight,
      onRowFrames: onRowFrames)
  }
}

/// D-17: the borderless, non-activating key panel. Keys, hover and clicks become picker-model calls;
/// every call that gives an action ends in `dispatch`, the last thing the panel does on that path (F-61).
@MainActor
final class PickerPanel: NSPanel, NSWindowDelegate {
  let live: LiveModel
  let hostingView: NSHostingView<PickerRoot>
  /// Hands one action to the presenter. Nothing is touched after it returns.
  var dispatch: ((PickerAction) -> Void)?
  /// Row frames in the hosting view's space (y down), as U-10 reports them.
  var rowFrames: [Int: CGRect] = [:]
  /// True once an action was sent or the panel closed itself: it takes no more input.
  var inputDone = false

  /// The save window of C-19 while it is open over this panel (A-4); the picker takes no keys or hover then.
  var saveWindow: SaveRulePanel?
  var saveObserver: Any?
  /// Key status of a window; tests inject it, the system answers otherwise.
  var keyProbe: ((NSWindow) -> Bool)?
  private func isKey(_ w: NSWindow) -> Bool { keyProbe?(w) ?? w.isKeyWindow }

  private var pressedRow: Int?
  private var clickMonitor: Any?

  init(
    live: LiveModel, choice: MaterialChoice = PickerBackground.runningChoice,
    maxPanelHeight: CGFloat? = nil
  ) {
    self.live = live
    let sink = FramesSink()
    hostingView = NSHostingView(
      rootView: PickerRoot(
        live: live, maxPanelHeight: maxPanelHeight,
        onRowFrames: { sink.apply($0) }))
    super.init(
      contentRect: NSRect(x: 0, y: 0, width: 340, height: 200),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    sink.panel = self
    isOpaque = false
    backgroundColor = .clear
    hasShadow = true
    level = .popUpMenu
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    hidesOnDeactivate = false
    isReleasedWhenClosed = false
    isMovable = false
    acceptsMouseMovedEvents = true
    delegate = self

    let content = PickerBackground.make(hosting: hostingView, choice: choice)
    content.wantsLayer = true
    contentView = content
    content.addTrackingArea(
      NSTrackingArea(
        rect: content.bounds,
        options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect],
        owner: self, userInfo: nil))
  }

  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }

  // MARK: - Click outside (R-5, J-4)

  func installClickMonitor() {
    guard clickMonitor == nil else { return }
    clickMonitor = NSEvent.addGlobalMonitorForEvents(
      matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.handleClickOutside() }
    }
  }

  func removeClickMonitor() {
    if let m = clickMonitor { NSEvent.removeMonitor(m) }
    clickMonitor = nil
  }

  /// The click-outside monitor's handler, exposed for tests.
  func handleClickOutside() { closeBySelf() }

  /// The panel closes itself: out first, then `.close` as the last step.
  func closeBySelf() {
    guard !inputDone, live.isLive else { return }
    inputDone = true
    removeClickMonitor()
    clearPressed()
    dismissSaveWindow()
    orderOut(nil)
    dispatch?(.close)
  }

  // MARK: - Key status (TH-10)

  func windowDidBecomeKey(_ notification: Notification) {
    guard live.isLive else { return }
    live.model.keyTime = ProcessInfo.processInfo.systemUptime
    // Key never rests on the picker while its save window is open (F-109).
    if let window = saveWindow, window.isVisible {
      DispatchQueue.main.async { MainActor.assumeIsolated { window.makeKey() } }
    }
  }

  /// Key moving to the panel's own save window keeps the picker open (C-11, A-4 item 3).
  func windowDidResignKey(_ notification: Notification) {
    guard saveWindow != nil else {
      closeBySelf()
      return
    }
    // With the save window open, close both unless key went to one of them (F-109).
    DispatchQueue.main.async { MainActor.assumeIsolated { self.closeUnlessKeyInside() } }
  }

  /// Closes both windows and sends `.close` once when key is on neither window.
  func closeUnlessKeyInside() {
    guard let window = saveWindow, !isKey(self), !isKey(window) else { return }
    closeBySelf()
  }

  /// Closes the save window at once, without giving key back; the closing paths use it.
  func dismissSaveWindow() {
    if let o = saveObserver { NotificationCenter.default.removeObserver(o) }
    saveObserver = nil
    guard let window = saveWindow else { return }
    saveWindow = nil
    window.dispatch = nil
    removeChildWindow(window)
    window.orderOut(nil)
  }

  // MARK: - Keys (R-6, R-8, R-9)

  override func sendEvent(_ event: NSEvent) {
    // Plain keys never reach a first responder, so none can move focus (R-6).
    if event.type == .keyDown, !event.modifierFlags.contains(.command) {
      keyDown(with: event)
      return
    }
    super.sendEvent(event)
  }

  override func keyDown(with event: NSEvent) {
    guard saveWindow == nil, let key = Self.key(for: event) else { return }
    forward(KeyEvent(key: key, isARepeat: event.isARepeat, timestamp: event.timestamp))
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    guard event.type == .keyDown, saveWindow == nil else { return false }
    let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
    let chars = event.charactersIgnoringModifiers?.lowercased()
    let key: PickerKey
    if flags == .command, chars == "c" {
      key = .commandC
    } else if flags == [.command, .shift], chars == "n" {
      key = .commandShiftN
    } else if flags == .command, chars == "s" {
      key = .commandS
    } else {
      return false
    }
    forward(KeyEvent(key: key, isARepeat: event.isARepeat, timestamp: event.timestamp))
    return true
  }

  override func cancelOperation(_ sender: Any?) {
    forward(
      KeyEvent(
        key: .escape, isARepeat: false, timestamp: ProcessInfo.processInfo.systemUptime))
  }

  static func key(for event: NSEvent) -> PickerKey? {
    let flags = event.modifierFlags
    if flags.contains(.command) || flags.contains(.control) || flags.contains(.option) {
      return nil
    }
    switch event.keyCode {
    case 18: return .digit(1)
    case 19: return .digit(2)
    case 20: return .digit(3)
    case 21: return .digit(4)
    case 23: return .digit(5)
    case 22: return .digit(6)
    case 26: return .digit(7)
    case 28: return .digit(8)
    case 25: return .digit(9)
    case 83: return .digit(1)
    case 84: return .digit(2)
    case 85: return .digit(3)
    case 86: return .digit(4)
    case 87: return .digit(5)
    case 88: return .digit(6)
    case 89: return .digit(7)
    case 91: return .digit(8)
    case 92: return .digit(9)
    case 125: return .down
    case 126: return .up
    case 48: return .tab(shift: flags.contains(.shift))
    case 36, 76: return .returnKey
    case 53: return .escape
    default: return nil
    }
  }

  private func forward(_ event: KeyEvent) {
    guard !inputDone, live.isLive, saveWindow == nil else { return }
    var model = live.model
    let action = PickerKeys.handle(event, model: &model)
    live.model = model
    send(action)
  }

  /// Finishes the panel's own changes, then makes the call: the last step of the path.
  private func send(_ action: PickerAction) {
    guard action != .nothing else { return }
    // Opening the save window settles nothing: the presenter handles it (H-16).
    if action == .openSaveRule {
      clearPressed()
      dispatch?(action)
      return
    }
    inputDone = true
    clearPressed()
    dispatch?(action)
  }

  // MARK: - Mouse (R-6, J-5)

  func rowIndex(atWindowPoint p: NSPoint) -> Int? {
    let q = hostingView.convert(p, from: nil)
    let point = hostingView.isFlipped ? q : CGPoint(x: q.x, y: hostingView.bounds.height - q.y)
    return rowFrames.filter { $0.value.contains(point) }.keys.sorted().first
  }

  /// The window point at the centre of a row frame (for tests and hit-testing alike).
  func windowPoint(forHostingPoint p: CGPoint) -> NSPoint {
    let q = hostingView.isFlipped ? p : CGPoint(x: p.x, y: hostingView.bounds.height - p.y)
    return hostingView.convert(q, to: nil)
  }

  private func setHover(_ index: Int?) {
    guard !inputDone, live.isLive, saveWindow == nil else { return }
    live.model.setHovered(index)
  }

  override func mouseMoved(with event: NSEvent) {
    setHover(rowIndex(atWindowPoint: event.locationInWindow))
  }

  override func mouseEntered(with event: NSEvent) {
    setHover(rowIndex(atWindowPoint: event.locationInWindow))
  }

  override func mouseExited(with event: NSEvent) { setHover(nil) }

  override func mouseDown(with event: NSEvent) {
    guard !inputDone, live.isLive, saveWindow == nil else { return }
    pressedRow = rowIndex(atWindowPoint: event.locationInWindow)
    live.model.setPressed(pressedRow)
  }

  override func mouseUp(with event: NSEvent) {
    guard !inputDone, live.isLive, saveWindow == nil else { return }
    let pressed = pressedRow
    clearPressed()
    guard let pressed, rowIndex(atWindowPoint: event.locationInWindow) == pressed else { return }
    send(PickerKeys.click(row: pressed, model: live.model))
  }

  func clearPressed() {
    pressedRow = nil
    if live.model.pressedIndex != nil { live.model.setPressed(nil) }
  }

  // MARK: - Size

  /// Fits the panel to its content, keeping its top-left corner where the placement put it.
  func fitToContent(top: Double? = nil) {
    hostingView.layoutSubtreeIfNeeded()
    let size = hostingView.fittingSize
    guard size.width > 0, size.height > 0 else { return }
    let oldTop = frame.maxY
    setContentSize(size)
    var f = frame
    f.origin.y = (top ?? oldTop) - f.height
    setFrameOrigin(f.origin)
  }
}

/// Lets the hosted view report row frames to a panel that does not exist yet when the view is built.
@MainActor
private final class FramesSink {
  weak var panel: PickerPanel?
  func apply(_ frames: [Int: CGRect]) { panel?.rowFrames = frames }
}
