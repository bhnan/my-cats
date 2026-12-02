import Foundation

public enum MaskGeometry {
  private struct Pixel: Comparable {
    let x: Int
    let y: Int
    static func < (a: Pixel, b: Pixel) -> Bool { a.x == b.x ? a.y < b.y : a.x < b.x }
  }
  /// Convex hull of foreground boundary pixels in canvas coordinates.
  public static func convexHull(_ mask: AlphaMask) throws -> [PackPoint] {
    let w = mask.width
    let h = mask.height
    var points: [Pixel] = []
    for y in 0..<h {
      for x in 0..<w where mask.alpha[y * w + x] >= 128 {
        if x == 0 || x == w - 1 || y == 0 || y == h - 1 || mask.alpha[y * w + x - 1] < 128
          || mask.alpha[y * w + x + 1] < 128 || mask.alpha[(y - 1) * w + x] < 128
          || mask.alpha[(y + 1) * w + x] < 128
        {
          points.append(Pixel(x: x, y: y))
        }
      }
    }
    points.sort()
    guard points.count >= 3 else {
      throw PackValidationError(
        "collision.points", "foreground has fewer than three boundary points")
    }
    func cross(_ o: Pixel, _ a: Pixel, _ b: Pixel) -> Int64 {
      Int64(a.x - o.x) * Int64(b.y - o.y) - Int64(a.y - o.y) * Int64(b.x - o.x)
    }
    func half(_ sequence: [Pixel]) -> [Pixel] {
      var result: [Pixel] = []
      for p in sequence {
        while result.count >= 2 && cross(result[result.count - 2], result[result.count - 1], p) <= 0
        { result.removeLast() }
        result.append(p)
      }
      return result
    }
    var low = half(points)
    var high = half(Array(points.reversed()))
    low.removeLast()
    high.removeLast()
    guard low.count + high.count >= 3 else {
      throw PackValidationError("collision.points", "foreground hull has zero area")
    }
    return (low + high).map { PackPoint(x: Double($0.x) + 0.5, y: Double($0.y) + 0.5) }
  }
  public static func extent(_ mask: AlphaMask) throws -> (width: Int, height: Int) {
    var left = mask.width
    var right = -1
    var top = mask.height
    var bottom = -1
    for i in mask.alpha.indices where mask.alpha[i] >= 128 {
      let x = i % mask.width
      let y = i / mask.width
      left = min(left, x)
      right = max(right, x)
      top = min(top, y)
      bottom = max(bottom, y)
    }
    guard right >= 0 else { throw PackValidationError("mask", "foreground is empty") }
    return (right - left + 1, bottom - top + 1)
  }
  public static func mask(of image: RasterImage) -> AlphaMask {
    var alpha = [UInt8](repeating: 0, count: image.width * image.height)
    for i in alpha.indices { alpha[i] = image.bgra[i * 4 + 3] }
    return AlphaMask(width: image.width, height: image.height, alpha: alpha)
  }
}
