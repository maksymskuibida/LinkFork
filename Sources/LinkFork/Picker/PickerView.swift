import AppKit
import PickerCore
import SwiftUI

/// S-1 drawn from the model's state (D-9). Hover, press and selection come from the panel through the model.
struct PickerView: View {
  let model: PickerModel
  var chromeIcon: NSImage? = PickerView.lookUpChromeIcon()
  /// The panel's cap (70 % of the visible screen height); shrinks the scrolling list.
  var maxPanelHeight: CGFloat? = nil
  var onRowFrames: ([Int: CGRect]) -> Void = { _ in }

  static let rowSpacing: CGFloat = 2
  static let visibleRowLimit = 10
  /// The scrolling list's own frame travels under this key and never reaches the panel.
  static let viewportKey = -1

  static func lookUpChromeIcon() -> NSImage? {
    guard
      let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome")
    else { return nil }
    return NSWorkspace.shared.icon(forFile: url.path)
  }

  private var profileRange: Range<Int> {
    let end =
      model.rows.firstIndex { row in
        switch row.kind {
        case .profile, .placeholder: return false
        default: return true
        }
      } ?? model.rows.count
    return 0..<end
  }

  /// Frames as the panel hit-tests them: a row scrolled out of the list's viewport has none.
  private func visibleFrames(_ all: [Int: CGRect]) -> [Int: CGRect] {
    var frames = all
    guard let viewport = frames.removeValue(forKey: Self.viewportKey) else { return frames }
    for i in profileRange {
      guard let f = frames[i] else { continue }
      let clipped = f.intersection(viewport)
      if clipped.isNull || clipped.height < 1 { frames[i] = nil } else { frames[i] = clipped }
    }
    return frames
  }

  private func row(_ i: Int) -> some View {
    PickerRowView(
      row: model.rows[i], index: i,
      look: .of(
        index: i, selected: model.selectedIndex, hovered: model.hoveredIndex,
        pressed: model.pressedIndex),
      picture: model.rows[i].pictureData.flatMap { NSImage(data: $0) },
      chromeIcon: chromeIcon)
  }

  /// Height of everything but the profile list, measured (header, notes, separators, action rows, padding).
  @State private var chromeHeight: CGFloat = 0

  private var naturalListHeight: CGFloat {
    let unit = PickerRowView.height + Self.rowSpacing
    return CGFloat(profileRange.count) * unit - Self.rowSpacing
  }

  /// The list's own height, or nil while it can show every profile row without scrolling.
  private var scrollHeight: CGFloat? {
    let unit = PickerRowView.height + Self.rowSpacing
    var limit = CGFloat(Self.visibleRowLimit) * unit - Self.rowSpacing
    if let cap = maxPanelHeight, chromeHeight > 0 {
      limit = min(limit, max(2 * unit - Self.rowSpacing, cap - chromeHeight))
    }
    return naturalListHeight > limit ? limit : nil
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      header.measuredChrome()
      if !model.notes.isEmpty { notes.measuredChrome() }
      separator(inset: 0).measuredChrome()
      profiles
      if profileRange.upperBound < model.rows.count {
        if !profileRange.isEmpty { separator(inset: 10).measuredChrome() }
        VStack(spacing: Self.rowSpacing) {
          ForEach(profileRange.upperBound..<model.rows.count, id: \.self) { row($0) }
        }
        .measuredChrome()
      }
    }
    .padding(8)
    .onPreferenceChange(ChromeHeightKey.self) { chromeHeight = $0 + 16 }
    .frame(minWidth: 300, maxWidth: 380)
    .coordinateSpace(name: pickerSpaceName)
    .onPreferenceChange(RowFramesKey.self) { onRowFrames(visibleFrames($0)) }
  }

  @ViewBuilder private var profiles: some View {
    let range = profileRange
    if let height = scrollHeight {
      ScrollViewReader { reader in
        ScrollView(.vertical, showsIndicators: false) {
          VStack(spacing: Self.rowSpacing) {
            ForEach(range, id: \.self) { row($0).id($0) }
          }
        }
        .frame(height: height)
        .background(
          GeometryReader { proxy in
            Color.clear.preference(
              key: RowFramesKey.self,
              value: [Self.viewportKey: proxy.frame(in: .named(pickerSpaceName))])
          }
        )
        .onChange(of: model.selectedIndex) { _, new in
          if range.contains(new) { reader.scrollTo(new) }
        }
      }
    } else if !range.isEmpty {
      VStack(spacing: Self.rowSpacing) {
        ForEach(range, id: \.self) { row($0) }
      }
    }
  }

  // MARK: - Header and notes

  private var header: some View {
    let h = model.header
    return HStack(alignment: .top, spacing: 10) {
      Image(systemName: h.symbol == .link ? "link" : "doc")
        .font(.headline)
        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
        .frame(width: AvatarView.size)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        if !h.host.isEmpty {
          Text(verbatim: h.host)
            .font(.headline)
            .foregroundStyle(Color(nsColor: .labelColor))
            .lineLimit(1)
            .truncationMode(.middle)
        }
        HStack(spacing: 8) {
          if !h.detail.isEmpty {
            Text(verbatim: h.detail)
              .font(.caption)
              .foregroundStyle(Color(nsColor: .secondaryLabelColor))
              .lineLimit(1)
              .truncationMode(.middle)
          }
          Spacer(minLength: 0)
          if model.queueCount > 0, !queueText.isEmpty {
            Text(verbatim: queueText)
              .font(.caption.monospacedDigit())
              .foregroundStyle(Color(nsColor: .tertiaryLabelColor))
              .lineLimit(1)
          }
        }
      }
    }
    .padding(.horizontal, 10)
    .padding(.top, 4)
    .padding(.bottom, 8)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(L10n.string(.pickerA11yHeader, h.host))
  }

  private var queueText: String { L10n.string(.pickerQueueWaiting, model.queueCount) }

  private var notes: some View {
    VStack(spacing: 4) {
      ForEach(Array(model.notes.enumerated()), id: \.offset) { _, note in
        let text = L10n.string(note.key, model: note.arguments)
        if !text.isEmpty {
          HStack(alignment: .top, spacing: 8) {
            Image(systemName: Self.symbol(for: note.key))
              .font(.callout)
              .foregroundStyle(Self.symbolColor(for: note.key))
              .accessibilityHidden(true)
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
        }
      }
    }
    .padding(.bottom, 8)
  }

  static func symbol(for key: L10nKey) -> String {
    switch key {
    case .pickerMessageChromeNotFound, .pickerMessageRulesBroken: return "exclamationmark.triangle"
    case .pickerMessageProfilesUnreadable: return "lock"
    case .pickerMessageProfilesDenied: return "hand.raised"
    default: return "info.circle"
    }
  }

  static func symbolColor(for key: L10nKey) -> Color {
    switch key {
    case .pickerMessageChromeNotFound, .pickerMessageProfilesUnreadable,
      .pickerMessageProfilesDenied:
      return Color(nsColor: .systemOrange)
    case .pickerMessageRulesBroken: return Color(nsColor: .systemYellow)
    default: return Color(nsColor: .secondaryLabelColor)
    }
  }

  private func separator(inset: CGFloat) -> some View {
    Rectangle()
      .fill(Color(nsColor: .separatorColor))
      .frame(height: 0.5)
      .padding(.horizontal, inset)
      .padding(.vertical, 4)
      .accessibilityHidden(true)
  }
}

private struct ChromeHeightKey: PreferenceKey {
  static let defaultValue: CGFloat = 0
  static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value += nextValue() }
}

extension View {
  /// Reports this view's height as part of the panel's fixed (non-list) height.
  fileprivate func measuredChrome() -> some View {
    background(
      GeometryReader { proxy in
        Color.clear.preference(key: ChromeHeightKey.self, value: proxy.size.height)
      })
  }
}
