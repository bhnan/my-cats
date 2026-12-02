import Core
import Foundation

/// Simplifies an ordered convex polygon by repeatedly removing the vertex that
/// loses the smallest area. Coordinates are in screen points, not Box2D metres.
public struct SimplifiedPolygon: Equatable, Sendable {
  public let points: [WorldPoint]
  public let originalArea: Double
  public let simplifiedArea: Double
  public var areaRatio: Double { originalArea > 0 ? simplifiedArea / originalArea : 0 }
  public var shouldWarn: Bool { areaRatio < 0.95 }
}
public enum PolygonSimplifier {
  public static func area(_ points: [WorldPoint]) -> Double {
    guard points.count >= 3 else { return 0 }
    var sum = 0.0
    for i in points.indices {
      let a = points[i]
      let b = points[(i + 1) % points.count]
      sum += a.x * b.y - b.x * a.y
    }
    return abs(sum) / 2
  }
  public static func simplify(_ points: [WorldPoint], maximum: Int = 8) -> SimplifiedPolygon {
    precondition(maximum >= 3)
    var remaining = points
    let original = area(points)
    while remaining.count > maximum {
      var best = 0
      var minimum = Double.infinity
      for i in remaining.indices {
        let a = remaining[(i + remaining.count - 1) % remaining.count]
        let b = remaining[i]
        let c = remaining[(i + 1) % remaining.count]
        let loss = abs((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)) / 2
        if loss < minimum {
          minimum = loss
          best = i
        }
      }
      remaining.remove(at: best)
    }
    return SimplifiedPolygon(
      points: remaining, originalArea: original, simplifiedArea: area(remaining))
  }
}
