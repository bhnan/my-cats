import Core
import Foundation
import Testing

@testable import Physics

@Test func convexPolygonKeepsAreaAndBox2DVertexLimit() {
  let vertices = (0..<64).map { i in
    let angle = Double(i) * .pi * 2 / 64
    return WorldPoint(x: 100 * cos(angle), y: 100 * sin(angle))
  }
  let result = PolygonSimplifier.simplify(vertices)
  #expect(result.points.count == 8)
  // This greedy reduction need not produce a regular octagon; it warns below 95%.
  #expect((0.87...0.93).contains(result.areaRatio))
  #expect(result.shouldWarn)
  #expect(PolygonSimplifier.simplify(Array(vertices.prefix(3))).points.count == 3)
}
