import Testing

@testable import PetPackKit

@Test func sharedFootMapsToSameCanvasPoint() throws {
  let bounds = AlignmentBounds(minX: -30, minY: -80, maxX: 40, maxY: 10)
  let canvas = try Alignment.layout(bounds: bounds)
  let foot = canvas.point(PackPoint(x: 0, y: 0))
  #expect(foot.x > 0 && foot.x < 640)
  #expect(foot.y > 0 && foot.y < 640)
  #expect(canvas.scale > 0)
}
@Test func footIsCentroidAndBottom() throws {
  var alpha = [UInt8](repeating: 0, count: 100)
  for y in 4..<8 { for x in 2..<6 { alpha[y * 10 + x] = 255 } }
  let foot = try Alignment.foot(AlphaMask(width: 10, height: 10, alpha: alpha))
  #expect(foot.x == 4)
  #expect(foot.y == 8)
}

@Test func convexHullContainsRectangleCorners() throws {
  var pixels = [UInt8](repeating: 0, count: 20 * 20)
  for y in 5..<15 { for x in 3..<17 { pixels[y * 20 + x] = 255 } }
  let mask = AlphaMask(width: 20, height: 20, alpha: pixels)
  let hull = try MaskGeometry.convexHull(mask)
  #expect(hull.count == 4)
  let extent = try MaskGeometry.extent(mask)
  #expect(extent.width == 14 && extent.height == 10)
}
