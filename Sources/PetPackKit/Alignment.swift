import Foundation

public struct AlignmentState: Sendable {
  /// Reference-pose pixels -> decoded-frame pixels, scaling about image center.
  public let scale: Double
  public let translateX: Double
  public let translateY: Double
  /// Canonical pose foot in reference-pose pixels.
  public let anchor: PackPoint
}
public struct AlignmentBounds: Equatable, Sendable {
  public var minX: Double
  public var minY: Double
  public var maxX: Double
  public var maxY: Double
  public mutating func include(_ other: AlignmentBounds) {
    minX = min(minX, other.minX)
    minY = min(minY, other.minY)
    maxX = max(maxX, other.maxX)
    maxY = max(maxY, other.maxY)
  }
}
public struct CanvasLayout: Sendable {
  public let width: Int
  public let height: Int
  public let scale: Double
  public let offsetX: Double
  public let offsetY: Double
  public func point(_ p: PackPoint) -> PackPoint {
    PackPoint(x: p.x * scale + offsetX, y: p.y * scale + offsetY)
  }
}
public enum Alignment {
  /// Mean x of the foreground and its lowest row establish the pose foot.
  public static func foot(_ mask: AlphaMask) throws -> PackPoint {
    var sum = 0.0
    var count = 0
    var bottom = -1
    for i in mask.alpha.indices where mask.alpha[i] >= 128 {
      sum += Double(i % mask.width) + 0.5
      count += 1
      bottom = max(bottom, i / mask.width)
    }
    guard count > 0 else { throw PackValidationError("poses.foot", "pose mask is empty") }
    return PackPoint(x: sum / Double(count), y: Double(bottom + 1))
  }
  /// Leap anchor: midpoint of the lowest foreground row, rather than the
  /// full silhouette centroid used by ordinary standing poses.
  public static func lowestRowMidpoint(_ mask: AlphaMask) throws -> PackPoint {
    var bottom = -1
    var left = mask.width
    var right = -1
    for i in mask.alpha.indices where mask.alpha[i] >= 128 {
      let y = i / mask.width
      let x = i % mask.width
      if y > bottom {
        bottom = y
        left = x
        right = x
      } else if y == bottom {
        left = min(left, x)
        right = max(right, x)
      }
    }
    guard bottom >= 0 else { throw PackValidationError("poses.leap.foot", "pose mask is empty") }
    return PackPoint(x: Double(left + right + 1) / 2, y: Double(bottom + 1))
  }
  public static func state(
    first: MaskFitting.Similarity, last: MaskFitting.Similarity, firstFoot: PackPoint,
    lastFoot: PackPoint, index: Int, count: Int
  ) -> AlignmentState {
    let t = count <= 1 ? 0 : Double(index) / Double(count - 1)
    let u = t * t * (3 - 2 * t)
    func lerp(_ a: Double, _ b: Double) -> Double { a + (b - a) * u }
    return AlignmentState(
      scale: lerp(first.scale, last.scale), translateX: lerp(first.translateX, last.translateX),
      translateY: lerp(first.translateY, last.translateY),
      anchor: PackPoint(x: lerp(firstFoot.x, lastFoot.x), y: lerp(firstFoot.y, lastFoot.y)))
  }
  /// Bounds of actual nonzero-alpha content in canonical foot-centered coordinates.
  public static func bounds(mask: AlphaMask, state: AlignmentState) -> AlignmentBounds? {
    guard state.scale > 0 else { return nil }
    var left = mask.width
    var top = mask.height
    var right = -1
    var bottom = -1
    for i in mask.alpha.indices where mask.alpha[i] > 0 {
      let x = i % mask.width
      let y = i / mask.width
      left = min(left, x)
      right = max(right, x)
      top = min(top, y)
      bottom = max(bottom, y)
    }
    guard right >= 0 else { return nil }
    let cx = Double(mask.width) / 2
    let cy = Double(mask.height) / 2
    func xx(_ x: Double) -> Double {
      (x - cx - state.translateX) / state.scale + cx - state.anchor.x
    }
    func yy(_ y: Double) -> Double {
      (y - cy - state.translateY) / state.scale + cy - state.anchor.y
    }
    return AlignmentBounds(
      minX: xx(Double(left)), minY: yy(Double(top)), maxX: xx(Double(right + 1)),
      maxY: yy(Double(bottom + 1)))
  }
  /// Square canvas, preserving aspect with 4% margin on all sides.
  public static func layout(bounds: AlignmentBounds, edge: Int = 640) throws -> CanvasLayout {
    let width = bounds.maxX - bounds.minX
    let height = bounds.maxY - bounds.minY
    guard edge > 0, width > 0, height > 0 else {
      throw PackValidationError("canvas", "invalid content bounds")
    }
    let scale = Double(edge) * 0.92 / max(width, height)
    return CanvasLayout(
      width: edge, height: edge, scale: scale,
      offsetX: (Double(edge) - width * scale) / 2 - bounds.minX * scale,
      offsetY: (Double(edge) - height * scale) / 2 - bounds.minY * scale)
  }
  /// Bilinear sampling of premultiplied BGRA; transparent outside the frame.
  public static func render(_ image: RasterImage, state: AlignmentState, layout: CanvasLayout)
    -> RasterImage
  {
    let width = layout.width
    let height = layout.height
    let cx = Double(image.width) / 2
    let cy = Double(image.height) / 2
    var out = [UInt8](repeating: 0, count: width * height * 4)
    for y in 0..<height {
      let canonicalY = (Double(y) + 0.5 - layout.offsetY) / layout.scale
      let sourceY = cy + (canonicalY + state.anchor.y - cy) * state.scale + state.translateY - 0.5
      let y0 = Int(floor(sourceY))
      let fy = sourceY - Double(y0)
      for x in 0..<width {
        let canonicalX = (Double(x) + 0.5 - layout.offsetX) / layout.scale
        let sourceX = cx + (canonicalX + state.anchor.x - cx) * state.scale + state.translateX - 0.5
        let x0 = Int(floor(sourceX))
        let fx = sourceX - Double(x0)
        let outIndex = (y * width + x) * 4
        for dy in 0...1 {
          for dx in 0...1 {
            let sx = x0 + dx
            let sy = y0 + dy
            guard sx >= 0 && sx < image.width && sy >= 0 && sy < image.height else { continue }
            let weight = (dx == 0 ? 1 - fx : fx) * (dy == 0 ? 1 - fy : fy)
            let src = (sy * image.width + sx) * 4
            for c in 0..<4 {
              let addition = Int((Double(image.bgra[src + c]) * weight).rounded())
              out[outIndex + c] = UInt8(min(255, Int(out[outIndex + c]) + addition))
            }
          }
        }
      }
    }
    return RasterImage(width: width, height: height, bgra: out)
  }
  /// Applies a source-edge fade and keeps premultiplied RGB consistent.
  public static func fadeEdges(image: inout RasterImage, mask: inout AlphaMask) -> AlphaMask.Edges {
    let edges = mask.fadeTouchedEdges()
    for i in mask.alpha.indices {
      let p = i * 4
      let old = Int(image.bgra[p + 3])
      let new = Int(mask.alpha[i])
      if old > 0 {
        for c in 0..<3 { image.bgra[p + c] = UInt8((Int(image.bgra[p + c]) * new + old / 2) / old) }
      }
      image.bgra[p + 3] = UInt8(new)
    }
    return edges
  }
}
