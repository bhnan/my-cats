import Foundation

public enum GripPoint {
  public enum Pose: Sendable { case dangle, held }
  /// Input uses canvas pixels, x right, y down. No synthetic fallback for empty masks.
  public static func find(_ mask: AlphaMask, pose: Pose, sittingHeight: Double) throws -> PackPoint
  {
    var minX = mask.width
    var maxX = -1
    var minY = mask.height
    var maxY = -1
    for i in mask.alpha.indices where mask.alpha[i] >= 128 {
      let x = i % mask.width
      let y = i / mask.width
      minX = min(minX, x)
      maxX = max(maxX, x)
      minY = min(minY, y)
      maxY = max(maxY, y)
    }
    guard maxX >= minX, maxY >= minY else { throw PackValidationError("grip", "empty foreground") }
    switch pose {
    case .dangle:
      // All E poses face right; the head occupies the rightmost 40 percent.
      let headStart = Double(minX) + 0.6 * Double(maxX - minX + 1)
      var highest = mask.height
      var xs: [Int] = []
      for y in minY...maxY {
        for x in minX...maxX where Double(x) >= headStart && mask.alpha[y * mask.width + x] >= 128 {
          if y < highest {
            highest = y
            xs = [x]
          } else if y == highest {
            xs.append(x)
          }
        }
        if highest < mask.height { break }
      }
      guard !xs.isEmpty else { throw PackValidationError("grip", "empty head region") }
      let headX = Double(xs.reduce(0, +)) / Double(xs.count) + 0.5
      let targetX = headX - 0.15 * Double(maxX - minX + 1)
      // Use the nearest occupied column when the desired column is a gap.
      let columns = (minX...maxX).sorted {
        abs(Double($0) + 0.5 - targetX) < abs(Double($1) + 0.5 - targetX)
      }
      for x in columns {
        if let y = (minY...maxY).first(where: { mask.alpha[$0 * mask.width + x] >= 128 }) {
          return PackPoint(x: Double(x) + 0.5, y: Double(y) + 0.5 + 0.03 * sittingHeight)
        }
      }
      throw PackValidationError("grip", "no upper contour")
    case .held:
      var sumX = 0.0
      var sumY = 0.0
      var count = 0.0
      for i in mask.alpha.indices where mask.alpha[i] >= 128 {
        sumX += Double(i % mask.width) + 0.5
        sumY += Double(i / mask.width) + 0.5
        count += 1
      }
      return PackPoint(x: sumX / count, y: sumY / count)
    }
  }
}
