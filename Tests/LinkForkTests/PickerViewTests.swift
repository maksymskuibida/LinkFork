import AppKit
import PickerCore
import SwiftUI
import XCTest

@testable import LinkFork

final class FrameBox { var frames: [Int: CGRect] = [:] }

/// Hosts a `PickerView` for a model in an off-screen window and collects its reported row frames.
@MainActor
final class PickerHost {
  let hosting: NSHostingView<PickerView>
  let window: NSWindow
  private let box = FrameBox()
  var reported: [Int: CGRect] { box.frames }

  /// SwiftUI builds its accessibility tree only once an assistive client is active; this switches that on.
  static func enableAccessibility() {
    let app = NSApplication.shared
    for name in ["AXEnhancedUserInterface", "AXManualAccessibility"] {
      app.accessibilitySetValue(
        true as NSNumber, forAttribute: NSAccessibility.Attribute(rawValue: name))
    }
  }

  init(_ model: PickerModel, maxPanelHeight: CGFloat? = nil) {
    Self.enableAccessibility()
    var view = PickerView(model: model, chromeIcon: nil)
    view.maxPanelHeight = maxPanelHeight
    let box = self.box
    view.onRowFrames = { box.frames = $0 }
    hosting = NSHostingView(rootView: view)
    window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 340, height: 700), styleMask: [.borderless],
      backing: .buffered, defer: false)
    window.contentView = hosting
    // The window is never ordered onto the screen; it only lays out and builds the accessibility tree.
    settle()
  }

  func settle() {
    for _ in 0..<5 {
      RunLoop.current.run(until: Date().addingTimeInterval(0.05))
      hosting.layoutSubtreeIfNeeded()
    }
  }
}

@MainActor
enum PickerFixtures {
  static let link = Link(urlString: "https://example.com/a?b")!

  static func profiles(_ n: Int) -> ProfileCatalog {
    .profiles(
      (1...n).map {
        Profile(
          directory: "P\($0)", name: "name\($0)", colorARGB: $0 == 2 ? nil : 0xFF33_66CC,
          pictureFileName: nil)
      })
  }

  static var rule: Rule { Rule(match: "a.com", profile: "Work", line: 1, column: 1)! }

  static var all: [(String, PickerModel)] {
    var queued = PickerModel(link: link, profiles: profiles(3), notes: [], queueCount: 2)
    queued.setHovered(1)
    return [
      ("three", PickerModel(link: link, profiles: profiles(3), notes: [])),
      ("twelve", PickerModel(link: link, profiles: profiles(12), notes: [])),
      ("loading", PickerModel(loadingLink: link)),
      ("empty", PickerModel(link: link, profiles: .profiles([]), notes: [.noProfiles])),
      ("unreadable", PickerModel(link: link, profiles: .unreadable, notes: [.profilesUnreadable])),
      ("nochrome", PickerModel(link: link, profiles: .unreadable, notes: [.chromeNotFound])),
      ("denied", PickerModel(link: link, profiles: .denied, notes: [.profilesDenied])),
      (
        "twonotes",
        PickerModel(
          link: link, profiles: .unreadable,
          notes: [.profilesUnreadable, .rulesBroken(line: 2, column: 3)])
      ),
      ("queued", queued),
      (
        "file",
        PickerModel(
          link: Link(filePath: "/tmp/a/doc.html"), profiles: profiles(2),
          notes: [.ruleProfileMissing(rule: rule)])
      ),
    ]
  }
}

@MainActor
final class PickerViewTests: XCTestCase {
  private var saved: Bundle!
  override func setUpWithError() throws {
    saved = L10n.bundle
    let path = FileManager.default.currentDirectoryPath + "/Resources"
    L10n.bundle = try XCTUnwrap(Bundle(path: path))
  }
  override func tearDown() { L10n.bundle = saved }

  func testRowFramesAreReportedForEveryRowInEveryState() {
    for (name, model) in PickerFixtures.all {
      let host = PickerHost(model)
      if name == "twelve" {
        // Rows scrolled out of the 10-row list report no frame; the rest and the action rows do.
        XCTAssertTrue(Set(host.reported.keys).isSubset(of: Set(model.rows.indices)), name)
        XCTAssertTrue(
          host.reported.keys.contains(0) && host.reported.keys.contains(12)
            && host.reported.keys.contains(13), name)
        XCTAssertFalse(host.reported.keys.contains(-1), name)
        XCTAssertFalse(host.reported.keys.contains(10) || host.reported.keys.contains(11), name)
      } else {
        XCTAssertEqual(Set(host.reported.keys), Set(model.rows.indices), "state \(name)")
      }
      for (i, f) in host.reported {
        XCTAssertEqual(f.height, 36, accuracy: 0.5, "\(name) row \(i)")
        XCTAssertGreaterThan(f.width, 100, "\(name) row \(i)")
      }
      let ordered = host.reported.sorted { $0.key < $1.key }.map(\.value)
      for (a, b) in zip(ordered, ordered.dropFirst()) {
        XCTAssertLessThan(a.minY, b.minY, "\(name) rows run top to bottom")
      }
    }
  }

  func testFilledRowsAndKeycapsOnFirstNineProfilesOnly() {
    let three = PickerModel(
      link: PickerFixtures.link, profiles: PickerFixtures.profiles(3), notes: [])
    XCTAssertEqual(PickerHost(three).reported.count, 6, "three profiles and the three action rows")
    XCTAssertEqual(three.rows.map(\.numberHint), [1, 2, 3, nil, nil, nil])
    XCTAssertEqual(three.rows.last?.kind, .saveRule)

    let twelve = PickerModel(
      link: PickerFixtures.link, profiles: PickerFixtures.profiles(12), notes: [])
    let host = PickerHost(twelve)
    XCTAssertEqual(host.reported.count, 13, "ten visible profile rows and the three action rows")
    XCTAssertEqual(
      twelve.rows.prefix(12).map(\.numberHint), (1...9).map { Optional($0) } + [nil, nil, nil])
    let ids = Set(PickerAccessibilityTests.identifiers(in: host.hosting))
    for n in 1...9 { XCTAssertTrue(ids.contains("row.\(n - 1).hint.\(n)"), "keycap \(n): \(ids)") }
    for i in 9...11 { XCTAssertTrue(ids.contains("row.\(i)"), "no keycap on row \(i): \(ids)") }
    XCTAssertFalse(
      ids.contains {
        $0.hasPrefix("row.9.hint") || $0.hasPrefix("row.10.hint") || $0.hasPrefix("row.11.hint")
      })
  }

  func testLoadingDrawsPlaceholdersAndActionRows() {
    let m = PickerModel(loadingLink: PickerFixtures.link)
    XCTAssertEqual(
      m.rows.map(\.kind), [.placeholder, .placeholder, .placeholder, .incognito, .copyLink])
    XCTAssertEqual(PickerHost(m).reported.count, 5)
  }

  func testStatesDrawTheirRows() {
    let kinds: [String: [PickerRowKind]] = [
      "unreadable": [.openInChrome, .incognito, .copyLink],
      "empty": [.openInChrome, .incognito, .copyLink],
      "nochrome": [.copyLink],
      "twonotes": [.openInChrome, .incognito, .copyLink],
      "denied": [.openInChrome, .grantAccess, .incognito, .copyLink],
    ]
    for (name, model) in PickerFixtures.all {
      if let want = kinds[name] {
        XCTAssertEqual(model.rows.map(\.kind), want, name)
        XCTAssertEqual(PickerHost(model).reported.count, want.count, name)
      }
    }
    let two = PickerFixtures.all.first { $0.0 == "twonotes" }!.1
    XCTAssertEqual(two.notes.count, 2)
  }

  func testDeniedNoteAndSaveRuleRowAreDrawnWithTheirTextAndHints() {
    let denied = PickerFixtures.all.first { $0.0 == "denied" }!.1
    XCTAssertEqual(denied.notes.map(\.key), [.pickerMessageProfilesDenied])
    XCTAssertEqual(PickerView.symbol(for: .pickerMessageProfilesDenied), "hand.raised")
    XCTAssertEqual(
      PickerView.symbolColor(for: .pickerMessageProfilesDenied),
      Color(nsColor: .systemOrange))
    let deniedIds = PickerAccessibilityTests.identifiers(in: PickerHost(denied).hosting)
    XCTAssertTrue(deniedIds.contains("row.1"), "grant access has no keycap: \(deniedIds)")

    let save = PickerModel(
      link: PickerFixtures.link, profiles: PickerFixtures.profiles(2), notes: [])
    let ids = PickerAccessibilityTests.identifiers(in: PickerHost(save).hosting)
    XCTAssertTrue(ids.contains("row.4.hint.\(L10n.string(.pickerShortcutSaveRule))"), "\(ids)")
    XCTAssertFalse(L10n.string(.pickerShortcutSaveRule).isEmpty)
    XCTAssertFalse(L10n.string(.pickerRowSaveRule).isEmpty)
    XCTAssertFalse(L10n.string(.pickerRowGrantAccess).isEmpty)
  }

  func testTextComesFromTheCatalog() {
    let host = PickerHost(
      PickerModel(
        link: PickerFixtures.link, profiles: .unreadable, notes: [.profilesUnreadable],
        queueCount: 3))
    let ids = PickerAccessibilityTests.identifiers(in: host.hosting)
    XCTAssertTrue(ids.contains("row.1.hint.\(L10n.string(.pickerShortcutIncognito))"), "\(ids)")
    XCTAssertTrue(ids.contains("row.2.hint.\(L10n.string(.pickerShortcutCopyLink))"), "\(ids)")
  }

  func testRowLooks() {
    XCTAssertEqual(RowLook.of(index: 0, selected: 0, hovered: 0, pressed: 0), .selected)
    XCTAssertEqual(RowLook.of(index: 1, selected: 0, hovered: 1, pressed: 1), .pressed)
    XCTAssertEqual(RowLook.of(index: 1, selected: 0, hovered: 1, pressed: nil), .hover)
    XCTAssertEqual(RowLook.of(index: 2, selected: 0, hovered: 1, pressed: nil), .plain)
  }

  func testAvatarContrast() {
    XCTAssertTrue(AvatarView.prefersWhiteText(0xFF00_0000))
    XCTAssertFalse(AvatarView.prefersWhiteText(0xFFFF_FF00))
    XCTAssertTrue(AvatarView.prefersWhiteText(nil))
  }

  func testPanelHeightStaysUnderTheCapWithFewProfilesAndTwoNotes() {
    let model = PickerModel(
      link: PickerFixtures.link, profiles: PickerFixtures.profiles(8),
      notes: [.rulesBroken(line: 2, column: 3), .ruleProfileMissing(rule: PickerFixtures.rule)])
    let uncapped = PickerHost(model)
    let natural = uncapped.hosting.fittingSize.height
    let cap: CGFloat = 480
    XCTAssertGreaterThan(natural, cap)
    let host = PickerHost(model, maxPanelHeight: cap)
    XCTAssertLessThanOrEqual(host.hosting.fittingSize.height, cap)
    XCTAssertLessThan(host.hosting.fittingSize.height, natural)
  }

  func testBackgroundHoldsTheHostingView() {
    let model = PickerModel(
      link: PickerFixtures.link, profiles: PickerFixtures.profiles(1), notes: [])
    let hosting = NSHostingView(rootView: PickerView(model: model, chromeIcon: nil))
    let vib = PickerBackground.make(hosting: hosting, choice: .vibrancy)
    let effect = vib as? NSVisualEffectView
    XCTAssertEqual(effect?.material, .popover)
    XCTAssertEqual(effect?.blendingMode, .behindWindow)
    XCTAssertEqual(effect?.state, .active)
    XCTAssertTrue(hosting.superview === vib)
    if #available(macOS 26, *) {
      let h2 = NSHostingView(rootView: PickerView(model: model, chromeIcon: nil))
      let glass = PickerBackground.make(hosting: h2, choice: .liquidGlass) as? NSGlassEffectView
      XCTAssertNotNil(glass)
      XCTAssertTrue(glass?.contentView === h2)
    }
  }
}
