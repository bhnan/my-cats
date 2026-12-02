import Core
import Foundation
import PetPackKit
import Testing

@testable import RuntimeAdapters

@Test func transparentBorderBallBottomAlignsWithGroundAtEveryTestedAngle() throws {
  var pixels = [UInt8](repeating: 0, count: 10 * 10 * 4)
  for y in 3...6 {
    for x in 3...6 { pixels[(y * 10 + x) * 4 + 3] = 255 }
  }
  let image = RasterImage(width: 10, height: 10, bgra: pixels)
  let geometry = try BallOpaqueGeometry(
    image: image, canvas: .init(width: 10, height: 10), anchor: .init(x: 5, y: 5))
  let ground = WorldPoint(x: 100, y: 200)
  let radius = 4.0
  let unrotated = geometry.bounds(scale: 1, angle: 0)
  #expect(unrotated.minX == -2 && unrotated.maxX == 2 && unrotated.minY == -2)
  let diagonal = geometry.bounds(scale: 1, angle: .pi / 4)
  #expect(abs(diagonal.minY + 2 * sqrt(2)) < 0.000001)
  for angle in [0.0, Double.pi / 4, Double.pi / 2] {
    let visible = geometry.bounds(scale: 1, angle: angle)
    let resting = geometry.placement(
      physicsCenter: .init(x: ground.x, y: ground.y + radius),
      collisionRadius: radius, scale: 1, angle: angle)
    let airborne = geometry.placement(
      physicsCenter: .init(x: ground.x, y: ground.y + radius + 10),
      collisionRadius: radius, scale: 1, angle: angle)
    #expect(abs(resting.point.y + visible.minY - ground.y) < 0.000001)
    #expect(abs(airborne.point.y + visible.minY - ground.y - 10) < 0.000001)
    #expect(abs(resting.shadowWidth - 1.2 * visible.width) < 0.000001)
    #expect(resting.shadowWidth > visible.width)
  }
}

@Test func transparentBallImageIsRejected() {
  let image = RasterImage(width: 10, height: 10, bgra: [UInt8](repeating: 0, count: 400))
  #expect(throws: (any Error).self) {
    try BallOpaqueGeometry(
      image: image, canvas: .init(width: 10, height: 10), anchor: .init(x: 5, y: 5))
  }
}
