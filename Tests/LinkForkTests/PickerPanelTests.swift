import AppKit
import PickerCore
import XCTest

@testable import LinkFork

@MainActor
final class FakeApp: AppHandle {
  var isActive = true
  var hideCalls = 0
  var unhideCalls = 0
  var activateCalls = 0
  func unhideWithoutActivation() { unhideCalls += 1 }
  func activate() { activateCalls += 1 }
  func hide(_ sender: Any?) { hideCalls += 1 }
}

@MainActor
final class PickerPanelTests: XCTestCase {
  private var saved: Bundle!
  private var presenters: [PickerPresenter] = []

  override func setUpWithError() throws {
    saved = L10n.bundle
    let path = FileManager.default.currentDirectoryPath + "/Resources"
    L10n.bundle = try XCTUnwrap(Bundle(path: path))
  }

  override func tearDown() {
    for p in presenters { p.close() }
    presenters = []
    L10n.bundle = saved
  }

  // MARK: - Helpers

  private let link = PickerFixtures.link
  private let visible = PanelRect(x: 0, y: 25, width: 1440, height: 850)

  private func makePresenter(
    app: FakeApp? = nil, pointer: NSPoint = NSPoint(x: 400, y: 600), onScreen: Bool = false
  ) -> PickerPresenter {
    let v = visible
    let p = PickerPresenter(
      app: app ?? FakeApp(), pointer: { pointer },
      screens: {
        [ScreenArea(frame: PanelRect(x: 0, y: 0, width: 1440, height: 900), visibleFrame: v)]
      },
      animates: false, choice: .vibrancy, onScreen: onScreen)
    presenters.append(p)
    return p
  }

  private func filled(_ n: Int = 3, queue: Int = 0) -> PickerModel {
    PickerModel(link: link, profiles: PickerFixtures.profiles(n), notes: [], queueCount: queue)
  }

  /// Presents and gives the model its key time, as the panel does when it becomes key.
  private func open(
    _ p: PickerPresenter, _ model: PickerModel, onAction: @escaping (PickerAction) -> Void
  ) -> PickerPanel {
    p.present(model, onFirstFrame: {}, onAction: onAction)
    let panel = p.panel!
    panel.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
    return panel
  }

  private func keyEvent(
    _ code: UInt16, chars: String = "", flags: NSEvent.ModifierFlags = [], repeats: Bool = false,
    at time: TimeInterval? = nil
  ) -> NSEvent {
    NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: flags,
      timestamp: time ?? ProcessInfo.processInfo.systemUptime + 100, windowNumber: 0, context: nil,
      characters: chars, charactersIgnoringModifiers: chars, isARepeat: repeats, keyCode: code)!
  }

  private func digit(_ n: Int) -> NSEvent {
    let codes: [Int: UInt16] = [1: 18, 2: 19, 3: 20, 4: 21, 5: 23, 6: 22, 7: 26, 8: 28, 9: 25]
    return keyEvent(codes[n]!, chars: String(n))
  }
  private var down: NSEvent { keyEvent(125) }
  private var up: NSEvent { keyEvent(126) }
  private var ret: NSEvent { keyEvent(36, chars: "\r") }
  private var esc: NSEvent { keyEvent(53, chars: "\u{1b}") }
  private var cmdC: NSEvent { keyEvent(8, chars: "c", flags: .command) }
  private var cmdShiftN: NSEvent { keyEvent(45, chars: "n", flags: [.command, .shift]) }

  private func mouse(_ type: NSEvent.EventType, _ p: NSPoint) -> NSEvent {
    NSEvent.mouseEvent(
      with: type, location: p, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
      eventNumber: 0, clickCount: 1, pressure: 1)!
  }

  private func giveRows(_ panel: PickerPanel) {
    panel.rowFrames = [
      0: CGRect(x: 10, y: 10, width: 200, height: 36),
      1: CGRect(x: 10, y: 50, width: 200, height: 36),
      2: CGRect(x: 10, y: 90, width: 200, height: 36),
    ]
  }

  private func center(_ panel: PickerPanel, row: Int) -> NSPoint {
    let f = panel.rowFrames[row]!
    return panel.windowPoint(forHostingPoint: CGPoint(x: f.midX, y: f.midY))
  }

  private func resign(_ panel: PickerPanel) {
    panel.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification))
  }

  // MARK: - The panel

  func testStyleKeyMainLevelAndCollectionBehaviour() {
    let p = makePresenter()
    let panel = open(p, filled()) { _ in }
    XCTAssertTrue(panel.styleMask.contains(.borderless))
    XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
    XCTAssertTrue(panel.canBecomeKey)
    XCTAssertFalse(panel.canBecomeMain)
    XCTAssertEqual(panel.level, .popUpMenu)
    XCTAssertEqual(panel.collectionBehavior, [.canJoinAllSpaces, .fullScreenAuxiliary, .transient])
    XCTAssertFalse(panel.hidesOnDeactivate)
    XCTAssertEqual(panel.backgroundColor, .clear)
    XCTAssertFalse(panel.isOpaque)
  }

  func testPresentShowsWithoutActivatingTheAppFirst() {
    let app = FakeApp()
    let p = makePresenter(app: app)
    _ = open(p, filled()) { _ in }
    XCTAssertEqual(app.unhideCalls, 1)
    XCTAssertEqual(app.activateCalls, 1)
  }

  func testPlacementKeepsFrameInsideVisibleFrame() {
    for pointer in [
      NSPoint(x: 1435, y: 30), NSPoint(x: 2, y: 895), NSPoint(x: 1439, y: 899), NSPoint(x: 0, y: 0),
    ] {
      let p = makePresenter(pointer: pointer)
      let panel = open(p, filled(12)) { _ in }
      let f = panel.frame
      XCTAssertGreaterThanOrEqual(f.minX, visible.minX - 0.5)
      XCTAssertLessThanOrEqual(f.maxX, visible.maxX + 0.5)
      XCTAssertGreaterThanOrEqual(f.minY, visible.minY - 0.5)
      XCTAssertLessThanOrEqual(f.maxY, visible.maxY + 0.5)
      p.close()
    }
  }

  func testLoadingPickerNearBottomStaysInsideVisibleFrameAfterRowsArrive() {
    let p = makePresenter(pointer: NSPoint(x: 400, y: 60))
    let panel = loading(p) { _ in }
    p.rowsArrived(profiles: PickerFixtures.profiles(10), notes: [], queueCount: 0)
    let done = expectation(description: "refit")
    DispatchQueue.main.async { done.fulfill() }
    wait(for: [done], timeout: 5)
    let f = panel.frame
    XCTAssertGreaterThanOrEqual(f.minY, visible.minY - 0.5)
    XCTAssertLessThanOrEqual(f.maxY, visible.maxY + 0.5)
    XCTAssertGreaterThanOrEqual(f.minX, visible.minX - 0.5)
    XCTAssertLessThanOrEqual(f.maxX, visible.maxX + 0.5)
  }

  // MARK: - Keys

  func testEveryKeyReachesTheModelAsTheRightCall() {
    var actions: [PickerAction] = []
    let p = makePresenter()
    let panel = open(p, filled()) { actions.append($0) }
    panel.keyDown(with: down)
    XCTAssertEqual(p.liveModel?.selectedIndex, 1)
    panel.keyDown(with: keyEvent(48, chars: "\t"))
    XCTAssertEqual(p.liveModel?.selectedIndex, 2)
    panel.keyDown(with: up)
    XCTAssertEqual(p.liveModel?.selectedIndex, 1)
    panel.keyDown(with: keyEvent(48, chars: "\t", flags: .shift))
    XCTAssertEqual(p.liveModel?.selectedIndex, 0)
    XCTAssertTrue(actions.isEmpty)
    panel.keyDown(with: digit(2))
    XCTAssertEqual(actions, [.chooseProfile(directory: "P2")])
  }

  func testKeypadDigitsReturnEnterAndEscape() {
    for (event, expected) in [
      (keyEvent(85, chars: "3"), PickerAction.chooseProfile(directory: "P3")),
      (keyEvent(36, chars: "\r"), .chooseProfile(directory: "P1")),
      (keyEvent(76, chars: "\u{3}"), .chooseProfile(directory: "P1")),
      (esc, .close),
    ] {
      var actions: [PickerAction] = []
      let p = makePresenter()
      let panel = open(p, filled()) { actions.append($0) }
      panel.keyDown(with: event)
      XCTAssertEqual(actions, [expected])
      p.close()
    }
  }

  func testDigitWithNoRowDoesNothing() {
    var actions: [PickerAction] = []
    let p = makePresenter()
    let panel = open(p, filled()) { actions.append($0) }
    panel.keyDown(with: digit(7))
    XCTAssertTrue(actions.isEmpty)
    panel.keyDown(with: digit(1))
    XCTAssertEqual(actions, [.chooseProfile(directory: "P1")])
  }

  func testAutoRepeatAndEarlyEventsAreIgnoredByTheModel() {
    var actions: [PickerAction] = []
    let p = makePresenter()
    let panel = open(p, filled()) { actions.append($0) }
    panel.keyDown(with: keyEvent(19, chars: "2", repeats: true))
    let keyTime = p.liveModel!.keyTime!
    panel.keyDown(with: keyEvent(19, chars: "2", at: keyTime - 1))
    XCTAssertTrue(actions.isEmpty)
    panel.keyDown(with: digit(2))
    XCTAssertEqual(actions.count, 1)
  }

  func testCommandShortcutsThroughPerformKeyEquivalent() {
    for (event, expected) in [(cmdC, PickerAction.copyLink), (cmdShiftN, .incognito)] {
      var actions: [PickerAction] = []
      let p = makePresenter()
      let panel = open(p, filled()) { actions.append($0) }
      XCTAssertTrue(panel.performKeyEquivalent(with: event))
      XCTAssertEqual(actions, [expected])
      p.close()
    }
    let p = makePresenter()
    let panel = open(p, filled()) { _ in }
    XCTAssertFalse(panel.performKeyEquivalent(with: keyEvent(0, chars: "a", flags: .command)))
  }

  func testChosenRowCallsOnActionOnceEvenWhenPressedTwice() {
    var actions: [PickerAction] = []
    let p = makePresenter()
    let panel = open(p, filled()) { actions.append($0) }
    panel.keyDown(with: digit(1))
    panel.keyDown(with: digit(1))
    panel.keyDown(with: ret)
    XCTAssertEqual(actions, [.chooseProfile(directory: "P1")])
  }

  // MARK: - Mouse

  func testHoverLeavesSelectionAndClickChoosesRow() {
    var actions: [PickerAction] = []
    let p = makePresenter()
    let panel = open(p, filled()) { actions.append($0) }
    giveRows(panel)
    panel.mouseMoved(with: mouse(.mouseMoved, center(panel, row: 2)))
    XCTAssertEqual(p.liveModel?.hoveredIndex, 2)
    XCTAssertEqual(p.liveModel?.selectedIndex, 0)
    panel.mouseExited(
      with: NSEvent.enterExitEvent(
        with: .mouseExited, location: center(panel, row: 2), modifierFlags: [], timestamp: 0,
        windowNumber: 0, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)!)
    XCTAssertNil(p.liveModel?.hoveredIndex)
    panel.mouseDown(with: mouse(.leftMouseDown, center(panel, row: 1)))
    XCTAssertEqual(p.liveModel?.pressedIndex, 1)
    panel.mouseUp(with: mouse(.leftMouseUp, center(panel, row: 1)))
    XCTAssertNil(p.liveModel?.pressedIndex)
    XCTAssertEqual(actions, [.chooseProfile(directory: "P2")])
  }

  func testMouseUpOnAnotherRowChoosesNothing() {
    var actions: [PickerAction] = []
    let p = makePresenter()
    let panel = open(p, filled()) { actions.append($0) }
    giveRows(panel)
    panel.mouseDown(with: mouse(.leftMouseDown, center(panel, row: 1)))
    panel.mouseUp(with: mouse(.leftMouseUp, center(panel, row: 2)))
    XCTAssertTrue(actions.isEmpty)
    XCTAssertNil(p.liveModel?.pressedIndex)
  }

  // MARK: - Closing

  func testResignKeyClosesAndSendsCloseOnce() {
    var actions: [PickerAction] = []
    let p = makePresenter()
    let panel = open(p, filled()) { actions.append($0) }
    resign(panel)
    resign(panel)
    panel.handleClickOutside()
    XCTAssertEqual(actions, [.close])
    XCTAssertFalse(panel.isVisible)
  }

  func testClickOutsideHandlerClosesAndSendsCloseOnce() {
    var actions: [PickerAction] = []
    let p = makePresenter()
    let panel = open(p, filled()) { actions.append($0) }
    panel.handleClickOutside()
    resign(panel)
    panel.handleClickOutside()
    XCTAssertEqual(actions, [.close])
    XCTAssertFalse(panel.isVisible)
  }

  func testResignKeyAfterChosenRowOrEscSendsNothingMore() {
    for event in [digit(1), esc] {
      var actions: [PickerAction] = []
      let p = makePresenter()
      let panel = open(p, filled()) { actions.append($0) }
      panel.keyDown(with: event)
      resign(panel)
      panel.handleClickOutside()
      XCTAssertEqual(actions.count, 1)
      p.close()
    }
  }

  func testCoordinatorCloseAfterPanelClosedItselfDoesNothingMore() {
    var actions: [PickerAction] = []
    let p = makePresenter()
    let panel = open(p, filled()) { actions.append($0) }
    resign(panel)
    p.close()
    resign(panel)
    XCTAssertEqual(actions, [.close])
  }

  func testCloseWithNoActionThenLossOfKeyAndClickOutsideSendNothing() {
    var actions: [PickerAction] = []
    let p = makePresenter()
    let panel = open(p, filled()) { actions.append($0) }
    p.close()
    resign(panel)
    panel.handleClickOutside()
    XCTAssertTrue(actions.isEmpty)
    XCTAssertFalse(panel.isVisible)
    XCTAssertNil(p.liveModel)
    XCTAssertFalse(p.hasCallbacks)
  }

  // MARK: - yieldFocus

  func testYieldFocusHidesAnActiveAppAndLeavesAnInactiveOne() {
    let active = FakeApp()
    let p = makePresenter(app: active)
    _ = open(p, filled()) { _ in }
    p.close()
    p.yieldFocus()
    XCTAssertEqual(active.hideCalls, 1)

    let inactive = FakeApp()
    inactive.isActive = false
    let q = makePresenter(app: inactive)
    _ = open(q, filled()) { _ in }
    q.close()
    q.yieldFocus()
    XCTAssertEqual(inactive.hideCalls, 0)
  }

  // MARK: - H-7: rows arriving

  private func loading(
    _ p: PickerPresenter, queue: Int = 0, onAction: @escaping (PickerAction) -> Void
  )
    -> PickerPanel
  {
    open(p, PickerModel(loadingLink: link, queueCount: queue), onAction: onAction)
  }

  func testHeldReturnOnSecondPlaceholderActsOnSecondProfile() {
    var actions: [PickerAction] = []
    let p = makePresenter()
    let panel = loading(p) { actions.append($0) }
    panel.keyDown(with: down)
    panel.keyDown(with: ret)
    XCTAssertTrue(actions.isEmpty)
    p.rowsArrived(profiles: PickerFixtures.profiles(3), notes: [], queueCount: 0)
    XCTAssertEqual(actions, [.chooseProfile(directory: "P2")])
  }

  func testHeldDigitActsOnThatProfile() {
    var actions: [PickerAction] = []
    let p = makePresenter()
    let panel = loading(p) { actions.append($0) }
    panel.keyDown(with: digit(3))
    p.rowsArrived(profiles: PickerFixtures.profiles(3), notes: [], queueCount: 0)
    XCTAssertEqual(actions, [.chooseProfile(directory: "P3")])
  }

  func testRowsArrivingWithNothingHeldSendsNothingAndSetsQueueCount() {
    var actions: [PickerAction] = []
    let p = makePresenter()
    _ = loading(p, queue: 0) { actions.append($0) }
    p.rowsArrived(profiles: PickerFixtures.profiles(3), notes: [], queueCount: 2)
    XCTAssertTrue(actions.isEmpty)
    XCTAssertEqual(p.liveModel?.queueCount, 2)
    XCTAssertEqual(p.liveModel?.rows.count, 6, "three profiles, incognito, copy link, save rule")
    XCTAssertEqual(p.liveModel?.isLoading, false)
  }

  func testUpdateQueueCountChangesOnlyTheCount() {
    var actions: [PickerAction] = []
    let p = makePresenter()
    let panel = open(p, filled()) { actions.append($0) }
    panel.keyDown(with: down)
    let before = p.liveModel!
    p.updateQueueCount(2)
    var expected = before
    expected.queueCount = 2
    XCTAssertEqual(p.liveModel, expected)
    XCTAssertEqual(p.liveModel?.selectedIndex, 1)
    XCTAssertEqual(p.liveModel?.rows, before.rows)
    XCTAssertEqual(p.liveModel?.notes, before.notes)
    XCTAssertTrue(actions.isEmpty)
  }

  func testRowsArrivedOrderAndReentrantClose() {
    var actions: [PickerAction] = []
    var seenQueue: Int?
    let p = makePresenter()
    let panel = open(p, PickerModel(loadingLink: link, queueCount: 0)) { [unowned p] a in
      actions.append(a)
      seenQueue = p.liveModel?.queueCount
      p.close()
    }
    panel.keyDown(with: digit(1))
    p.rowsArrived(profiles: PickerFixtures.profiles(3), notes: [], queueCount: 2)
    XCTAssertEqual(seenQueue, 2)
    XCTAssertEqual(actions, [.chooseProfile(directory: "P1")])
    assertSettled(p, panel, actions: actions)
  }

  // MARK: - F-61: close() inside onAction

  private func assertSettled(_ p: PickerPresenter, _ panel: PickerPanel, actions: [PickerAction]) {
    let before = actions.count
    XCTAssertFalse(panel.isVisible)
    XCTAssertNil(p.liveModel)
    XCTAssertFalse(p.hasCallbacks)
    resign(panel)
    panel.handleClickOutside()
    XCTAssertEqual(before, actions.count)
  }

  private func reentrant(
    expect: PickerAction, file: StaticString = #filePath, line: UInt = #line,
    _ trigger: (PickerPanel) -> Void
  ) {
    var actions: [PickerAction] = []
    let p = makePresenter()
    let panel = open(p, filled()) { [unowned p] a in
      actions.append(a)
      p.close()
    }
    giveRows(panel)
    trigger(panel)
    XCTAssertEqual(actions, [expect], file: file, line: line)
    assertSettled(p, panel, actions: actions)
  }

  func testReentrantCloseOnDigit() {
    reentrant(expect: .chooseProfile(directory: "P2")) { $0.keyDown(with: self.digit(2)) }
  }
  func testReentrantCloseOnReturn() {
    reentrant(expect: .chooseProfile(directory: "P1")) { $0.keyDown(with: self.ret) }
  }
  func testReentrantCloseOnCommandC() {
    reentrant(expect: .copyLink) { _ = $0.performKeyEquivalent(with: self.cmdC) }
  }
  func testReentrantCloseOnClick() {
    reentrant(expect: .chooseProfile(directory: "P2")) { panel in
      panel.mouseDown(with: self.mouse(.leftMouseDown, self.center(panel, row: 1)))
      panel.mouseUp(with: self.mouse(.leftMouseUp, self.center(panel, row: 1)))
    }
  }
  func testReentrantCloseOnResignKey() {
    reentrant(expect: .close) { self.resign($0) }
  }
  func testReentrantCloseOnClickOutside() {
    reentrant(expect: .close) { $0.handleClickOutside() }
  }

  // MARK: - The save window (C-11, A-4)

  private var cmdS: NSEvent { keyEvent(1, chars: "s", flags: .command) }

  /// Opens the picker, Cmd+S, and gives the save window its key time as the system would.
  private func openSaveWindow(
    _ p: PickerPresenter, _ model: PickerModel, onAction: @escaping (PickerAction) -> Void
  ) -> (PickerPanel, SaveRulePanel) {
    let panel = open(p, model, onAction: onAction)
    XCTAssertTrue(panel.performKeyEquivalent(with: cmdS))
    let window = panel.saveWindow!
    window.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
    return (panel, window)
  }

  func testCommandSOpensTheSaveWindowOnlyWithTheRowPresent() {
    var actions: [PickerAction] = []
    let p = makePresenter()
    let panel = open(p, filled()) { actions.append($0) }
    XCTAssertTrue(panel.performKeyEquivalent(with: cmdS))
    XCTAssertNotNil(panel.saveWindow)
    XCTAssertTrue(actions.isEmpty, "opening never goes through onAction")
    XCTAssertEqual(panel.saveWindow?.model.options.first?.pattern, "example.com")
    p.close()

    for model in [
      PickerModel(link: link, profiles: .unreadable, notes: [.profilesUnreadable]),
      PickerModel(link: link, profiles: .denied, notes: [.profilesDenied]),
      PickerModel(loadingLink: link),
    ] {
      var others: [PickerAction] = []
      let q = makePresenter()
      let other = open(q, model) { others.append($0) }
      _ = other.performKeyEquivalent(with: cmdS)
      XCTAssertNil(other.saveWindow)
      XCTAssertTrue(others.isEmpty)
      q.close()
    }
  }

  func testSaveRuleRowOpensTheWindowWithThePickersSelectedProfile() {
    var actions: [PickerAction] = []
    let p = makePresenter()
    let panel = open(p, filled()) { actions.append($0) }
    panel.keyDown(with: down)
    panel.keyDown(with: down)
    panel.keyDown(with: down)
    panel.keyDown(with: down)
    panel.keyDown(with: down)
    XCTAssertEqual(p.liveModel?.rows[p.liveModel!.selectedIndex].kind, .saveRule)
    panel.keyDown(with: ret)
    XCTAssertNotNil(panel.saveWindow)
    XCTAssertTrue(actions.isEmpty)
    XCTAssertFalse(panel.inputDone)
    XCTAssertEqual(panel.saveWindow?.model.profileDirectory, "P1", "not a profile row: the first")

    let q = makePresenter()
    let second = open(q, filled()) { _ in }
    second.keyDown(with: down)
    _ = second.performKeyEquivalent(with: cmdS)
    XCTAssertEqual(second.saveWindow?.model.profileDirectory, "P2")
  }

  func testPickerTakesNoKeysOrHoverWhileTheSaveWindowIsOpen() {
    var actions: [PickerAction] = []
    let p = makePresenter()
    let (panel, _) = openSaveWindow(p, filled()) { actions.append($0) }
    giveRows(panel)
    let before = p.liveModel
    panel.keyDown(with: down)
    panel.keyDown(with: digit(2))
    panel.keyDown(with: ret)
    XCTAssertFalse(panel.performKeyEquivalent(with: cmdC))
    panel.mouseMoved(with: mouse(.mouseMoved, center(panel, row: 1)))
    panel.mouseDown(with: mouse(.leftMouseDown, center(panel, row: 1)))
    panel.mouseUp(with: mouse(.leftMouseUp, center(panel, row: 1)))
    XCTAssertEqual(p.liveModel, before)
    XCTAssertTrue(actions.isEmpty)
  }

  func testPickerStaysOpenWhenTheSaveWindowBecomesKey() {
    var actions: [PickerAction] = []
    let p = makePresenter()
    let (panel, window) = openSaveWindow(p, filled()) { actions.append($0) }
    panel.keyProbe = { $0 === window }
    resign(panel)
    let later = expectation(description: "the deferred check has run")
    DispatchQueue.main.async { DispatchQueue.main.async { later.fulfill() } }
    wait(for: [later], timeout: 5)
    XCTAssertTrue(actions.isEmpty)
    XCTAssertFalse(panel.inputDone)
    XCTAssertTrue(window === panel.saveWindow)
  }

  func testEscInTheSaveWindowClosesOnlyItAndReturnsKeyToThePicker() {
    var actions: [PickerAction] = []
    let p = makePresenter()
    let panel = open(p, filled()) { actions.append($0) }
    panel.keyDown(with: down)
    _ = panel.performKeyEquivalent(with: cmdS)
    let window = panel.saveWindow!
    window.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
    let keyBefore = p.liveModel?.keyTime
    window.keyDown(with: esc)
    XCTAssertNil(panel.saveWindow)
    XCTAssertTrue(actions.isEmpty)
    XCTAssertFalse(panel.inputDone)
    XCTAssertEqual(p.liveModel?.selectedIndex, 1, "selection unchanged")
    XCTAssertGreaterThan(p.liveModel?.keyTime ?? 0, keyBefore ?? .infinity, "key time set again")
    // A key made before the picker was key again does nothing (TH-10).
    panel.keyDown(with: keyEvent(125, at: (p.liveModel?.keyTime ?? 0) - 1))
    XCTAssertEqual(p.liveModel?.selectedIndex, 1)
    panel.keyDown(with: down)
    XCTAssertEqual(p.liveModel?.selectedIndex, 2)
  }

  func testClickOutsideBothWindowsClosesBothAndSendsCloseOnce() {
    var actions: [PickerAction] = []
    let p = makePresenter()
    let (panel, window) = openSaveWindow(p, filled()) { actions.append($0) }
    panel.handleClickOutside()
    panel.handleClickOutside()
    resign(panel)
    XCTAssertEqual(actions, [.close])
    XCTAssertNil(panel.saveWindow)
    XCTAssertFalse(window.isVisible)
    XCTAssertFalse(panel.isVisible)
  }

  func testSaveWindowLosingKeyToAnotherAppClosesBothAndSendsCloseOnce() {
    var actions: [PickerAction] = []
    let closed = expectation(description: "one .close")
    closed.assertForOverFulfill = true
    let p = makePresenter()
    let (panel, window) = openSaveWindow(p, filled()) { action in
      actions.append(action)
      closed.fulfill()
    }
    panel.keyProbe = { _ in false }
    XCTAssertFalse(panel.isVisible, "the windows stay off the screen")
    NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
    wait(for: [closed], timeout: 5)
    p.saveWindowResignedKey()
    panel.closeUnlessKeyInside()
    XCTAssertEqual(actions, [.close])
    XCTAssertNil(panel.saveWindow)
    XCTAssertFalse(window.isVisible)
  }

  func testPickerResigningKeyWithTheSaveWindowOpenAndKeyOnNeitherClosesBoth() {
    var actions: [PickerAction] = []
    let closed = expectation(description: "one .close")
    closed.assertForOverFulfill = true
    let p = makePresenter()
    let (panel, window) = openSaveWindow(p, filled()) { action in
      actions.append(action)
      closed.fulfill()
    }
    panel.keyProbe = { _ in false }
    XCTAssertFalse(panel.isVisible, "the windows stay off the screen")
    resign(panel)
    XCTAssertTrue(actions.isEmpty, "the check is deferred so key can reach the save window")
    wait(for: [closed], timeout: 5)
    resign(panel)
    XCTAssertEqual(actions, [.close])
    XCTAssertNil(panel.saveWindow)
    XCTAssertFalse(window.isVisible)
  }

  func testSaveGoesThroughOnActionAndSaveFailedShowsTheErrorAndSendsNothing() {
    var actions: [PickerAction] = []
    let p = makePresenter()
    let (panel, window) = openSaveWindow(p, filled()) { actions.append($0) }
    window.keyDown(with: ret)
    XCTAssertEqual(actions, [.saveRule(match: "example.com", directory: "P1")])
    p.saveFailed(.fileBroken(line: 2, column: 5))
    XCTAssertEqual(window.model.error, .fileBroken(line: 2, column: 5))
    XCTAssertEqual(actions.count, 1, "saveFailed sends nothing")
    XCTAssertNotNil(panel.saveWindow)
    XCTAssertFalse(panel.inputDone, "both stay open and the link is still owed a settling action")
    for (outcome, error) in [
      (SaveOutcome.tooLarge, SaveRuleError.tooLarge), (.writeFailed, .writeFailed),
      (.notConfirmed, .notConfirmed),
    ] {
      p.saveFailed(outcome)
      XCTAssertEqual(window.model.error, error)
    }
    // A later save goes out again, and `.close` still settles the picker.
    window.keyDown(with: ret)
    XCTAssertEqual(actions.count, 2)
    panel.handleClickOutside()
    XCTAssertEqual(actions.last, .close)
  }

  func testCloseClosesBothWindows() {
    var actions: [PickerAction] = []
    let p = makePresenter()
    let (panel, window) = openSaveWindow(p, filled()) { actions.append($0) }
    p.close()
    XCTAssertNil(panel.saveWindow)
    XCTAssertFalse(window.isVisible)
    XCTAssertFalse(panel.isVisible)
    XCTAssertTrue(actions.isEmpty, "close() from the coordinator sends nothing")
    p.saveFailed(.writeFailed)
  }

  func testSaveInsideOnActionMayCloseBothWithoutTouchingThemAfter() {
    var closed = false
    let p = makePresenter()
    var window: SaveRulePanel?
    let panel = open(p, filled()) { action in
      if case .saveRule = action {
        p.close()
        closed = true
      }
    }
    _ = panel.performKeyEquivalent(with: cmdS)
    window = panel.saveWindow
    window?.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
    window?.keyDown(with: ret)
    XCTAssertTrue(closed)
    XCTAssertNil(panel.saveWindow)
  }
}
