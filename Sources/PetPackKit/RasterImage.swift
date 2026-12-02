import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct RasterImage: Sendable {
  public let width: Int
  public let height: Int
  /// BGRA, premultiplied, top-left row first.
  public var bgra: [UInt8]

  public init(width: Int, height: Int, bgra: [UInt8]) {
    precondition(width > 0 && height > 0 && bgra.count == width * height * 4)
    self.width = width
    self.height = height
    self.bgra = bgra
  }
  public static func readPNG(_ url: URL) throws -> RasterImage {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else { throw PackValidationError(url.lastPathComponent, "cannot read image") }
    let w = image.width
    let h = image.height
    var bytes = [UInt8](repeating: 0, count: w * h * 4)
    let ok = bytes.withUnsafeMutableBytes { buffer -> Bool in
      guard
        let context = CGContext(
          data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
          space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
            | CGBitmapInfo.byteOrder32Little.rawValue)
      else { return false }
      context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
      return true
    }
    guard ok else { throw PackValidationError(url.lastPathComponent, "cannot allocate bitmap") }
    return RasterImage(width: w, height: h, bgra: bytes)
  }
  public func resized(width newWidth: Int, height newHeight: Int) throws -> RasterImage {
    guard newWidth > 0, newHeight > 0 else {
      throw PackValidationError("image.size", "resize dimensions must be positive")
    }
    guard let provider = CGDataProvider(data: Data(bgra) as CFData),
      let image = CGImage(
        width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGBitmapInfo(
          rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue
            | CGBitmapInfo.byteOrder32Little.rawValue), provider: provider, decode: nil,
        shouldInterpolate: false, intent: .defaultIntent)
    else { throw PackValidationError("image", "cannot create resize source") }
    var output = [UInt8](repeating: 0, count: newWidth * newHeight * 4)
    let ok = output.withUnsafeMutableBytes { buffer -> Bool in
      guard
        let context = CGContext(
          data: buffer.baseAddress, width: newWidth, height: newHeight, bitsPerComponent: 8,
          bytesPerRow: newWidth * 4, space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
            | CGBitmapInfo.byteOrder32Little.rawValue)
      else { return false }
      context.interpolationQuality = .high
      context.draw(image, in: CGRect(x: 0, y: 0, width: newWidth, height: newHeight))
      return true
    }
    guard ok else { throw PackValidationError("image", "cannot allocate resized bitmap") }
    return RasterImage(width: newWidth, height: newHeight, bgra: output)
  }
  public func writePNG(_ url: URL) throws {
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let provider = CGDataProvider(data: Data(bgra) as CFData)
    guard let provider,
      let image = CGImage(
        width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGBitmapInfo(
          rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue
            | CGBitmapInfo.byteOrder32Little.rawValue), provider: provider, decode: nil,
        shouldInterpolate: false, intent: .defaultIntent),
      let dest = CGImageDestinationCreateWithURL(
        url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw PackValidationError(url.lastPathComponent, "cannot create PNG") }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else {
      throw PackValidationError(url.lastPathComponent, "cannot write PNG")
    }
  }

  public enum MatteSource: Sendable { case greenScreen, transparent }

  /// Checks the first frame only. Transparent sources preserve their alpha.
  public func detectMatteSource() throws -> MatteSource {
    let bx = max(1, Int(ceil(Double(width) * 0.02)))
    let by = max(1, Int(ceil(Double(height) * 0.02)))
    var edgeAlpha: [UInt8] = []
    for y in 0..<height {
      for x in 0..<width where x < bx || x >= width - bx || y < by || y >= height - by {
        edgeAlpha.append(bgra[(y * width + x) * 4 + 3])
      }
    }
    edgeAlpha.sort()
    if edgeAlpha[edgeAlpha.count / 2] < 128 { return .transparent }
    _ = try GreenScreenBackground.validate(
      width: width, height: height, bytesPerRow: width * 4, bgra: bgra)
    return .greenScreen
  }

  /// Keys green, removes distant specks and despills. Supply the first frame's
  /// source mode for later frames, whose foreground may touch the image edges.
  public mutating func extractForeground(source: MatteSource? = nil) throws -> AlphaMask {
    try extractForegroundWithStats(source: source).mask
  }
  public mutating func extractForegroundWithStats(source: MatteSource? = nil) throws -> (
    mask: AlphaMask, stats: AlphaMask.SpeckStats
  ) {
    let mode = try source ?? detectMatteSource()
    let transparent = mode == .transparent
    var a = [UInt8](repeating: 0, count: width * height)
    for i in a.indices {
      let p = i * 4
      let value =
        transparent
        ? bgra[p + 3] : ChromaKey.alpha(blue: bgra[p], green: bgra[p + 1], red: bgra[p + 2])
      a[i] = value < 13 ? 0 : value
    }
    var mask = AlphaMask(width: width, height: height, alpha: a)
    let stats = mask.removeSpecks()
    a = mask.alpha
    for y in 0..<height {
      for x in 0..<width {
        let i = y * width + x
        let p = i * 4
        let alpha = Int(a[i])
        if transparent {
          if alpha == 0 {
            bgra[p] = 0
            bgra[p + 1] = 0
            bgra[p + 2] = 0
            bgra[p + 3] = 0
          }
          continue
        }
        if alpha == 0 {
          bgra[p] = 0
          bgra[p + 1] = 0
          bgra[p + 2] = 0
          bgra[p + 3] = 0
          continue
        }
        var near = alpha < 255
        if !near {
          for dy in -2...2 {
            for dx in -2...2 where dx * dx + dy * dy <= 4 {
              let xx = x + dx
              let yy = y + dy
              if xx >= 0 && xx < width && yy >= 0 && yy < height && a[yy * width + xx] == 0 {
                near = true
                break
              }
            }
            if near { break }
          }
        }
        let b = Int(bgra[p])
        let r = Int(bgra[p + 2])
        let g = near ? min(Int(bgra[p + 1]), max(r, b)) : Int(bgra[p + 1])
        bgra[p] = UInt8((b * alpha + 127) / 255)
        bgra[p + 1] = UInt8((g * alpha + 127) / 255)
        bgra[p + 2] = UInt8((r * alpha + 127) / 255)
        bgra[p + 3] = UInt8(alpha)
      }
    }
    return (mask, stats)
  }
}
