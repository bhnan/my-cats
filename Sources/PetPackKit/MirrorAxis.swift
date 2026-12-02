import Foundation

public enum MirrorAxis {
  public struct Result: Equatable, Sendable {
    public let x: Double
    public let iou: Double
    public let footAxisIoU: Double
  }
  /// Global horizontal symmetry about a vertical line, in pixel-center coordinates.
  /// Pair sums accumulate the intersection for each half-pixel candidate axis.
  public static func find(mask: AlphaMask, footX: Double) -> Result? {
    let w = mask.width
    let h = mask.height
    guard w > 0, h > 0, mask.alpha.count == w * h else { return nil }
    var overlap = [Int](repeating: 0, count: 2 * w - 1)
    var area = 0
    for y in 0..<h {
      var row: [Int] = []
      for x in 0..<w where mask.alpha[y * w + x] >= 128 {
        row.append(x)
        area += 1
      }
      for x in row { for x2 in row { overlap[x + x2] += 1 } }
    }
    guard area > 0 else { return nil }
    func axis(_ k: Int) -> Double { Double(k + 1) / 2 }
    func iou(_ k: Int) -> Double {
      let n = overlap[k]
      return Double(n) / Double(2 * area - n)
    }
    var best = 0
    for k in 1..<overlap.count {
      if overlap[k] > overlap[best]
        || (overlap[k] == overlap[best] && abs(axis(k) - footX) < abs(axis(best) - footX))
      {
        best = k
      }
    }
    let footIndex = max(0, min(overlap.count - 1, Int((2 * footX - 1).rounded())))
    return Result(x: axis(best), iou: iou(best), footAxisIoU: iou(footIndex))
  }
}
