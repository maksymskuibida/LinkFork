import AppKit
import PickerCore
import SwiftUI

/// The looks of a row (S-1).
enum RowLook: Equatable {
  case plain, hover, pressed, selected

  /// Selected wins over pressed, pressed over hover (selected and hovered looks selected).
  static func of(index: Int, selected: Int, hovered: Int?, pressed: Int?) -> RowLook {
    if index == selected { return .selected }
    if index == pressed { return .pressed }
    if index == hovered { return .hover }
    return .plain
  }
}

/// Where each row sits in the panel's coordinate space, for the panel's hit-testing (U-11).
struct RowFramesKey: PreferenceKey {
  static let defaultValue: [Int: CGRect] = [:]
  static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
    value.merge(nextValue()) { $1 }
  }
}

let pickerSpaceName = "picker.space"

struct PickerRowView: View {
  let row: PickerRow
  let index: Int
  let look: RowLook
  let picture: NSImage?
  let chromeIcon: NSImage?

  static let height: CGFloat = 36

  private var selected: Bool { look == .selected }
  private var isPlaceholder: Bool { row.kind == .placeholder }

  private var primary: Color {
    selected ? Color(nsColor: .alternateSelectedControlTextColor) : Color(nsColor: .labelColor)
  }
  private var hint: Color {
    selected
      ? Color(nsColor: .alternateSelectedControlTextColor).opacity(0.92)
      : Color(nsColor: .tertiaryLabelColor)
  }
  private var keycapStroke: Color {
    selected
      ? Color(nsColor: .alternateSelectedControlTextColor).opacity(0.8)
      : Color(nsColor: .separatorColor)
  }
  private var fill: Color {
    if isPlaceholder { return .clear }
    switch look {
    case .plain: return .clear
    case .hover: return Color(nsColor: .quaternarySystemFill)
    case .pressed: return Color(nsColor: .tertiarySystemFill)
    case .selected: return Color(nsColor: .selectedContentBackgroundColor)
    }
  }

  private var label: String {
    switch row.kind {
    case .profile: return row.name ?? ""
    case .placeholder: return ""
    default: return row.labelKey.map { L10n.string($0) } ?? ""
    }
  }

  private var accessibilityText: String {
    guard let key = row.accessibilityKey else { return "" }
    return L10n.string(key, model: row.accessibilityArguments)
  }

  private var hintText: String {
    if let n = row.numberHint { return String(n) }
    if let key = row.shortcutKey { return L10n.string(key) }
    return ""
  }

  var body: some View {
    HStack(spacing: 10) {
      leading
      if !label.isEmpty {
        Text(verbatim: label)
          .font(.body)
          .foregroundStyle(primary)
          .lineLimit(1)
          .truncationMode(.tail)
      } else if isPlaceholder {
        Capsule()
          .fill(Color(nsColor: .quaternarySystemFill))
          .frame(width: 120, height: 10)
      }
      Spacer(minLength: 0)
      if !hintText.isEmpty { keycap(hintText) }
    }
    .padding(.horizontal, 10)
    .frame(height: Self.height)
    .background(
      RoundedRectangle(cornerRadius: 8, style: .continuous).fill(fill)
    )
    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    .background(
      GeometryReader { proxy in
        Color.clear.preference(
          key: RowFramesKey.self,
          value: [index: proxy.frame(in: .named(pickerSpaceName))])
      }
    )
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(accessibilityText)
    .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    .accessibilityHidden(accessibilityText.isEmpty)
    .accessibilityIdentifier(hintText.isEmpty ? "row.\(index)" : "row.\(index).hint.\(hintText)")
    .animation(nil, value: look)
  }

  @ViewBuilder private var leading: some View {
    switch row.kind {
    case .profile:
      AvatarView(colorARGB: row.colorARGB, initial: row.initial ?? "", picture: picture)
    case .placeholder:
      Circle().fill(Color(nsColor: .quaternarySystemFill))
        .frame(width: AvatarView.size, height: AvatarView.size)
    case .openInChrome:
      Group {
        if let chromeIcon {
          Image(nsImage: chromeIcon).resizable().scaledToFit()
        } else {
          Image(systemName: "globe").foregroundStyle(primary)
        }
      }
      .frame(width: AvatarView.size, height: AvatarView.size)
    case .incognito:
      symbolDisc("eye.slash")
    case .copyLink:
      symbolDisc("link")
    case .grantAccess:
      symbolDisc("gearshape")
    case .saveRule:
      symbolDisc("plus.square")
    }
  }

  private func symbolDisc(_ name: String) -> some View {
    Circle()
      .fill(Color(nsColor: .secondarySystemFill))
      .frame(width: AvatarView.size, height: AvatarView.size)
      .overlay(
        Image(systemName: name)
          .font(.caption)
          .foregroundStyle(primary))
  }

  private func keycap(_ text: String) -> some View {
    Text(verbatim: text)
      .font(.caption.monospacedDigit())
      .foregroundStyle(hint)
      .padding(.horizontal, 5)
      .padding(.vertical, 1)
      .overlay(
        RoundedRectangle(cornerRadius: 4, style: .continuous)
          .strokeBorder(keycapStroke, lineWidth: 0.5))
  }
}
