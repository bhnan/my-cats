import Core
import Foundation
import Testing

@testable import Physics

@Suite(.serialized) struct BallReleaseTests {
  private let bounds = WorldRect(minX: 0, minY: 0, maxX: 1920, maxY: 1080)
  private let material = PhysicsMaterial(
    density: 1, restitution: 0.45, friction: 0.6, linearDamping: 0.1, angularDamping: 0.3)

  @Test func fiftyMenuReleasesAvoidCatsAndSettleAwayFromEdges() throws {
    let cats = [
      BallRelease.Cat(foot: WorldPoint(x: 700, y: 500), bodyLength: 190),
      BallRelease.Cat(foot: WorldPoint(x: 1200, y: 520), bodyLength: 190),
    ]
    var state: UInt64 = 42
    func randomUnit() -> Double {
      state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      return Double(state >> 11) / Double(UInt64(1) << 53)
    }
    var directions = Set<Int>()
    for _ in 0..<50 {
      let release = try BallRelease.makeWorld(
        bounds: bounds, radius: 32, sittingHeight: 160, cats: cats,
        material: material, randomUnit: randomUnit)
      let plan = release.plan
      #expect((384...1536).contains(plan.ground.x))
      #expect((270...810).contains(plan.ground.y))
      #expect(plan.height == 160)
      #expect(hypot(plan.velocity.x, plan.velocity.y) <= 300.000001)
      #expect(plan.ground.y + plan.height + 2 * 32 <= bounds.maxY - 64)
      directions.insert((plan.velocity.x >= 0 ? 1 : 0) + (plan.velocity.y >= 0 ? 2 : 0))
      for (index, cat) in cats.enumerated() {
        #expect(
          abs(plan.ground.x - cat.foot.x) > cat.bodyLength * 0.45 + 32
            || abs(plan.ground.y - cat.foot.y) > cat.bodyLength * 0.12 + 32)
        try release.world.addCat(
          id: "cat\(index)", foot: cat.foot, bodyLength: cat.bodyLength, sittingHeight: 160)
      }
      let initial = try release.world.snapshot()
      #expect(abs(initial.height - 160) < 0.001)
      #expect(hypot(initial.velocity.x, initial.velocity.y) <= 300.01)
      for _ in 0..<600 {
        try release.world.advance(elapsed: 1.0 / 60)
        let frame = try release.world.snapshot()
        #expect(frame.screen.y + frame.radius <= bounds.maxY + 0.01)
      }
      let end = try release.world.snapshot()
      #expect(end.height == 0 && end.verticalVelocity == 0)
      #expect(hypot(end.velocity.x, end.velocity.y) < 5)
      #expect((192...1728).contains(end.ground.x))
      #expect((108...972).contains(end.ground.y))
    }
    #expect(directions.count == 4)
  }

  @Test func blockedCenterFailsRatherThanSpawningOnCat() {
    let cat = BallRelease.Cat(foot: WorldPoint(x: 960, y: 540), bodyLength: 10_000)
    #expect(throws: BallRelease.Error.noClearPosition) {
      try BallRelease.plan(bounds: bounds, radius: 32, sittingHeight: 160, cats: [cat])
    }
  }

  @Test func occupiedRandomSamplesFallBackToClearGridPosition() throws {
    let cat = BallRelease.Cat(foot: WorldPoint(x: 960, y: 540), bodyLength: 190)
    let plan = try BallRelease.plan(
      bounds: bounds, radius: 32, sittingHeight: 160, cats: [cat], randomUnit: { 0.5 })
    #expect(
      abs(plan.ground.x - cat.foot.x) > 190 * 0.45 + 32
        || abs(plan.ground.y - cat.foot.y) > 190 * 0.12 + 32)
  }

  @Test func highestSpawnAndUpwardVelocityStayBelowTopEdge() throws {
    let values = [0.5, 1.0, 0.25, 1.0]
    var index = 0
    let release = try BallRelease.makeWorld(
      bounds: bounds, radius: 32, sittingHeight: 160, cats: [], material: material,
      randomUnit: {
        defer { index += 1 }
        return values[index]
      })
    #expect(release.plan.velocity.y > 0)
    #expect(release.plan.ground.y + release.plan.height + 64 <= bounds.maxY - 64)
    for _ in 0..<600 {
      try release.world.advance(elapsed: 1.0 / 60)
      let frame = try release.world.snapshot()
      #expect(frame.screen.y + frame.radius <= bounds.maxY + 0.01)
    }
  }
}
