import AppKit
import PickerCore
import QuartzCore

/// The parts of the application the presenter drives, so tests can watch them (D-17).
@MainActor
protocol AppHandle: AnyObject {
  var isActive: Bool { get }
  func unhideWithoutActivation()
  func activate()
  func hide(_ sender: Any?)
}

extension NSApplication: AppHandle {}

extension PanelRect {
  init(_ r: NSRect) { self.init(x: r.minX, y: r.minY, width: r.width, height: r.height) }
}

/// C-11, the showing and input half: conforms to `PresenterPort` exactly as H-7 says.
@MainActor
final class PickerPresenter: PresenterPort {
  private let app: AppHandle
  private let pointer: () -> NSPoint
  private let screens: () -> [ScreenArea]
  private let animates: Bool
  private let choice: MaterialChoice
  /// False keeps every window off the screen (tests); production shows them.
  private let onScreen: Bool

  private(set) var panel: PickerPanel?
  private var live: LiveModel?
  private var onAction: ((PickerAction) -> Void)?
  private var onFirstFrame: (() -> Void)?
  private var sent = false
  private var generation = 0
  private var placementPointer = PanelPoint(x: 0, y: 0)

  init(
    app: AppHandle? = nil,
    pointer: (() -> NSPoint)? = nil,
    screens: (() -> [ScreenArea])? = nil,
    animates: Bool = true, choice: MaterialChoice = PickerBackground.runningChoice,
    onScreen: Bool = true
  ) {
    self.onScreen = onScreen
    self.app = app ?? NSApplication.shared
    self.pointer = pointer ?? { NSEvent.mouseLocation }
    self.screens = screens ?? { PickerPresenter.systemScreens() }
    self.animates = animates
    self.choice = choice
  }

  static func systemScreens() -> [ScreenArea] {
    NSScreen.screens.map {
      ScreenArea(frame: PanelRect($0.frame), visibleFrame: PanelRect($0.visibleFrame))
    }
  }

  /// The live model, nil once the picker is closed.
  var liveModel: PickerModel? { live?.isLive == true ? live?.model : nil }
  var hasCallbacks: Bool { onAction != nil || onFirstFrame != nil }

  // MARK: - PresenterPort

  func present(
    _ model: PickerModel, onFirstFrame: @escaping () -> Void,
    onAction: @escaping (PickerAction) -> Void
  ) {
    tearDown()
    generation += 1
    let gen = generation
    sent = false
    self.onAction = onAction
    self.onFirstFrame = onFirstFrame
    let live = LiveModel(model)
    self.live = live

    let mouse = pointer()
    let point = PanelPoint(x: mouse.x, y: mouse.y)
    placementPointer = point
    let all = screens()
    let area = all.first { Self.contains($0.frame, point) } ?? all.first
    let cap = area.map { CGFloat($0.visibleFrame.height * 0.7) }

    let panel = PickerPanel(
      live: live, choice: choice, maxPanelHeight: cap)
    panel.dispatch = { [weak self] in self?.send($0) }
    self.panel = panel
    panel.fitToContent()
    place(panel)

    show(panel, generation: gen)
  }

  func rowsArrived(
    profiles: ProfileCatalog, pictures: [String: Data] = [:], notes: [PickerNote], queueCount: Int
  ) {
    guard let live, live.isLive, !sent else { return }
    var model = live.model
    let action = model.rowsArrived(profiles: profiles, notes: notes, pictures: pictures)
    model.queueCount = queueCount
    live.model = model
    panel?.rowFrames = [:]
    panel?.clearPressed()
    scheduleRefit()
    // The held-key action is the last step: the coordinator closes this picker inside it.
    send(action)
  }

  func updateQueueCount(_ count: Int) {
    guard let live, live.isLive else { return }
    live.model.queueCount = count
    scheduleRefit()
  }

  func close() {
    let panel = self.panel
    live?.isLive = false
    live = nil
    onAction = nil
    onFirstFrame = nil
    generation += 1
    panel?.inputDone = true
    panel?.dispatch = nil
    panel?.removeClickMonitor()
    panel?.dismissSaveWindow()
    guard let panel else { return }
    if animates, panel.isVisible {
      NSAnimationContext.runAnimationGroup(
        { ctx in
          ctx.duration = 0.08
          panel.animator().alphaValue = 0
        },
        completionHandler: {
          MainActor.assumeIsolated {
            panel.orderOut(nil)
            panel.alphaValue = 1
          }
        })
    } else {
      panel.orderOut(nil)
    }
  }

  /// Shows a failed save in the save window and keeps both windows open (H-16).
  func saveFailed(_ outcome: SaveOutcome) {
    guard live?.isLive == true, !sent, let window = panel?.saveWindow else { return }
    switch outcome {
    case .saved: return
    case .fileBroken(let line, let column):
      window.showError(.fileBroken(line: line, column: column))
    case .tooLarge: window.showError(.tooLarge)
    case .writeFailed: window.showError(.writeFailed)
    case .notConfirmed: window.showError(.notConfirmed)
    }
  }

  // MARK: - The save window (C-19, A-4)

  /// Opens the save window over the picker for the live model's link, profiles and selection.
  func openSaveRule() {
    guard let live, live.isLive, !sent, let panel, panel.saveWindow == nil, !panel.inputDone
    else { return }
    let model = live.model
    var profiles: [Profile] = []
    var pictures: [String: Data] = [:]
    for row in model.rows {
      guard case .profile(let directory) = row.kind else { continue }
      profiles.append(
        Profile(
          directory: directory, name: row.name ?? "", colorARGB: row.colorARGB,
          pictureFileName: row.pictureName))
      if let data = row.pictureData { pictures[directory] = data }
    }
    var selected: String?
    if model.rows.indices.contains(model.selectedIndex),
      case .profile(let directory) = model.rows[model.selectedIndex].kind
    {
      selected = directory
    }
    let window = SaveRulePanel(
      host: model.link.headerHost, profiles: profiles, pictures: pictures,
      pickerSelectedDirectory: selected, link: model.link, choice: choice)
    window.dispatch = { [weak self] in self?.saveWindowCalled($0) }
    panel.clearPressed()
    live.model.setHovered(nil)
    panel.saveWindow = window
    panel.saveObserver = NotificationCenter.default.addObserver(
      forName: NSWindow.didResignKeyNotification, object: window, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        DispatchQueue.main.async { MainActor.assumeIsolated { self?.saveWindowResignedKey() } }
      }
    }
    window.show(
      over: panel, visible: panel.screen?.visibleFrame, animates: animates, onScreen: onScreen)
  }

  /// The save window lost key: when it went to neither window, both close and `.close` goes once.
  func saveWindowResignedKey() {
    guard let panel, live?.isLive == true, !sent else { return }
    panel.closeUnlessKeyInside()
  }

  private func saveWindowCalled(_ callback: SaveRuleCallback) {
    switch callback {
    case .back: closeSaveWindow()
    case .save(let match, let directory):
      // The last step: the coordinator may call `close()` inside it (H-16).
      guard live?.isLive == true, !sent, let callback = onAction else { return }
      callback(.saveRule(match: match, directory: directory))
    }
  }

  /// Esc in the save window: only it closes; the picker is key again with its selection and a new key time.
  func closeSaveWindow() {
    guard let panel, let window = panel.saveWindow else { return }
    if let o = panel.saveObserver { NotificationCenter.default.removeObserver(o) }
    panel.saveObserver = nil
    panel.saveWindow = nil
    window.hide(animates: animates)
    guard live?.isLive == true else { return }
    live?.model.keyTime = ProcessInfo.processInfo.systemUptime
  }

  func yieldFocus() {
    panel?.orderOut(nil)
    if app.isActive { app.hide(nil) }
  }

  // MARK: - Internals

  /// One action per picker; recorded before the call, which is the last step of its path (F-61).
  private func send(_ action: PickerAction) {
    if action == .openSaveRule {
      openSaveRule()
      return
    }
    guard action != .nothing, !sent, let callback = onAction else { return }
    sent = true
    panel?.inputDone = true
    callback(action)
  }

  private func tearDown() {
    if panel != nil {
      panel?.dismissSaveWindow()
      live?.isLive = false
      panel?.inputDone = true
      panel?.dispatch = nil
      panel?.removeClickMonitor()
      panel?.orderOut(nil)
    }
    panel = nil
    live = nil
    onAction = nil
    onFirstFrame = nil
  }

  private func scheduleRefit() {
    DispatchQueue.main.async { [weak self] in
      MainActor.assumeIsolated { self?.refitNow() }
    }
  }

  /// Refits the panel to its content and places it again from the stored pointer (R-5).
  func refitNow() {
    guard let panel, panel.live.isLive else { return }
    panel.fitToContent()
    place(panel)
  }

  private func place(_ panel: PickerPanel) {
    let origin = PanelPlacement.origin(
      pointer: placementPointer,
      size: PanelSize(width: panel.frame.width, height: panel.frame.height), screens: screens())
    panel.setFrameOrigin(NSPoint(x: origin.x, y: origin.y))
  }

  private static func contains(_ r: PanelRect, _ p: PanelPoint) -> Bool {
    p.x >= r.minX && p.x <= r.maxX && p.y >= r.minY && p.y <= r.maxY
  }

  private func show(_ panel: PickerPanel, generation gen: Int) {
    let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    if animates, onScreen { panel.alphaValue = 0 }
    app.unhideWithoutActivation()
    panel.installClickMonitor()
    if onScreen { panel.makeKeyAndOrderFront(nil) }
    app.activate()
    guard onScreen else {
      panel.displayIfNeeded()
      return
    }

    if animates {
      NSAnimationContext.runAnimationGroup { ctx in
        ctx.duration = 0.12
        panel.animator().alphaValue = 1
      }
      if !reduceMotion, let layer = panel.contentView?.layer {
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
        layer.add(anim, forKey: "picker.scale")
      }
    }

    // The first frame: reported once, after the panel is drawn (R-13).
    CATransaction.begin()
    CATransaction.setCompletionBlock { [weak self] in
      MainActor.assumeIsolated { self?.reportFirstFrame(gen) }
    }
    panel.displayIfNeeded()
    CATransaction.commit()
  }

  private func reportFirstFrame(_ gen: Int) {
    guard gen == generation, let callback = onFirstFrame else { return }
    onFirstFrame = nil
    callback()
  }
}
