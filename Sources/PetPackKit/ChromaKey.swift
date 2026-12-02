import Foundation

/// v3.8 fixed HSV key with a soft edge and sub-0.05 alpha cutoff.
public enum ChromaKey {
  public static func alpha(blue: UInt8, green: UInt8, red: UInt8) -> UInt8 {
    let r = Double(red) / 255
    let g = Double(green) / 255
    let b = Double(blue) / 255
    let maxValue = max(r, g, b)
    let minValue = min(r, g, b)
    let delta = maxValue - minValue
    guard maxValue >= 0.16, delta > 0 else { return 255 }
    let saturation = delta / maxValue
    var hue: Double
    if maxValue == r {
      hue = ((g - b) / delta).truncatingRemainder(dividingBy: 6)
    } else if maxValue == g {
      hue = (b - r) / delta + 2
    } else {
      hue = (r - g) / delta + 4
    }
    hue *= 60
    if hue < 0 { hue += 360 }
    let satOpacity = max(0, min(1, (0.38 - saturation) / (0.38 - 0.24)))
    let hueOpacity: Double
    if hue < 84 || hue > 182 {
      hueOpacity = 1
    } else if hue < 96 {
      hueOpacity = (96 - hue) / 12
    } else if hue <= 170 {
      hueOpacity = 0
    } else {
      hueOpacity = (hue - 170) / 12
    }
    let value = UInt8((max(satOpacity, hueOpacity) * 255).rounded())
    return value < 13 ? 0 : value
  }

}
