import AppKit
import SwiftUI

/// The 24 pt round avatar of a profile row (S-1): the picture in a colour ring, or the initial on the colour disc.
struct AvatarView: View {
  let colorARGB: UInt32?
  let initial: String
  let picture: NSImage?

  static let size: CGFloat = 24

  static func color(_ argb: UInt32?) -> Color {
    guard let argb else { return Color(nsColor: .systemGray) }
    return Color(
      .sRGB, red: Double((argb >> 16) & 0xFF) / 255, green: Double((argb >> 8) & 0xFF) / 255,
      blue: Double(argb & 0xFF) / 255, opacity: 1)
  }

  /// White or black, whichever contrasts more with the disc (WCAG relative luminance).
  static func prefersWhiteText(_ argb: UInt32?) -> Bool {
    guard let argb else { return true }
    func lin(_ v: UInt32) -> Double {
      let c = Double(v) / 255
      return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }
    let l =
      0.2126 * lin((argb >> 16) & 0xFF) + 0.7152 * lin((argb >> 8) & 0xFF) + 0.0722
      * lin(argb & 0xFF)
    let white = 1.05 / (l + 0.05)
    let black = (l + 0.05) / 0.05
    return white >= black
  }

  var body: some View {
    Group {
      if let picture {
        Image(nsImage: picture)
          .resizable()
          .scaledToFill()
          .frame(width: Self.size, height: Self.size)
          .clipShape(Circle())
          .overlay(Circle().strokeBorder(Self.color(colorARGB), lineWidth: 2))
      } else {
        Circle()
          .fill(Self.color(colorARGB))
          .frame(width: Self.size, height: Self.size)
          .overlay {
            if !initial.isEmpty {
              Text(verbatim: initial)
                .font(.caption.bold())
                .foregroundStyle(Self.prefersWhiteText(colorARGB) ? Color.white : Color.black)
            }
          }
      }
    }
    .accessibilityHidden(true)
  }
}
