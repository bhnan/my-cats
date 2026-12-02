import Core
import Foundation
import PetPackKit
import Stage

/// Alpha >= 0.5 is treated as visible, matching the package hit-mask convention.
/// The extrema of each nonempty row give the exact axis-aligned bounds after
/// rotation without scanning every image pixel on every rendered frame.
struct BallOpaqueGeometry {
  struct Row {
    let left: Double, right: Double, top: Double, bottom: Double
  }
  struct Bounds {
    let minX: Double, maxX: Double, minY: Double
    var width: Double { maxX - minX }
  }
  let rows: [Row]
  let anchor: PackPoint

  init(image: RasterImage, canvas: PackSize, anchor: PackPoint) throws {
    let sx = Double(canvas.width) / Double(image.width)
    let sy = Double(canvas.height) / Double(image.height)
    var found: [Row] = []
    for y in 0..<image.height {
      var left = image.width
      var right = -1
      for x in 0..<image.width where image.bgra[(y * image.width + x) * 4 + 3] >= 128 {
        left = min(left, x)
        right = x
      }
      if right >= left {
        found.append(
          Row(
            left: Double(left) * sx, right: Double(right + 1) * sx,
            top: Double(y) * sy, bottom: Double(y + 1) * sy))
      }
    }
    guard !found.isEmpty else { throw StageDecodeError.message("ball image has no opaque pixels") }
    rows = found
    self.anchor = anchor
  }

  func bounds(scale: Double, angle: Double) -> Bounds {
    let c = cos(angle)
    let s = sin(angle)
    var minX = Double.infinity
    var maxX = -Double.infinity
    var minY = Double.infinity
    for row in rows {
      let left = (row.left - anchor.x) * scale
      let right = (row.right - anchor.x) * scale
      let top = (anchor.y - row.top) * scale
      let bottom = (anchor.y - row.bottom) * scale
      minX = min(minX, min(left * c, right * c) + min(-top * s, -bottom * s))
      maxX = max(maxX, max(left * c, right * c) + max(-top * s, -bottom * s))
      minY = min(minY, min(left * s, right * s) + min(top * c, bottom * c))
    }
    return Bounds(minX: minX, maxX: maxX, minY: minY)
  }

  func placement(
    physicsCenter: WorldPoint, collisionRadius: Double, scale: Double, angle: Double
  ) -> (point: WorldPoint, shadowWidth: Double) {
    let visible = bounds(scale: scale, angle: angle)
    return (
      WorldPoint(x: physicsCenter.x, y: physicsCenter.y - collisionRadius - visible.minY),
      StageGroundDepth.ballShadowWidth(radius: visible.width / 2)
    )
  }
}
