import XCTest

@testable import PickerCore

final class PickerKeysTests: XCTestCase {
  let link = Link(urlString: "https://example.com/")!
  let keyTime: TimeInterval = 100

  func cat(_ n: Int) -> ProfileCatalog {
    .profiles(
      (1...n).map {
        Profile(directory: "P\($0)", name: "n\($0)", colorARGB: nil, pictureFileName: nil)
      })
  }

  func model(_ catalog: ProfileCatalog, notes: [PickerNote] = []) -> PickerModel {
    PickerModel(link: link, profiles: catalog, notes: notes, keyTime: keyTime)
  }

  func press(
    _ key: PickerKey, _ m: inout PickerModel, repeat r: Bool = false, at t: TimeInterval = 101
  ) -> PickerAction {
    PickerKeys.handle(KeyEvent(key: key, isARepeat: r, timestamp: t), model: &m)
  }

  func testNumbers() {
    var m = model(cat(3))
    XCTAssertEqual(press(.digit(2), &m), .chooseProfile(directory: "P2"))
    XCTAssertEqual(press(.digit(7), &m), .nothing)
    XCTAssertEqual(press(.digit(0), &m), .nothing)
    XCTAssertEqual(m.selectedIndex, 0)
  }

  func testTwelveProfilesNumbersAndNavigation() {
    var m = model(cat(12))
    XCTAssertEqual(press(.digit(9), &m), .chooseProfile(directory: "P9"))
    for _ in 0..<9 { _ = press(.down, &m) }
    XCTAssertEqual(m.selectedIndex, 9)
    XCTAssertEqual(press(.returnKey, &m), .chooseProfile(directory: "P10"))
    _ = press(.tab(shift: false), &m)
    _ = press(.tab(shift: false), &m)
    XCTAssertEqual(press(.returnKey, &m), .chooseProfile(directory: "P12"))
  }

  func testDownUpStopAtEnds() {
    var m = model(cat(3))
    for _ in 0..<5 { XCTAssertEqual(press(.down, &m), .nothing) }
    XCTAssertEqual(m.selectedIndex, 5)
    XCTAssertEqual(press(.returnKey, &m), .openSaveRule)
    _ = press(.down, &m)
    XCTAssertEqual(m.selectedIndex, 5)
    _ = press(.tab(shift: false), &m)
    XCTAssertEqual(m.selectedIndex, 5)
    _ = press(.up, &m)
    XCTAssertEqual(m.selectedIndex, 4)
    XCTAssertEqual(press(.returnKey, &m), .copyLink)
    _ = press(.up, &m)
    XCTAssertEqual(press(.returnKey, &m), .incognito)
    _ = press(.tab(shift: true), &m)
    XCTAssertEqual(m.selectedIndex, 2)
    for _ in 0..<5 { _ = press(.up, &m) }
    XCTAssertEqual(m.selectedIndex, 0)
    _ = press(.tab(shift: true), &m)
    XCTAssertEqual(m.selectedIndex, 0)
  }

  func testTabActsAsArrowsFromEveryRow() {
    for start in 0..<6 {
      var a = model(cat(3))
      var b = model(cat(3))
      a.selectedIndex = start
      b.selectedIndex = start
      _ = press(.down, &a)
      _ = press(.tab(shift: false), &b)
      XCTAssertEqual(a.selectedIndex, b.selectedIndex)
      a.selectedIndex = start
      b.selectedIndex = start
      _ = press(.up, &a)
      _ = press(.tab(shift: true), &b)
      XCTAssertEqual(a.selectedIndex, b.selectedIndex)
    }
  }

  func testReturnEscAndClick() {
    var m = model(cat(3))
    XCTAssertEqual(press(.returnKey, &m), .chooseProfile(directory: "P1"))
    XCTAssertEqual(press(.escape, &m), .close)
    XCTAssertEqual(PickerKeys.click(row: 2, model: m), .chooseProfile(directory: "P3"))
    XCTAssertEqual(PickerKeys.click(row: 3, model: m), .incognito)
    XCTAssertEqual(PickerKeys.click(row: 4, model: m), .copyLink)
    XCTAssertEqual(PickerKeys.click(row: 9, model: m), .nothing)
  }

  func testShortcutsFromEachSelectedRow() {
    for start in [0, 3, 4, 5] {
      var m = model(cat(3))
      m.selectedIndex = start
      XCTAssertEqual(press(.commandShiftN, &m), .incognito)
      XCTAssertEqual(press(.commandC, &m), .copyLink)
      XCTAssertEqual(m.selectedIndex, start)
    }
  }

  func testCommandSOnlyWithSaveRuleRowAndNotLoading() {
    var m = model(cat(3))
    XCTAssertEqual(press(.commandS, &m), .openSaveRule)
    XCTAssertEqual(PickerKeys.click(row: 5, model: m), .openSaveRule)
    m.selectedIndex = 5
    XCTAssertEqual(press(.returnKey, &m), .openSaveRule)
    for catalog in [ProfileCatalog.unreadable, .denied, .profiles([])] {
      var n = model(catalog)
      XCTAssertEqual(press(.commandS, &n), .nothing)
    }
    var broken = model(cat(3), notes: [.rulesBroken(line: 1, column: 1)])
    XCTAssertEqual(press(.commandS, &broken), .nothing)
    var noChrome = model(cat(3), notes: [.chromeNotFound])
    XCTAssertEqual(press(.commandS, &noChrome), .nothing)
    var l = loading()
    XCTAssertEqual(press(.commandS, &l), .nothing)
    XCTAssertNil(l.heldKey)
  }

  func testRepeatedAndEarlyCommandS() {
    var m = model(cat(3))
    XCTAssertEqual(press(.commandS, &m, repeat: true), .nothing)
    XCTAssertEqual(press(.commandS, &m, at: 99.9), .nothing)
    XCTAssertEqual(press(.commandS, &m, at: 100.5), .openSaveRule)
  }

  func testGrantAccessRow() {
    var m = model(.denied, notes: [.profilesDenied])
    XCTAssertEqual(press(.returnKey, &m), .openInChrome)
    XCTAssertEqual(PickerKeys.click(row: 1, model: m), .grantAccess)
    XCTAssertEqual(press(.down, &m), .nothing)
    XCTAssertEqual(press(.returnKey, &m), .grantAccess)
    XCTAssertEqual(press(.commandS, &m), .nothing)
  }

  func testUnreadableState() {
    var m = model(.unreadable, notes: [.profilesUnreadable])
    XCTAssertEqual(press(.returnKey, &m), .openInChrome)
    XCTAssertEqual(press(.commandShiftN, &m), .incognito)
    XCTAssertEqual(press(.commandC, &m), .copyLink)
    XCTAssertEqual(press(.digit(1), &m), .nothing)
    XCTAssertEqual(m.selectedIndex, 0)
  }

  func testChromeNotFoundState() {
    var m = model(cat(3), notes: [.chromeNotFound])
    XCTAssertEqual(press(.commandShiftN, &m), .nothing)
    XCTAssertEqual(press(.digit(1), &m), .nothing)
    XCTAssertEqual(press(.commandC, &m), .copyLink)
    XCTAssertEqual(press(.returnKey, &m), .copyLink)
    XCTAssertEqual(press(.down, &m), .nothing)
    XCTAssertEqual(m.selectedIndex, 0)
  }

  // MARK: loading

  func loading() -> PickerModel { PickerModel(loadingLink: link, keyTime: keyTime) }

  func testLoadingActsAtOnce() {
    var m = loading()
    XCTAssertEqual(press(.escape, &m), .close)
    XCTAssertEqual(press(.commandC, &m), .copyLink)
    XCTAssertEqual(press(.commandShiftN, &m), .incognito)
    XCTAssertEqual(press(.down, &m), .nothing)
    XCTAssertEqual(m.selectedIndex, 1)
    XCTAssertEqual(PickerKeys.click(row: 0, model: m), .nothing)
  }

  func testLoadingHoldsNumberAndReturn() {
    var m = loading()
    XCTAssertEqual(press(.digit(2), &m), .nothing)
    XCTAssertEqual(m.heldKey, .digit(2))
    XCTAssertEqual(m.rowsArrived(profiles: cat(3), notes: []), .chooseProfile(directory: "P2"))
    XCTAssertNil(m.heldKey)

    var r = loading()
    XCTAssertEqual(press(.returnKey, &r), .nothing)
    XCTAssertEqual(r.rowsArrived(profiles: cat(3), notes: []), .chooseProfile(directory: "P1"))
  }

  func testLoadingReturnOnRealRowActsAtOnce() {
    var m = loading()
    for _ in 0..<3 { _ = press(.down, &m) }
    XCTAssertEqual(press(.returnKey, &m), .incognito)
    XCTAssertNil(m.heldKey)
    _ = press(.down, &m)
    XCTAssertEqual(press(.returnKey, &m), .copyLink)
    XCTAssertNil(m.heldKey)
  }

  func testHeldReturnKeepsTheSelectedPlaceholder() {
    var m = loading()
    _ = press(.down, &m)
    XCTAssertEqual(press(.returnKey, &m), .nothing)
    XCTAssertEqual(m.rowsArrived(profiles: cat(3), notes: []), .chooseProfile(directory: "P2"))
    var d = loading()
    _ = press(.down, &d)
    _ = press(.down, &d)
    _ = press(.returnKey, &d)
    XCTAssertEqual(d.rowsArrived(profiles: cat(2), notes: []), .nothing)
  }

  func testHeldNumberWithNoRowIsDropped() {
    var m = loading()
    _ = press(.digit(7), &m)
    XCTAssertEqual(m.rowsArrived(profiles: cat(3), notes: []), .nothing)
  }

  func testHeldKeysDroppedWhenReadFails() {
    var m = loading()
    _ = press(.returnKey, &m)
    XCTAssertEqual(m.rowsArrived(profiles: .unreadable, notes: [.profilesUnreadable]), .nothing)
    XCTAssertNil(m.heldKey)
    var d = loading()
    _ = press(.digit(1), &d)
    XCTAssertEqual(d.rowsArrived(profiles: .unreadable, notes: [.profilesUnreadable]), .nothing)
  }

  // MARK: TH-10

  func testRepeatedOneAndReturnFilled() {
    var m = model(cat(3))
    XCTAssertEqual(press(.digit(1), &m, repeat: true), .nothing)
    XCTAssertEqual(press(.returnKey, &m, repeat: true), .nothing)
    XCTAssertNil(m.heldKey)
  }

  func testRepeatedOneAndReturnLoadingHoldNothing() {
    var m = loading()
    XCTAssertEqual(press(.digit(1), &m, repeat: true), .nothing)
    XCTAssertEqual(press(.returnKey, &m, repeat: true), .nothing)
    XCTAssertNil(m.heldKey)
    XCTAssertEqual(m.rowsArrived(profiles: cat(3), notes: []), .nothing)
  }

  func testStampedBeforeKeyTime() {
    var m = model(cat(3))
    XCTAssertEqual(press(.digit(1), &m, at: 99.9), .nothing)
    XCTAssertEqual(press(.escape, &m, at: 99.9), .nothing)
    var l = loading()
    _ = press(.digit(1), &l, at: 99.9)
    XCTAssertNil(l.heldKey)
  }

  func testFreshOneAfterKeyTime() {
    var m = model(cat(3))
    XCTAssertEqual(press(.digit(1), &m, at: 100.5), .chooseProfile(directory: "P1"))
  }

  func testNothingActsBeforePanelIsKey() {
    var m = PickerModel(link: link, profiles: cat(3), notes: [])
    XCTAssertEqual(press(.digit(1), &m, at: 1000), .nothing)
  }
}
