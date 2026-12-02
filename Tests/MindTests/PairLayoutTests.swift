import Core
import Foundation
import PetPackKit
import Testing

@testable import Mind

private func pairLayoutFixture() throws -> PairPackage {
  let data = Data(
    """
    {"format":"mycats.pair/1","id":"test","characters":["a","b"],"canvas":{"width":200,"height":100},"hubs":{},"clips":[],"masks":[]}
    """.utf8)
  return try JSONDecoder().decode(PairPackage.self, from: data)
}
private func placement(_ facing: String) throws -> PairPlacement {
  try JSONDecoder().decode(
    PairPlacement.self,
    from: Data(
      """
      {"character":"a","foot":{"x":30,"y":80},"pose":"front","facing":"\(facing)"}
      """.utf8))
}
@Test func pairCanvasConvertsCoordinatesAndMirrorsFacing() throws {
  let pair = try pairLayoutFixture()
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 600)
  let normal = try #require(
    PairLayout(
      canvas: pair.canvas, scale: 2, midpoint: WorldPoint(x: 500, y: 300), bounds: bounds,
      mirrored: false))
  let mirrored = try #require(
    PairLayout(
      canvas: pair.canvas, scale: 2, midpoint: WorldPoint(x: 500, y: 300), bounds: bounds,
      mirrored: true))
  let first = try placement("right")
  #expect(normal.position(of: first.foot) == WorldPoint(x: 360, y: 240))
  #expect(mirrored.position(of: first.foot) == WorldPoint(x: 640, y: 240))
  #expect(normal.facing(of: first) == .right)
  #expect(mirrored.facing(of: first) == .left)
  #expect(mirrored.facing(of: try placement("front")) == .front)
}
@Test func pairCanvasFitsInsideBoundsOrFailsExplicitly() throws {
  let pair = try pairLayoutFixture()
  let bounds = WorldRect(minX: 10, minY: 20, maxX: 410, maxY: 220)
  let layout = try #require(
    PairLayout(
      canvas: pair.canvas, scale: 2, midpoint: WorldPoint(x: -300, y: 600), bounds: bounds,
      mirrored: false))
  #expect(layout.origin == WorldPoint(x: 10, y: 20))
  #expect(
    PairLayout(
      canvas: pair.canvas, scale: 2.1, midpoint: WorldPoint(x: 200, y: 100), bounds: bounds,
      mirrored: false) == nil)
}

@Test func sharedPairScaleUsesBothCharacters() throws {
  let values = try JSONDecoder().decode(
    [PairScale].self,
    from: Data(
      """
      [{"character":"a","pairToSingle":1.1},{"character":"b","pairToSingle":0.9}]
      """.utf8))
  #expect(abs((PairLayout.sharedScale(values, displayScales: ["a": 2, "b": 2]) ?? 0) - 2) < 1e-9)
  #expect(PairLayout.sharedScale(values, displayScales: ["a": 2]) == nil)
}

@Test func sleepingAnchorStaysPutOrFailsInsteadOfMovingIt() throws {
  let pair = try pairLayoutFixture()
  let point = try placement("right").foot
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 600)
  let world = WorldPoint(x: 500, y: 300)
  for mirrored in [false, true] {
    let layout = try #require(
      PairLayout(
        canvas: pair.canvas, scale: 2, anchoredAt: world, anchor: point, bounds: bounds,
        mirrored: mirrored))
    #expect(layout.position(of: point) == world)
  }
  #expect(
    PairLayout(
      canvas: pair.canvas, scale: 2, anchoredAt: WorldPoint(x: 1, y: 1), anchor: point,
      bounds: bounds, mirrored: false) == nil)
}

@Test func pairFootMidpointTargetsTheActorsNotCanvasCenter() throws {
  let pair = try pairLayoutFixture()
  let a = try placement("right")
  let b = try JSONDecoder().decode(
    PairPlacement.self,
    from: Data(
      """
      {"character":"b","foot":{"x":130,"y":80},"pose":"front","facing":"left"}
      """.utf8))
  let midpoint = WorldPoint(x: 500, y: 300)
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 600)
  for mirror in [false, true] {
    let layout = try #require(
      PairLayout(
        canvas: pair.canvas, scale: 2, midpoint: midpoint, placements: [a, b], bounds: bounds,
        mirrored: mirror))
    let x = layout.position(of: a.foot)
    let y = layout.position(of: b.foot)
    #expect((x.x + y.x) / 2 == midpoint.x)
    #expect((x.y + y.y) / 2 == midpoint.y)
  }
}
