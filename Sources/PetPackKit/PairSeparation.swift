import Foundation

public enum PairSeparation {
  public struct Split: Sendable {
    public let x: Int
    public let columnForeground: Int
    public let left: AlphaMask
    public let right: AlphaMask
  }
  /// Min-foreground column in the middle 30–70% of the foreground bbox.
  /// Ties choose the candidate nearest the bbox center, then the lower x.
  public static func split(_ mask: AlphaMask) throws -> Split {
    let w = mask.width
    let h = mask.height
    var left = w
    var right = -1
    for i in mask.alpha.indices where mask.alpha[i] >= 128 {
      let x = i % w
      left = min(left, x)
      right = max(right, x)
    }
    guard right > left else {
      throw PackValidationError("pair.entry.foreground", "foreground is empty or too narrow")
    }
    let span = Double(right - left)
    let lo = max(left, Int(ceil(Double(left) + span * 0.30)))
    let hi = min(right, Int(floor(Double(left) + span * 0.70)))
    guard lo <= hi else { throw PackValidationError("pair.entry.split", "no candidate column") }
    let center = Double(left + right) / 2
    var bestX = lo
    var bestCount = h + 1
    for x in lo...hi {
      var count = 0
      for y in 0..<h where mask.alpha[y * w + x] >= 128 { count += 1 }
      if count < bestCount
        || (count == bestCount && abs(Double(x) - center) < abs(Double(bestX) - center))
      {
        bestCount = count
        bestX = x
      }
    }
    guard Double(bestCount) <= Double(h) * 0.15 else {
      throw PackValidationError(
        "pair.entry.split",
        "minimum separating column has \(bestCount)/\(h) foreground pixels; supply placement override"
      )
    }
    var l = [UInt8](repeating: 0, count: w * h)
    var r = l
    for y in 0..<h {
      for x in 0..<w {
        let i = y * w + x
        if x < bestX { l[i] = mask.alpha[i] } else { r[i] = mask.alpha[i] }
      }
    }
    guard l.contains(where: { $0 >= 128 }), r.contains(where: { $0 >= 128 }) else {
      throw PackValidationError("pair.entry.split", "one side is empty; supply placement override")
    }
    return Split(
      x: bestX, columnForeground: bestCount, left: AlphaMask(width: w, height: h, alpha: l),
      right: AlphaMask(width: w, height: h, alpha: r))
  }

  /// Normalized hue/saturation histogram, 36 x 8 bins, alpha >= 0.5.
  public static func histogram(image: RasterImage, mask: AlphaMask) throws -> [Double] {
    guard image.width == mask.width, image.height == mask.height else {
      throw PackValidationError("pair.histogram", "image and mask dimensions differ")
    }
    var bins = [Double](repeating: 0, count: 36 * 8)
    var count = 0.0
    for i in mask.alpha.indices where mask.alpha[i] >= 128 {
      let p = i * 4
      let a = Double(image.bgra[p + 3]) / 255
      guard a > 0 else { continue }
      let r = min(1, Double(image.bgra[p + 2]) / 255 / a)
      let g = min(1, Double(image.bgra[p + 1]) / 255 / a)
      let b = min(1, Double(image.bgra[p]) / 255 / a)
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
      let hi = min(35, Int(hue / 10))
      let si = min(7, Int(saturation * 8))
      bins[hi * 8 + si] += 1
      count += 1
    }
    guard count > 0 else { throw PackValidationError("pair.histogram", "foreground is empty") }
    return bins.map { $0 / count }
  }
  /// Histogram intersection is in [0,1] for normalized histograms.
  public static func similarity(_ a: [Double], _ b: [Double]) -> Double {
    precondition(a.count == b.count)
    return zip(a, b).reduce(0) { $0 + min($1.0, $1.1) }
  }
  public struct Assignment: Equatable, Sendable {
    public let leftID: String
    public let rightID: String
    public let confidence: Double
  }
  /// Reference histograms may include several poses; the best pose per side
  /// and candidate character contributes to the assignment score.
  public static func assign(left: [Double], right: [Double], references: [String: [[Double]]])
    throws -> Assignment
  {
    let ids = references.keys.sorted()
    guard ids.count == 2, ids.allSatisfy({ !(references[$0]?.isEmpty ?? true) }) else {
      throw PackValidationError("pair.characters", "exactly two reference characters required")
    }
    func best(_ h: [Double], _ id: String) -> Double {
      references[id]!.map { similarity(h, $0) }.max()!
    }
    let forward = best(left, ids[0]) + best(right, ids[1])
    let reverse = best(left, ids[1]) + best(right, ids[0])
    let confidence = abs(forward - reverse)
    guard confidence >= 0.1 else {
      throw PackValidationError(
        "pair.identity", "confidence \(confidence) < 0.1; specify identity in overrides")
    }
    return forward >= reverse
      ? Assignment(leftID: ids[0], rightID: ids[1], confidence: confidence)
      : Assignment(leftID: ids[1], rightID: ids[0], confidence: confidence)
  }
}
