import Foundation

public enum BackgroundValidationError: Error, Equatable, CustomStringConvertible {
  case invalidImage
  case notGreen(medianHue: Double, medianSaturation: Double)
  public var description: String {
    switch self {
    case .invalidImage: return "background: invalid image dimensions or BGRA buffer"
    case .notGreen(let hue, let saturation):
      return "background: not green screen (median hue \(hue), saturation \(saturation))"
    }
  }
}

public struct BackgroundStatistics: Equatable, Sendable {
  public let medianHue: Double
  public let medianSaturation: Double
}

public enum GreenScreenBackground {
  /// Tests first-frame outer 2% strip of each edge; corner pixels are sampled once.
  /// BGRA bytes are unpremultiplied source colors.
  public static func validate(width: Int, height: Int, bytesPerRow: Int, bgra: [UInt8]) throws
    -> BackgroundStatistics
  {
    guard width > 0, height > 0, bytesPerRow >= width * 4, bgra.count >= bytesPerRow * height else {
      throw BackgroundValidationError.invalidImage
    }
    let borderX = max(1, Int(ceil(Double(width) * 0.02)))
    let borderY = max(1, Int(ceil(Double(height) * 0.02)))
    var hues: [Double] = []
    var saturations: [Double] = []
    for y in 0..<height {
      for x in 0..<width
      where x < borderX || x >= width - borderX || y < borderY || y >= height - borderY {
        let p = y * bytesPerRow + x * 4
        let r = Double(bgra[p + 2]) / 255
        let g = Double(bgra[p + 1]) / 255
        let b = Double(bgra[p]) / 255
        let high = max(r, g, b)
        let low = min(r, g, b)
        let delta = high - low
        let saturation = high > 0 ? delta / high : 0
        var hue = 0.0
        if delta > 0 {
          if high == r {
            hue = ((g - b) / delta).truncatingRemainder(dividingBy: 6)
          } else if high == g {
            hue = (b - r) / delta + 2
          } else {
            hue = (r - g) / delta + 4
          }
          hue *= 60
          if hue < 0 { hue += 360 }
        }
        hues.append(hue)
        saturations.append(saturation)
      }
    }
    func median(_ values: inout [Double]) -> Double {
      values.sort()
      let n = values.count
      return n % 2 == 0 ? (values[n / 2 - 1] + values[n / 2]) / 2 : values[n / 2]
    }
    let result = BackgroundStatistics(
      medianHue: median(&hues), medianSaturation: median(&saturations))
    guard (90...176).contains(result.medianHue), result.medianSaturation >= 0.31 else {
      throw BackgroundValidationError.notGreen(
        medianHue: result.medianHue, medianSaturation: result.medianSaturation)
    }
    return result
  }
}
