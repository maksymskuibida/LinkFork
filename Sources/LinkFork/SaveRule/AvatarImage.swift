import AppKit

/// The avatar of S-1 as an `NSImage`, for menu items, which take images and not SwiftUI views (S-3).
enum AvatarImage {
  static let size: CGFloat = 16
  static let ringWidth: CGFloat = 2

  /// The picture clipped round with its 2 pt colour ring, or the initial on the colour disc
  /// (white or black by contrast; neutral grey with no colour).
  static func make(
    colorARGB: UInt32?, initial: String, picture: NSImage?, size: CGFloat = AvatarImage.size
  ) -> NSImage {
    let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
      let color = NSColor(AvatarView.color(colorARGB))
      if let picture {
        let inner = rect.insetBy(dx: ringWidth, dy: ringWidth)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(ovalIn: inner).addClip()
        picture.draw(in: Self.fill(picture.size, into: inner))
        NSGraphicsContext.restoreGraphicsState()
        color.setStroke()
        let ring = NSBezierPath(ovalIn: rect.insetBy(dx: ringWidth / 2, dy: ringWidth / 2))
        ring.lineWidth = ringWidth
        ring.stroke()
      } else {
        color.setFill()
        NSBezierPath(ovalIn: rect).fill()
        if !initial.isEmpty {
          let ink: NSColor = AvatarView.prefersWhiteText(colorARGB) ? .white : .black
          let text = NSAttributedString(
            string: initial,
            attributes: [
              .font: NSFontManager.shared.convert(
                NSFont.preferredFont(forTextStyle: .caption2), toHaveTrait: .boldFontMask),
              .foregroundColor: ink,
            ])
          let s = text.size()
          text.draw(at: NSPoint(x: rect.midX - s.width / 2, y: rect.midY - s.height / 2))
        }
      }
      return true
    }
    image.isTemplate = false
    return image
  }

  /// The rectangle that scales a picture to fill `target` (scaled to fill, centred).
  private static func fill(_ source: NSSize, into target: NSRect) -> NSRect {
    guard source.width > 0, source.height > 0 else { return target }
    let scale = max(target.width / source.width, target.height / source.height)
    let w = source.width * scale
    let h = source.height * scale
    return NSRect(x: target.midX - w / 2, y: target.midY - h / 2, width: w, height: h)
  }
}
