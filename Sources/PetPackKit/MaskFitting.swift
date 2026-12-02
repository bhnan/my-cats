import Foundation

public enum MaskFitting {
  /// Maps reference pixels to observed pixels, scaling about the canvas center.
  public struct Similarity: Equatable, Sendable {
    public let scale: Double
    public let translateX: Double
    public let translateY: Double
    public let iou: Double
  }
  private struct Bounds {
    var left: Int, top: Int, right: Int, bottom: Int
    var width: Int { right - left + 1 }
    var height: Int { bottom - top + 1 }
    var centerX: Double { Double(left + right + 1) / 2 }
    var centerY: Double { Double(top + bottom + 1) / 2 }
  }
  private static func bounds(_ m: AlphaMask) -> Bounds? {
    var left = m.width
    var top = m.height
    var right = -1
    var bottom = -1
    for i in m.alpha.indices where m.alpha[i] >= 128 {
      let x = i % m.width
      let y = i / m.width
      left = min(left, x)
      right = max(right, x)
      top = min(top, y)
      bottom = max(bottom, y)
    }
    return right < 0 ? nil : Bounds(left: left, top: top, right: right, bottom: bottom)
  }

  /// IoU after applying a supplied pose-to-frame similarity transform.
  public static func score(
    reference: AlphaMask, observed: AlphaMask, scale: Double, translateX: Double, translateY: Double
  ) -> Double {
    precondition(reference.width == observed.width && reference.height == observed.height)
    guard scale > 0 else { return 0 }
    let w = reference.width
    let h = reference.height
    let cx = Double(w) / 2
    let cy = Double(h) / 2
    var transformed = 0
    var intersection = 0
    let target = observed.alpha.reduce(into: 0) { $0 += $1 >= 128 ? 1 : 0 }
    for y in 0..<h {
      let sy = Int(floor((Double(y) + 0.5 - cy - translateY) / scale + cy))
      guard sy >= 0 && sy < h else { continue }
      for x in 0..<w {
        let sx = Int(floor((Double(x) + 0.5 - cx - translateX) / scale + cx))
        guard sx >= 0 && sx < w && reference.alpha[sy * w + sx] >= 128 else { continue }
        transformed += 1
        if observed.alpha[y * w + x] >= 128 { intersection += 1 }
      }
    }
    let union = transformed + target - intersection
    return union == 0 ? 0 : Double(intersection) / Double(union)
  }

  /// Searches seven 0.01 scale steps around the mean bounding-box ratio;
  /// for each, searches integer offsets +/-2 around aligned bbox centers.
  /// Callers supply masks at the chosen common size (360x360 for Appendix A).
  public static func fit(reference: AlphaMask, observed: AlphaMask) -> Similarity? {
    precondition(reference.width == observed.width && reference.height == observed.height)
    guard let source = bounds(reference), let target = bounds(observed) else { return nil }
    let initial =
      (Double(target.width) / Double(source.width) + Double(target.height) / Double(source.height))
      / 2
    let w = reference.width
    let h = reference.height
    let cx = Double(w) / 2
    let cy = Double(h) / 2
    var best: Similarity?
    let targetCount = observed.alpha.reduce(into: 0) { $0 += $1 >= 128 ? 1 : 0 }
    for step in -3...3 {
      let scale = initial + Double(step) * 0.01
      guard scale > 0 else { continue }
      let baseX = target.centerX - (cx + (source.centerX - cx) * scale)
      let baseY = target.centerY - (cy + (source.centerY - cy) * scale)
      for oy in -2...2 {
        for ox in -2...2 {
          let dx = baseX + Double(ox)
          let dy = baseY + Double(oy)
          var transformedCount = 0
          var intersection = 0
          for y in 0..<h {
            let sy = Int(floor((Double(y) + 0.5 - cy - dy) / scale + cy))
            guard sy >= 0 && sy < h else { continue }
            for x in 0..<w {
              let sx = Int(floor((Double(x) + 0.5 - cx - dx) / scale + cx))
              guard sx >= 0 && sx < w && reference.alpha[sy * w + sx] >= 128 else { continue }
              transformedCount += 1
              if observed.alpha[y * w + x] >= 128 { intersection += 1 }
            }
          }
          let union = transformedCount + targetCount - intersection
          let score = union == 0 ? 0 : Double(intersection) / Double(union)
          if best == nil || score > best!.iou {
            best = Similarity(scale: scale, translateX: dx, translateY: dy, iou: score)
          }
        }
      }
    }
    // The 001/002 source workflow commonly uses exact centered original or
    // 70%-scaled pose images. Bounding-box rounding can place the 0.01 grid
    // between those exact transforms, so evaluate both in addition to the grid.
    for scale in [0.7, 1.0] {
      let overlap = score(
        reference: reference, observed: observed, scale: scale, translateX: 0, translateY: 0)
      if best == nil || overlap > best!.iou {
        best = Similarity(scale: scale, translateX: 0, translateY: 0, iou: overlap)
      }
    }
    return best
  }
}
