import AppKit
import PickerCore
import SwiftUI

/// The save window's one live state, shared by the panel's input and the views.
@MainActor
final class SaveRuleLive: ObservableObject {
  @Published var model: SaveRuleModel
  @Published var hovered: Int?
  @Published var pressed: Int?
  let host: String
  let pictures: [String: Data]
  /// Posts one announcement; the app's default posts `announcementRequested`, tests record.
  var announce: (String, NSAccessibilityPriorityLevel) -> Void
  weak var popUp: NSPopUpButton?
  var openMenu: () -> Void = {}
  var onOption: (Int) -> Void = { _ in }
  var onDoubleClick: (Int) -> Void = { _ in }
  var onSave: () -> Void = {}
  var onCancel: () -> Void = {}
  var onChoose: (String) -> Void = { _ in }
  private var announced: String?

  init(
    model: SaveRuleModel, host: String, pictures: [String: Data],
    announce: @escaping (String, NSAccessibilityPriorityLevel) -> Void
  ) {
    self.model = model
    self.host = host
    self.pictures = pictures
    self.announce = announce
  }

  var errorText: String? { model.error.map(SaveRuleView.text(of:)) }

  /// Shows an outcome in the note and announces its text once per change.
  func showError(_ error: SaveRuleError?) {
    model.error = error
    guard let text = errorText, !text.isEmpty else {
      announced = nil
      return
    }
    if announced != text {
      announced = text
      announce(text, .high)
    }
  }

  /// The default announcement.
  nonisolated static func postAnnouncement(
    _ text: String, _ priority: NSAccessibilityPriorityLevel
  ) {
    MainActor.assumeIsolated {
      NSAccessibility.post(
        element: NSApp as Any, notification: .announcementRequested,
        userInfo: [.announcement: text, .priority: priority.rawValue])
    }
  }
}

/// The looks of an option row (S-1) and the save window's own chosen look (S-3).
enum SaveRowLook: Equatable {
  case plain, hover, pressed, selected, chosen

  /// The chosen look is the selected option while the pop-up holds the selection.
  static func of(index: Int, model: SaveRuleModel, hovered: Int?, pressed: Int?) -> SaveRowLook {
    if index == model.selectedIndex { return model.popUpSelected ? .chosen : .selected }
    if index == pressed { return .pressed }
    if index == hovered { return .hover }
    return .plain
  }

  var fill: NSColor {
    switch self {
    case .plain: return .clear
    case .hover: return .quaternarySystemFill
    case .pressed: return .tertiarySystemFill
    case .selected: return .selectedContentBackgroundColor
    case .chosen: return NSColor.selectedContentBackgroundColor.withAlphaComponent(0.2)
    }
  }

  var showsCheckmark: Bool { self == .chosen }

  /// The keycap digit: primary label colour on the chosen tint, never the accent.
  var keycapDigit: NSColor {
    switch self {
    case .selected: return NSColor.alternateSelectedControlTextColor.withAlphaComponent(0.92)
    case .chosen: return .labelColor
    default: return .tertiaryLabelColor
    }
  }

  var keycapStroke: NSColor {
    switch self {
    case .selected: return NSColor.alternateSelectedControlTextColor.withAlphaComponent(0.8)
    case .chosen: return .labelColor
    default: return .separatorColor
    }
  }

  var pattern: NSColor { self == .selected ? .alternateSelectedControlTextColor : .labelColor }
  var scope: NSColor {
    self == .selected ? .alternateSelectedControlTextColor : .secondaryLabelColor
  }
}

/// The contrast of a colour on the chosen look's tint, for the S-3 floor.
enum ChosenLook {
  /// WCAG contrast of `foreground` on the accent at 20 % over the window background, both resolved in `appearance`.
  static func contrast(foreground: NSColor, accent: NSColor, appearance: NSAppearance) -> Double {
    var ratio = 1.0
    appearance.performAsCurrentDrawingAppearance {
      let background = rgb(.windowBackgroundColor)
      let tint = over(rgb(accent), alpha: 0.2, on: background)
      let fg = rgb(foreground)
      let shown = over(fg, alpha: fg.a, on: tint)
      let l1 = luminance(shown)
      let l2 = luminance(tint)
      ratio = (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }
    return ratio
  }

  private struct RGB { var r, g, b, a: Double }

  private static func rgb(_ color: NSColor) -> RGB {
    let c = color.usingColorSpace(.sRGB) ?? color
    return RGB(
      r: Double(c.redComponent), g: Double(c.greenComponent), b: Double(c.blueComponent),
      a: Double(c.alphaComponent))
  }

  private static func over(_ top: RGB, alpha: Double, on base: RGB) -> RGB {
    RGB(
      r: top.r * alpha + base.r * (1 - alpha), g: top.g * alpha + base.g * (1 - alpha),
      b: top.b * alpha + base.b * (1 - alpha), a: 1)
  }

  private static func luminance(_ c: RGB) -> Double {
    func lin(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
    return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b)
  }
}

/// S-3 drawn from the live state (C-19).
struct SaveRuleView: View {
  @ObservedObject var live: SaveRuleLive

  static let rowHeight: CGFloat = 44

  static func text(of error: SaveRuleError) -> String {
    switch error {
    case .fileBroken(let line, let column): return L10n.string(.saveErrorFileBroken, line, column)
    case .writeFailed: return L10n.string(.saveErrorWriteFailed)
    case .tooLarge: return L10n.string(.saveErrorTooLarge)
    case .notConfirmed: return L10n.string(.saveErrorNotConfirmed)
    }
  }

  static func scopeText(_ scope: RuleScope) -> String {
    switch scope {
    case .exactPath: return L10n.string(.saveScopeExactPath)
    case .pathPrefix(let prefix): return L10n.string(.saveScopePathPrefix, prefix)
    case .host(let host): return L10n.string(.saveScopeHost, host)
    case .subdomains(let domain): return L10n.string(.saveScopeSubdomains, domain)
    }
  }

  static func optionLabel(number: Int, option: RuleOption) -> String {
    L10n.string(.saveA11yOption, number, option.pattern, scopeText(option.scope))
  }

  private var profileName: String {
    live.model.profiles.first { $0.directory == live.model.profileDirectory }?.name ?? ""
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      header
      Text(verbatim: L10n.string(.saveSectionMatch))
        .font(.caption)
        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
      VStack(spacing: 2) {
        ForEach(Array(live.model.options.enumerated()), id: \.offset) { index, option in
          optionRow(index: index, option: option)
        }
      }
      Divider()
      profileLine
      if let text = live.errorText { note(text) }
      buttons
    }
    .padding(12)
    .frame(minWidth: 360, maxWidth: 460, alignment: .leading)
  }

  private var header: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(verbatim: L10n.string(.saveTitle))
        .font(.headline)
        .foregroundStyle(Color(nsColor: .labelColor))
      Text(verbatim: live.host)
        .font(.caption)
        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
        .lineLimit(1)
        .truncationMode(.middle)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(L10n.string(.saveA11yTitle, live.host))
    .accessibilityIdentifier("save.title")
  }

  private func optionRow(index: Int, option: RuleOption) -> some View {
    let look = SaveRowLook.of(
      index: index, model: live.model, hovered: live.hovered, pressed: live.pressed)
    return HStack(spacing: 8) {
      VStack(alignment: .leading, spacing: 0) {
        Text(verbatim: option.pattern)
          .font(.body.monospaced())
          .foregroundStyle(Color(nsColor: look.pattern))
          .lineLimit(1)
          .truncationMode(.middle)
        Text(verbatim: Self.scopeText(option.scope))
          .font(.caption)
          .foregroundStyle(Color(nsColor: look.scope))
          .lineLimit(1)
          .truncationMode(.middle)
      }
      Spacer(minLength: 0)
      if look.showsCheckmark {
        Image(systemName: "checkmark")
          .font(.caption.weight(.semibold))
          .foregroundStyle(Color(nsColor: .labelColor))
          .accessibilityHidden(true)
      }
      if index < 9 { keycap(String(index + 1), look: look) }
    }
    .padding(.horizontal, 10)
    .frame(height: Self.rowHeight)
    .background(
      RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: look.fill))
    )
    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    .onHover { inside in
      if inside { live.hovered = index } else if live.hovered == index { live.hovered = nil }
    }
    .onTapGesture(count: 2) { live.onDoubleClick(index) }
    .onTapGesture { live.onOption(index) }
    .simultaneousGesture(
      DragGesture(minimumDistance: 0)
        .onChanged { _ in if live.pressed != index { live.pressed = index } }
        .onEnded { _ in live.pressed = nil }
    )
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Self.optionLabel(number: index + 1, option: option))
    .accessibilityAddTraits(
      index == live.model.selectedIndex ? [.isButton, .isSelected] : .isButton
    )
    .accessibilityIdentifier("save.option.\(index)")
    .animation(nil, value: look)
  }

  private func keycap(_ text: String, look: SaveRowLook) -> some View {
    Text(verbatim: text)
      .font(.caption.monospacedDigit())
      .foregroundStyle(Color(nsColor: look.keycapDigit))
      .padding(.horizontal, 5)
      .padding(.vertical, 1)
      .overlay(
        RoundedRectangle(cornerRadius: 4, style: .continuous)
          .strokeBorder(Color(nsColor: look.keycapStroke), lineWidth: 0.5))
  }

  private var profileLine: some View {
    HStack {
      Text(verbatim: L10n.string(.saveProfileLabel))
        .font(.body)
        .foregroundStyle(Color(nsColor: .labelColor))
      Spacer(minLength: 8)
      ProfilePopUp(
        profiles: live.model.profiles, pictures: live.pictures,
        chosenDirectory: live.model.profileDirectory, focused: live.model.popUpSelected,
        label: L10n.string(.saveA11yProfile, profileName),
        onChoose: { live.onChoose($0) },
        register: { live.popUp = $0 })
    }
  }

  private func note(_ text: String) -> some View {
    HStack(alignment: .top, spacing: 8) {
      Image(systemName: "exclamationmark.triangle.fill")
        .foregroundStyle(Color(nsColor: .systemYellow))
        .accessibilityHidden(true)
        .accessibilityIdentifier("save.warning")
      Text(verbatim: text)
        .font(.callout)
        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
    }
    .padding(8)
    .background(
      RoundedRectangle(cornerRadius: 8, style: .continuous)
        .fill(Color(nsColor: .quaternarySystemFill))
    )
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("save.note")
  }

  private var buttons: some View {
    HStack(spacing: 8) {
      Spacer(minLength: 0)
      Button(action: { live.onCancel() }) {
        Text(verbatim: L10n.string(.saveButtonCancel)).font(.body)
      }
      .accessibilityLabel(L10n.string(.saveButtonCancel))
      .accessibilityIdentifier("save.cancel")
      Button(action: { live.onSave() }) {
        Text(verbatim: L10n.string(.saveButtonSave)).font(.body)
      }
      .buttonStyle(.borderedProminent)
      .accessibilityLabel(L10n.string(.saveButtonSave))
      .accessibilityIdentifier("save.save")
    }
  }
}
