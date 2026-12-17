import XCTest
@testable import PickerCore

final class PickerModelTests: XCTestCase {
    let link = Link(urlString: "https://example.com/a?b")!

    func profiles(_ n: Int) -> ProfileCatalog {
        .profiles((1...n).map { Profile(directory: "P\($0)", name: "name\($0)", colorARGB: 0xFF112233, pictureFileName: $0 == 1 ? "pic.png" : nil) })
    }

    func kinds(_ m: PickerModel) -> [PickerRowKind] { m.rows.map(\.kind) }

    func testPicturesAreKeyedByProfileDirectoryNotFileName() {
        let same = ProfileCatalog.profiles([
            Profile(directory: "Default", name: "A", colorARGB: nil, pictureFileName: "Google Profile Picture.png"),
            Profile(directory: "Profile 1", name: "B", colorARGB: nil, pictureFileName: "Google Profile Picture.png"),
        ])
        let m = PickerModel(link: link, profiles: same, notes: [], pictures: ["Profile 1": Data([1])])
        XCTAssertNil(m.rows[0].pictureData)
        XCTAssertEqual(m.rows[1].pictureData, Data([1]))
        var loading = PickerModel(loadingLink: link)
        _ = loading.rowsArrived(profiles: same, notes: [], pictures: ["Default": Data([2])])
        XCTAssertEqual(loading.rows[0].pictureData, Data([2]))
        XCTAssertNil(loading.rows[1].pictureData)
    }

    func testLoadingModelWithoutChromeHasNoIncognitoRow() {
        let m = PickerModel(loadingLink: link, chromeFound: false)
        XCTAssertFalse(m.rows.contains { $0.kind == .incognito })
        XCTAssertEqual(m.rows.last?.kind, .copyLink)
    }

    func testThreeProfiles() {
        let m = PickerModel(link: link, profiles: profiles(3), notes: [])
        XCTAssertEqual(kinds(m), [.profile(directory: "P1"), .profile(directory: "P2"), .profile(directory: "P3"), .incognito, .copyLink, .saveRule])
        XCTAssertEqual(m.rows.map(\.numberHint), [1, 2, 3, nil, nil, nil])
        XCTAssertEqual(m.selectedIndex, 0)
        XCTAssertNil(m.hoveredIndex)
        XCTAssertFalse(m.isLoading)
        XCTAssertEqual(m.header, PickerHeader(symbol: .link, host: "example.com", detail: "/a?b"))
        XCTAssertEqual(m.rows[0].colorARGB, 0xFF112233)
        XCTAssertEqual(m.rows[0].initial, "N")
        XCTAssertEqual(m.rows[0].pictureName, "pic.png")
        XCTAssertNil(m.rows[1].pictureName)
        XCTAssertEqual(m.rows[0].accessibilityKey, .pickerA11yProfileRowNumbered)
        XCTAssertEqual(m.rows[0].accessibilityArguments, [.string("name1"), .int(1)])
        XCTAssertEqual(m.rows[3].labelKey, .pickerRowIncognito)
        XCTAssertEqual(m.rows[4].accessibilityKey, .pickerA11yCopyLinkRow)
    }

    func testTwelveProfiles() {
        let m = PickerModel(link: link, profiles: profiles(12), notes: [])
        XCTAssertEqual(m.rows.count, 15)
        XCTAssertEqual(m.rows.prefix(12).map(\.numberHint), (1...9).map { Optional($0) } + [nil, nil, nil])
        XCTAssertEqual(m.rows[9].accessibilityKey, .pickerA11yProfileRow)
        XCTAssertEqual(m.rows[12].kind, .incognito)
        XCTAssertEqual(m.rows[13].kind, .copyLink)
        XCTAssertEqual(m.rows[14].kind, .saveRule)
    }

    func testUnreadableAndEmpty() {
        for cat in [ProfileCatalog.unreadable, .profiles([])] {
            let m = PickerModel(link: link, profiles: cat, notes: [.profilesUnreadable])
            XCTAssertEqual(kinds(m), [.openInChrome, .incognito, .copyLink])
            XCTAssertEqual(m.selectedIndex, 0)
        }
    }

    func testChromeNotFound() {
        let m = PickerModel(link: link, profiles: profiles(3), notes: [.chromeNotFound])
        XCTAssertEqual(kinds(m), [.copyLink])
        XCTAssertEqual(m.selectedIndex, 0)
        let u = PickerModel(link: link, profiles: .unreadable, notes: [.chromeNotFound, .profilesUnreadable])
        XCTAssertEqual(kinds(u), [.copyLink])
    }

    func testTwoNotesKeptOfThree() {
        let rule = Rule(match: "a.com", profile: "Work", line: 1, column: 1)!
        let m = PickerModel(link: link, profiles: .unreadable,
                            notes: [.profilesUnreadable, .rulesBroken(line: 2, column: 3), .ruleProfileMissing(rule: rule)])
        XCTAssertEqual(m.notes, [PickerNoteView(key: .pickerMessageProfilesUnreadable, arguments: []),
                                 PickerNoteView(key: .pickerMessageRulesBroken, arguments: [.int(2), .int(3)])])
        let r = PickerModel(link: link, profiles: profiles(1), notes: [.ruleProfileAmbiguous(rule: rule)])
        XCTAssertEqual(r.notes, [PickerNoteView(key: .pickerMessageRuleProfileAmbiguous, arguments: [.string("a.com"), .string("Work")])])
    }

    func testHoverKeepsSelection() {
        var m = PickerModel(link: link, profiles: profiles(3), notes: [])
        m.setHovered(2)
        XCTAssertEqual(m.hoveredIndex, 2)
        XCTAssertEqual(m.selectedIndex, 0)
        m.setPressed(1)
        XCTAssertEqual(m.pressedIndex, 1)
        XCTAssertEqual(m.selectedIndex, 0)
        m.setHovered(nil)
        XCTAssertNil(m.hoveredIndex)
        m.setHovered(99)
        XCTAssertNil(m.hoveredIndex)
    }

    func testLoadingState() {
        var m = PickerModel(loadingLink: link, queueCount: 2)
        XCTAssertTrue(m.isLoading)
        XCTAssertEqual(kinds(m), [.placeholder, .placeholder, .placeholder, .incognito, .copyLink])
        XCTAssertEqual(m.selectedIndex, 0)
        XCTAssertEqual(m.queueCount, 2)
        XCTAssertEqual(m.header.host, "example.com")
        XCTAssertEqual(m.rowsArrived(profiles: profiles(2), notes: []), .nothing)
        XCTAssertFalse(m.isLoading)
        XCTAssertEqual(kinds(m), [.profile(directory: "P1"), .profile(directory: "P2"), .incognito, .copyLink, .saveRule])
        XCTAssertEqual(m.selectedIndex, 0)
    }

    func testDeniedState() {
        let m = PickerModel(link: link, profiles: .denied, notes: [.profilesDenied])
        XCTAssertEqual(kinds(m), [.openInChrome, .grantAccess, .incognito, .copyLink])
        XCTAssertEqual(m.notes, [PickerNoteView(key: .pickerMessageProfilesDenied, arguments: [])])
        XCTAssertEqual(m.rows[1].labelKey, .pickerRowGrantAccess)
        XCTAssertEqual(m.rows[1].accessibilityKey, .pickerA11yGrantAccessRow)
        XCTAssertEqual(m.selectedIndex, 0)
        let u = PickerModel(link: link, profiles: .unreadable, notes: [.profilesUnreadable])
        XCTAssertFalse(kinds(u).contains(.grantAccess))
    }

    func testSaveRuleRowAndItsAbsence() {
        let m = PickerModel(link: link, profiles: profiles(2), notes: [])
        XCTAssertEqual(m.rows.last?.kind, .saveRule)
        XCTAssertEqual(m.rows.last?.labelKey, .pickerRowSaveRule)
        XCTAssertEqual(m.rows.last?.shortcutKey, .pickerShortcutSaveRule)
        XCTAssertEqual(m.rows.last?.accessibilityKey, .pickerA11ySaveRuleRow)
        let rule = Rule(match: "a.com", profile: "Work", line: 1, column: 1)!
        let cases: [(String, PickerModel)] = [
            ("broken", PickerModel(link: link, profiles: profiles(2), notes: [.rulesBroken(line: 1, column: 1)])),
            ("missing", PickerModel(link: link, profiles: profiles(2), notes: [.ruleProfileMissing(rule: rule)])),
            ("ambiguous", PickerModel(link: link, profiles: profiles(2), notes: [.ruleProfileAmbiguous(rule: rule)])),
            ("no chrome", PickerModel(link: link, profiles: profiles(2), notes: [.chromeNotFound])),
            ("unreadable", PickerModel(link: link, profiles: .unreadable, notes: [.profilesUnreadable])),
            ("denied", PickerModel(link: link, profiles: .denied, notes: [.profilesDenied])),
            ("empty", PickerModel(link: link, profiles: .profiles([]), notes: [.noProfiles])),
            ("file", PickerModel(link: Link(filePath: "/tmp/a.html"), profiles: profiles(2), notes: [])),
            ("no rule host", PickerModel(link: Link(urlString: "https://bücher.example/")!, profiles: profiles(2), notes: [])),
        ]
        for (name, model) in cases {
            XCTAssertFalse(kinds(model).contains(.saveRule), name)
        }
    }

    func testSaveRuleRowInLoadingStateOnlyWhenRowsArrive() {
        var m = PickerModel(loadingLink: link)
        XCTAssertFalse(kinds(m).contains(.saveRule))
        _ = m.rowsArrived(profiles: profiles(1), notes: [])
        XCTAssertEqual(m.rows.last?.kind, .saveRule)
        var n = PickerModel(loadingLink: link)
        _ = n.rowsArrived(profiles: .denied, notes: [.profilesDenied])
        XCTAssertEqual(kinds(n), [.openInChrome, .grantAccess, .incognito, .copyLink])
    }

    func testFileLinkHeader() {
        let m = PickerModel(link: Link(filePath: "/tmp/dir/page.html"), profiles: profiles(1), notes: [])
        XCTAssertEqual(m.header.symbol, .document)
        XCTAssertEqual(m.header.host, "page.html")
        XCTAssertEqual(m.header.detail, "/tmp/dir")
    }
}
