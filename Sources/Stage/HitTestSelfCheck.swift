import Core
import Foundation

public struct HitTestObservation: Equatable, Sendable {
  public let role: String, facing: Facing, name: String
  public let point: WorldPoint
  public let expected: Bool, actual: Bool
}

/// The same StageSprite.hit entry point used for live mouse capture is exercised.
public enum HitTestSelfCheck {
  public static func run(_ original: StageSprite, sittingHeight: Double) -> [HitTestObservation] {
    let alpha = original.mask.alpha
    guard alpha.count == 64 * 64 else { return [] }
    let foreground = alpha.indices.filter { alpha[$0] != 0 }
    guard !foreground.isEmpty, let transparent = alpha.indices.first(where: { alpha[$0] == 0 })
    else { return [] }
    let centerX = foreground.reduce(0.0) { $0 + Double($1 % 64) } / Double(foreground.count)
    let centerY = foreground.reduce(0.0) { $0 + Double($1 / 64) } / Double(foreground.count)
    let body = foreground.min { a, b in
      let ax = Double(a % 64) - centerX
      let ay = Double(a / 64) - centerY
      let bx = Double(b % 64) - centerX
      let by = Double(b / 64) - centerY
      return ax * ax + ay * ay < bx * bx + by * by
    }!
    let footX = min(63, max(0, Int(original.anchor.x / Double(original.canvas.width) * 64)))
    let footY = min(
      63,
      max(0, Int((original.anchor.y - sittingHeight * 0.5) / Double(original.canvas.height) * 64)))
    let footAbove = footY * 64 + footX
    let edge =
      foreground.first { i in
        let x = i % 64
        let y = i / 64
        return x == 0 || x == 63 || y == 0 || y == 63 || alpha[i - 1] == 0 || alpha[i + 1] == 0
          || alpha[i - 64] == 0 || alpha[i + 64] == 0
      } ?? body
    var observations: [HitTestObservation] = []
    for facing in [Facing.right, .left] {
      let sprite = StageSprite(
        id: original.id, foot: original.foot, facing: facing, canvas: original.canvas,
        anchor: original.anchor, scale: original.scale, frame: original.frame, outgoing: nil,
        blend: 1, mask: original.mask, label: original.label, mirrorAxisX: original.mirrorAxisX)
      let rect = sprite.rect
      func test(_ name: String, _ index: Int) {
        let x = Double(index % 64) + 0.5
        let y = Double(index / 64) + 0.5
        let displayX = facing == .left ? 64 - x : x
        let point = WorldPoint(
          x: rect.minX + rect.width * displayX / 64, y: rect.maxY - rect.height * y / 64)
        observations.append(
          HitTestObservation(
            role: original.id, facing: facing, name: name, point: point,
            expected: alpha[index] != 0, actual: sprite.hit(point)))
      }
      test("foot_above", footAbove)
      test("body_center", body)
      test("edge_opaque", edge)
      test("canvas_transparent", transparent)
      let outside = WorldPoint(x: rect.minX - 1, y: rect.midY)
      observations.append(
        HitTestObservation(
          role: original.id, facing: facing, name: "outside", point: outside, expected: false,
          actual: sprite.hit(outside)))
    }
    return observations
  }
}
