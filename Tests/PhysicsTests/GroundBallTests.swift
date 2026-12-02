import Core
import Foundation
import Testing

@testable import Physics

@Suite(.serialized) struct GroundBallTests {
  private let material = PhysicsMaterial(
    density: 1, restitution: 0.45, friction: 0.6, linearDamping: 0.1, angularDamping: 0.3)
  @Test func draggedBallTransfersBoundsAndReboundsOnDestination() throws {
    let original = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800)
    let next = WorldRect(minX: 1000, minY: 0, maxX: 2000, maxY: 800)
    let ball = try GroundBallWorld(
      bounds: original, center: .init(x: 900, y: 300), radius: 20, material: material)
    try ball.beginDrag()
    try ball.updateBounds(next)
    try ball.drag(to: .init(x: 1500, y: 300))
    #expect(abs((try ball.snapshot()).screen.x - 1500) < 0.1)
    try ball.endDrag(velocity: .init(x: 1500, y: 0))
    for _ in 0..<120 { try ball.advance(elapsed: 1.0 / 60) }
    #expect(next.contains(try ball.snapshot().ground))
    try ball.rehome(in: original)
    #expect(original.contains(try ball.snapshot().ground))
  }
  @Test func heldStationaryBallStopsSimulationAndBox2D() throws {
    let ball = try GroundBallWorld(
      bounds: .init(minX: 0, minY: 0, maxX: 1000, maxY: 1000),
      center: .init(x: 500, y: 500), radius: 20, material: material)
    try ball.beginDrag()
    var logical = 0
    for _ in 0..<60 { logical += try ball.advance(elapsed: 1.0 / 60) }
    #expect(logical == 0)
    #expect(ball.box2DSteps == 0)
  }
  @Test func dragAndThrowHaveSeparateGroundAndHeight() throws {
    let world = try GroundBallWorld(
      bounds: WorldRect(minX: 0, minY: 0, maxX: 2000, maxY: 2000),
      center: WorldPoint(x: 1000, y: 1000), radius: 20, material: material)
    try world.beginDrag()
    try world.drag(to: WorldPoint(x: 1000, y: 1000))
    let held = try world.snapshot()
    #expect(held.height == 40)
    #expect(abs(held.screen.y - 1000) < 0.1)
    try world.endDrag(velocity: WorldPoint(x: 1000, y: 0))
    #expect(try world.snapshot().verticalVelocity == 250)
    for _ in 0..<180 { try world.advance(elapsed: 1.0 / 60) }
    let end = try world.snapshot()
    #expect(end.height == 0)
    #expect(end.verticalVelocity == 0)
    #expect(hypot(end.velocity.x, end.velocity.y) < 10)
    #expect(end.ground.x > 1000)
  }
  @Test func contactPointIsBelowBallAndGapIncreasesWithHeight() throws {
    let ground = WorldPoint(x: 500, y: 400)
    let settled = try GroundBallWorld(
      bounds: .init(minX: 0, minY: 0, maxX: 1000, maxY: 1000),
      center: ground, radius: 32, material: material)
    let flying = try GroundBallWorld(
      bounds: .init(minX: 0, minY: 0, maxX: 1000, maxY: 1000),
      center: ground, radius: 32, material: material, initialHeight: 160)
    let atRest = try settled.snapshot()
    let airborne = try flying.snapshot()
    #expect(atRest.screen.x == ground.x && airborne.screen.x == ground.x)
    #expect(abs(atRest.screen.y - ground.y - 32) < 0.01)
    #expect(abs(airborne.screen.y - ground.y - 32 - 160) < 0.01)
    #expect(airborne.screen.y - ground.y > atRest.screen.y - ground.y)
  }
  @Test func initialDropFallsVerticallyWithoutMovingGroundPoint() throws {
    let world = try GroundBallWorld(
      bounds: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 1000),
      center: WorldPoint(x: 500, y: 20), radius: 20, material: material, initialHeight: 700)
    #expect(abs((try world.snapshot()).screen.y - 740) < 0.01)
    for _ in 0..<300 { try world.advance(elapsed: 1.0 / 60) }
    let ball = try world.snapshot()
    #expect(ball.height == 0)
    #expect(abs(ball.ground.x - 500) < 0.01 && abs(ball.ground.y - 20) < 0.1)
  }
  @Test func airborneBallPassesAboveCatButGroundedBallContacts() throws {
    func trajectory(airborne: Bool) throws -> (Double, Bool) {
      let world = try GroundBallWorld(
        bounds: WorldRect(minX: 0, minY: 0, maxX: 2000, maxY: 1000),
        center: WorldPoint(x: 300, y: 500), radius: 20, material: material)
      try world.addCat(
        id: "cat", foot: WorldPoint(x: 500, y: 500), bodyLength: 100, sittingHeight: 100)
      if airborne {
        try world.beginDrag()
        try world.drag(to: WorldPoint(x: 300, y: 540))
        try world.endDrag(velocity: WorldPoint(x: 1000, y: 0))
      } else {
        try world.applyVelocityChange(WorldPoint(x: 10, y: 0))
      }
      var contact = false
      for _ in 0..<120 {
        try world.advance(elapsed: 1.0 / 60)
        contact = contact || world.touching("cat")
      }
      return (try world.snapshot().ground.x, contact)
    }
    let flight = try trajectory(airborne: true)
    #expect(flight.0 > 550)
    #expect(!flight.1)
    let ground = try trajectory(airborne: false)
    #expect(ground.1)
    #expect(ground.0 < 500)
  }
  @Test func quickBallRollApproachesTargetWithOrWithoutInitialVelocity() throws {
    for initial in [WorldPoint(x: 0, y: 0), WorldPoint(x: 3, y: -1)] {
      let world = try GroundBallWorld(
        bounds: .init(minX: 0, minY: 0, maxX: 2000, maxY: 1000),
        center: .init(x: 800, y: 500), radius: 20, material: material)
      try world.applyVelocityChange(initial)
      let before = try world.snapshot()
      let goal = WorldPoint(x: 500, y: 500)
      try world.applyVelocityChange(
        GroundBallWorld.rollDeltaVelocity(
          from: before.ground, velocity: before.velocity, target: goal))
      for _ in 0..<300 { try world.advance(elapsed: 1.0 / 60) }
      let after = try world.snapshot()
      #expect(hypot(after.ground.x - goal.x, after.ground.y - goal.y) < 20)
      #expect(hypot(after.velocity.x, after.velocity.y) < 10)
    }
  }
  @Test func fixedClockAndEightDirectionsRemainInBounds() throws {
    for i in 0..<8 {
      let world = try GroundBallWorld(
        bounds: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 1000),
        center: WorldPoint(x: 500, y: 500), radius: 20, material: material)
      try world.beginDrag()
      try world.drag(to: WorldPoint(x: 500, y: 540))
      let a = Double(i) * .pi / 4
      try world.endDrag(velocity: WorldPoint(x: cos(a) * 1000, y: sin(a) * 1000))
      for _ in 0..<300 {
        try world.advance(elapsed: 1.0 / 60)
        let p = try world.snapshot().ground
        #expect(p.x >= 19 && p.x <= 981 && p.y >= 19 && p.y <= 981)
      }
    }
  }
}

@Suite struct GroundPawSweepTests {
  @Test func requiresOverlapsAtSameTime() {
    let zero = WorldPoint(x: 0, y: 0)
    let hit = GroundPawSweep.firstContact(
      pawStart: WorldPoint(x: -10, y: 0), pawEnd: WorldPoint(x: 10, y: 0),
      pawHeightStart: 0, pawHeightEnd: 0, ballStart: zero, ballEnd: zero,
      ballHeightStart: 0, ballHeightEnd: 0, horizontalRadius: 1, groundYTolerance: 1,
      heightTolerance: 1)
    #expect(hit != nil)
    let phantom = GroundPawSweep.firstContact(
      pawStart: WorldPoint(x: -10, y: 0), pawEnd: WorldPoint(x: 10, y: 0),
      pawHeightStart: 0, pawHeightEnd: 20, ballStart: zero, ballEnd: zero,
      ballHeightStart: 0, ballHeightEnd: 0, horizontalRadius: 1, groundYTolerance: 1,
      heightTolerance: 1)
    #expect(phantom == nil)
  }
}

@Suite(.serialized) struct GroundBallStrikeTests {
  private let material = PhysicsMaterial(
    density: 1, restitution: 0.45, friction: 0.6, linearDamping: 0.1, angularDamping: 0.3)
  @Test func sameStepSweepAppliesExactlyOneImpulse() throws {
    let ground = try GroundBallWorld(
      bounds: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 1000),
      center: WorldPoint(x: 500, y: 500), radius: 20, material: material)
    try ground.wakeForPawSweep()
    var hitCount = 0
    var impactBefore = 0.0
    var impactAfter = 0.0
    try ground.advance(elapsed: 1.0 / 60) { _, before, after, _ in
      guard
        GroundPawSweep.firstContact(
          pawStart: WorldPoint(x: 400, y: 500), pawEnd: WorldPoint(x: 600, y: 500),
          pawHeightStart: 0, pawHeightEnd: 0, ballStart: before.ground, ballEnd: after.ground,
          ballHeightStart: before.height + before.radius,
          ballHeightEnd: after.height + after.radius,
          horizontalRadius: 35, groundYTolerance: 15, heightTolerance: 35) != nil
      else { return }
      impactBefore = (try? ground.snapshot().velocity.x) ?? -1
      try? ground.applyVelocityChange(WorldPoint(x: 1, y: 0))
      impactAfter = (try? ground.snapshot().velocity.x) ?? -1
      hitCount += 1
    }
    #expect(hitCount == 1)
    #expect(abs((impactAfter - impactBefore) - 100) < 0.01)
  }
}

@Test func separatedGroundSweepDoesNotCreateAnImpulse() {
  let ball = WorldPoint(x: 100, y: 100)
  let hit = GroundPawSweep.firstContact(
    pawStart: WorldPoint(x: 0, y: 130), pawEnd: WorldPoint(x: 200, y: 130),
    pawHeightStart: 10, pawHeightEnd: 10, ballStart: ball, ballEnd: ball,
    ballHeightStart: 10, ballHeightEnd: 10,
    horizontalRadius: 35, groundYTolerance: 15, heightTolerance: 35)
  #expect(hit == nil)
}
