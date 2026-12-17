import XCTest

@testable import PickerCore

final class SaveRuleKeysTests: XCTestCase {
  let keyTime: TimeInterval = 100
  let profiles = [
    Profile(directory: "P1", name: "a", colorARGB: nil, pictureFileName: nil),
    Profile(directory: "P2", name: "b", colorARGB: nil, pictureFileName: nil),
  ]

  func model(_ url: String = "https://code.example/team/repo/pulls", picker: String? = "P2")
    -> SaveRuleModel
  {
    SaveRuleModel(
      link: Link(urlString: url)!, profiles: profiles, pickerSelectedDirectory: picker,
      keyTime: keyTime)
  }

  func key(_ k: SaveRuleKey, _ m: SaveRuleModel, repeat r: Bool = false, at t: TimeInterval = 101)
    -> SaveRuleAction
  {
    SaveRuleKeys.map(event: SaveRuleEvent(key: k, isARepeat: r, timestamp: t), model: m)
  }

  func press(_ k: SaveRuleKey, _ m: inout SaveRuleModel) -> SaveRuleAction {
    let a = key(k, m)
    m.apply(a)
    return a
  }

  func testOpenState() {
    let m = model()
    XCTAssertEqual(m.selectedIndex, 0)
    XCTAssertFalse(m.popUpSelected)
    XCTAssertEqual(m.profileDirectory, "P2")
    XCTAssertEqual(model(picker: nil).profileDirectory, "P1")
    XCTAssertEqual(model(picker: "zz").profileDirectory, "P1")
  }

  func testDownAndTabWalkThenStop() {
    var m = model()
    for i in 1...4 {
      XCTAssertEqual(press(i % 2 == 0 ? .tab(shift: false) : .down, &m), .select(i))
    }
    XCTAssertEqual(press(.down, &m), .focusPopUp)
    XCTAssertTrue(m.popUpSelected)
    XCTAssertEqual(press(.down, &m), .nothing)
    XCTAssertEqual(press(.tab(shift: false), &m), .nothing)
  }

  func testUpAndShiftTabWalkBackThenStop() {
    var m = model()
    XCTAssertEqual(press(.up, &m), .nothing)
    XCTAssertEqual(press(.tab(shift: true), &m), .nothing)
    m.apply(.select(2))
    XCTAssertEqual(press(.up, &m), .select(1))
    XCTAssertEqual(press(.tab(shift: true), &m), .select(0))
  }

  func testNumbersSelectAndNeverSave() {
    var m = model()
    XCTAssertEqual(press(.digit(3), &m), .select(2))
    XCTAssertEqual(m.selectedIndex, 2)
    XCTAssertEqual(press(.digit(6), &m), .nothing)
    XCTAssertEqual(press(.digit(0), &m), .nothing)
    m.apply(.focusPopUp)
    XCTAssertEqual(press(.digit(2), &m), .select(1))
    XCTAssertFalse(m.popUpSelected)
  }

  func testReturnSpaceEscape() {
    var m = model()
    XCTAssertEqual(key(.returnKey, m), .save(match: "code.example", directory: "P2"))
    XCTAssertEqual(key(.space, m), .nothing)
    XCTAssertEqual(key(.escape, m), .back)
    m.apply(.focusPopUp)
    XCTAssertEqual(key(.returnKey, m), .openProfileMenu)
    XCTAssertEqual(key(.space, m), .openProfileMenu)
    XCTAssertEqual(key(.escape, m), .back)
  }

  func testGuard() {
    let m = model()
    XCTAssertEqual(key(.returnKey, m, repeat: true), .nothing)
    XCTAssertEqual(key(.returnKey, m, at: 99), .nothing)
    XCTAssertEqual(key(.digit(2), m, repeat: true), .nothing)
    XCTAssertEqual(key(.escape, m, at: 50), .nothing)
  }

  func testJ10WalkThenReturn() {
    var m = model()
    XCTAssertEqual(press(.digit(4), &m), .select(3))
    XCTAssertEqual(m.selectedMatch, "code.example/team/*")
    XCTAssertEqual(press(.tab(shift: false), &m), .select(4))
    XCTAssertEqual(press(.tab(shift: false), &m), .focusPopUp)
    XCTAssertEqual(press(.tab(shift: true), &m), .select(4))
    XCTAssertEqual(press(.tab(shift: true), &m), .select(3))
    XCTAssertEqual(key(.returnKey, m), .save(match: "code.example/team/*", directory: "P2"))
  }

  func testPopUpBackFromPopUpTwice() {
    var m = model()
    m.apply(.select(3))
    m.apply(.select(4))
    m.apply(.focusPopUp)
    XCTAssertEqual(press(.tab(shift: true), &m), .select(4))
    XCTAssertEqual(press(.tab(shift: true), &m), .select(3))
    XCTAssertEqual(key(.returnKey, m), .save(match: "code.example/team/*", directory: "P2"))
  }

  func testClicks() {
    var m = model()
    XCTAssertEqual(SaveRuleKeys.click(option: 2, model: m), .select(2))
    XCTAssertEqual(SaveRuleKeys.click(option: 9, model: m), .nothing)
    XCTAssertEqual(
      SaveRuleKeys.doubleClick(option: 1, model: m),
      .save(match: "code.example/team/repo/pulls", directory: "P2"))
    m.apply(.select(3))
    m.apply(.focusPopUp)
    XCTAssertEqual(
      SaveRuleKeys.clickSave(model: m), .save(match: "code.example/team/*", directory: "P2"))
  }
}
