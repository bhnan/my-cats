import AppKit
import Foundation

struct Row { let t: Double, x: Double, y: Double, z: Double, speed: Double }
let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let width = 1500
let height = 1250
let image = NSBitmapImageRep(
  bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
  samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
  bitsPerPixel: 0)!
let context = NSGraphicsContext(bitmapImageRep: image)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = context
NSColor.white.setFill()
NSBezierPath(rect: NSRect(x: 0, y: 0, width: width, height: height)).fill()
func label(_ s: String, _ x: Double, _ y: Double, _ size: CGFloat = 15) {
  (s as NSString).draw(
    at: NSPoint(x: x, y: y),
    withAttributes: [.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.black])
}
func plot(_ values: [Double], rect: NSRect, min low: Double, max high: Double, color: NSColor) {
  color.setStroke()
  let path = NSBezierPath()
  path.lineWidth = 1.5
  for (i, v) in values.enumerated() {
    let p = NSPoint(
      x: rect.minX + rect.width * CGFloat(i) / CGFloat(values.count - 1),
      y: rect.minY + rect.height * CGFloat((v - low) / (high - low)))
    if i == 0 { path.move(to: p) } else { path.line(to: p) }
  }
  path.stroke()
}
label("Ground ball: eight 1000 pt/s throws, 60 Hz; first 5 s", 30, 1210, 21)
label("Blue: ground X; red: ground Y; green: height (pt); purple: planar speed (pt/s)", 30, 1185)
for index in 0..<8 {
  let text = try String(
    contentsOf: root.appendingPathComponent("ball_\(index * 45).csv"), encoding: .utf8)
  let rows = text.split(separator: "\n").dropFirst().prefix(300).compactMap { line -> Row? in
    let v = line.split(separator: ",").compactMap { Double($0) }
    guard v.count == 8 else { return nil }
    return Row(t: v[0], x: v[1], y: v[2], z: v[3], speed: hypot(v[5], v[6]))
  }
  let col = index % 2
  let row = index / 2
  let x = Double(80 + col * 740)
  let y = Double(925 - row * 270)
  label("\(index * 45) deg   0–5 s", x, y + 210, 18)
  let r = NSRect(x: x, y: y, width: 600, height: 190)
  NSColor.lightGray.setStroke()
  NSBezierPath(rect: r).stroke()
  plot(rows.map(\.x), rect: r, min: 0, max: 1600, color: .systemBlue)
  plot(rows.map(\.y), rect: r, min: 0, max: 1600, color: .systemRed)
  plot(rows.map(\.z), rect: r, min: 0, max: 100, color: .systemGreen)
  plot(rows.map(\.speed), rect: r, min: 0, max: 1000, color: .systemPurple)
}
context.flushGraphics()
NSGraphicsContext.restoreGraphicsState()
try image.representation(using: .png, properties: [:])!.write(
  to: root.appendingPathComponent("ball-eight-curves.png"))
