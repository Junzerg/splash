import AppKit

// SplashMark.svelte without the app icon tile. Keep the small drops visible at 1x.
func statusIcon() -> NSImage {
  let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
    guard let context = NSGraphicsContext.current?.cgContext else { return false }
    context.saveGState()
    defer { context.restoreGState() }
    context.scaleBy(x: 0.32, y: 0.32)
    context.translateBy(x: -4, y: -5)
    context.setFillColor(
      NSColor(srgbRed: 250 / 255, green: 204 / 255, blue: 21 / 255, alpha: 1).cgColor)
    context.move(to: CGPoint(x: 32, y: 8))
    context.addCurve(
      to: CGPoint(x: 48, y: 35), control1: CGPoint(x: 32, y: 8), control2: CGPoint(x: 48, y: 24))
    context.addCurve(
      to: CGPoint(x: 32, y: 52), control1: CGPoint(x: 48, y: 44.5),
      control2: CGPoint(x: 40.8, y: 52))
    context.addCurve(
      to: CGPoint(x: 16, y: 35), control1: CGPoint(x: 23.2, y: 52),
      control2: CGPoint(x: 16, y: 44.5))
    context.addCurve(
      to: CGPoint(x: 32, y: 8), control1: CGPoint(x: 16, y: 24), control2: CGPoint(x: 32, y: 8))
    context.fillPath()
    func drop(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
      context.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
    }
    drop(10, 45, 3.4)
    drop(55, 42, 2.9)
    drop(48, 56, 2.6)
    drop(16, 57, 2.5)
    return true
  }
  image.accessibilityDescription = "Splash Mini"
  return image
}
