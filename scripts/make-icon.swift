import AppKit
import Foundation

guard CommandLine.arguments.count == 3,
  let data = try? Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])),
  let image = NSBitmapImageRep(data: data),
  image.pixelsWide == 320, image.pixelsHigh == 320
else { fatalError("usage: make-icon.swift <320x320-crop.png> <1024-output.png>") }

// Remove reflected green from the lower face and chest only; preserve eye color.
var pixel = [Int](repeating: 0, count: 4)
for y in 145..<image.pixelsHigh {
  for x in 0..<image.pixelsWide {
    image.getPixel(&pixel, atX: x, y: y)
    pixel[1] = min(pixel[1], (pixel[0] + pixel[2]) / 2 + 3)
    image.setPixel(&pixel, atX: x, y: y)
  }
}
let cat = NSImage(size: NSSize(width: 320, height: 320))
cat.addRepresentation(image)
guard let output = NSBitmapImageRep(
  bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8,
  samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
  bytesPerRow: 0, bitsPerPixel: 0), let context = NSGraphicsContext(bitmapImageRep: output)
else { fatalError("cannot allocate bitmap") }
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = context
context.imageInterpolation = .high
let plate = NSRect(x: 100, y: 100, width: 824, height: 824)
let outline = NSBezierPath(roundedRect: plate, xRadius: 185, yRadius: 185)
NSColor(calibratedRed: 0.89, green: 0.74, blue: 0.64, alpha: 1).setFill()
outline.fill()
outline.addClip()
cat.draw(in: plate, from: .zero, operation: .sourceOver, fraction: 1)
context.flushGraphics()
NSGraphicsContext.restoreGraphicsState()
guard let png = output.representation(using: .png, properties: [:])
else { fatalError("PNG encoding failed") }
try png.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
