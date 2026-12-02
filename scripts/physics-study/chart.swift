import AppKit
import Foundation

struct Row { let t: Double, x: Double, y: Double, speed: Double }
let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let panels = [
  ("still", "A. Pointer still"), ("slow", "B. Slow: 50 pt, 0.2 Hz"),
  ("medium", "C. Medium: 300 pt, 0.5 Hz"), ("fast", "D. Fast: 120 pt, 2 Hz"),
  ("fast_stop", "E. Fast for 2 s, then stop"), ("paw_contact", "F. Real paw sweep, impulse at 5 s"),
]
let width = 1500
let height = 2040
let bitmap = NSBitmapImageRep(
  bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
  samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
  bitsPerPixel: 0)!
let context = NSGraphicsContext(bitmapImageRep: bitmap)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = context
NSColor.white.setFill()
NSBezierPath(rect: NSRect(x: 0, y: 0, width: width, height: height)).fill()
func text(
  _ value: String, _ x: Double, _ y: Double, _ size: CGFloat = 16, _ color: NSColor = .black
) {
  (value as NSString).draw(
    at: NSPoint(x: x, y: y),
    withAttributes: [.font: NSFont.systemFont(ofSize: size), .foregroundColor: color])
}
func graph(_ r: NSRect, _ series: [([Double], NSColor)], _ low: Double, _ high: Double) {
  NSColor(calibratedWhite: 0.92, alpha: 1).setStroke()
  for i in 0...4 {
    let y = r.minY + r.height * CGFloat(i) / 4
    let p = NSBezierPath()
    p.move(to: NSPoint(x: r.minX, y: y))
    p.line(to: NSPoint(x: r.maxX, y: y))
    p.lineWidth = 1
    p.stroke()
    text(
      String(format: "%.0f", low + (high - low) * Double(i) / 4), Double(r.minX) - 55,
      Double(y) - 7, 12, .darkGray)
  }
  text("0 s", Double(r.minX), Double(r.minY) - 22, 12, .darkGray)
  text("10 s", Double(r.midX) - 10, Double(r.minY) - 22, 12, .darkGray)
  text("20 s", Double(r.maxX) - 25, Double(r.minY) - 22, 12, .darkGray)
  for (values, color) in series {
    let p = NSBezierPath()
    color.setStroke()
    p.lineWidth = 2
    for (i, v) in values.enumerated() {
      let x = r.minX + r.width * CGFloat(i) / CGFloat(max(1, values.count - 1))
      let y = r.minY + r.height * CGFloat((v - low) / max(1e-9, high - low))
      let point = NSPoint(x: x, y: y)
      if i == 0 { p.move(to: point) } else { p.line(to: point) }
    }
    p.stroke()
  }
}
text("MyCats offline rope simulation — 60 Hz, 16 substeps, real lure geometry", 40, 1996, 23)
text(
  "Paw case uses Box2D sweep and sensor contact. Points (pt); speed = rendered-center finite difference (pt/s).",
  40,
  1968, 15, .darkGray)
for (index, panel) in panels.enumerated() {
  let s = try String(contentsOf: root.appendingPathComponent(panel.0 + ".csv"), encoding: .utf8)
  let rows = s.split(separator: "\n").dropFirst().compactMap { line -> Row? in
    let f = line.split(separator: ",").compactMap { Double($0) }
    guard f.count >= 13 else { return nil }
    return Row(t: f[0], x: f[5], y: f[6], speed: f[12])
  }
  let base = Double(1815 - index * 320)
  text(panel.1, 40, base + 115, 21)
  let x0 = rows[0].x
  let y0 = rows[0].y
  let xx = rows.map { $0.x - x0 }
  let yy = rows.map { $0.y - y0 }
  let lo = min(-1, (xx + yy).min()!)
  let hi = max(1, (xx + yy).max()!)
  let pad = max(1, (hi - lo) * 0.08)
  text("center displacement: X blue / Y red (pt)", 95, base + 86, 14)
  graph(
    NSRect(x: 100, y: base - 110, width: 580, height: 180), [(xx, .systemBlue), (yy, .systemRed)],
    lo - pad, hi + pad)
  text("lure center speed (pt/s)", 845, base + 86, 14)
  graph(
    NSRect(x: 850, y: base - 110, width: 580, height: 180),
    [(rows.map { $0.speed }, .systemPurple)], 0, max(1, (rows.map { $0.speed }.max() ?? 1) * 1.1))
}
context.flushGraphics()
NSGraphicsContext.restoreGraphicsState()
try bitmap.representation(using: .png, properties: [:])!.write(
  to: root.appendingPathComponent("rope-six-curves.png"))
