import Core
import Foundation
import Testing

@testable import Physics

private let ball = PhysicsMaterial(
  density: 1, restitution: 0.45, friction: 0.6, linearDamping: 0.1, angularDamping: 0.3,
  rollingResistance: 0.02)

// Box2D's process-global world pool is not safe to create/destroy concurrently.
@Suite(.serialized) struct PhysicsWorldTests {
  @Test func ballFallsBouncesAndSleepsThenStopsWorld() throws {
    let world = PhysicsWorld(bounds: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800))
    try world.addBall(id: "ball", center: WorldPoint(x: 500, y: 200), radius: 20, material: ball)
    var previous = 0.0
    var bounced = false
    var touched = false
    for _ in 0..<1800 {
      world.advance(elapsed: 1.0 / 60)
      let state = try world.snapshot("ball")
      if previous < -10 && state.velocity.y > 10 { bounced = true }
      previous = state.velocity.y
      touched =
        touched
        || world.contacts.contains { Set([$0.first, $0.second]) == Set(["ball", "boundary"]) }
    }
    let state = try world.snapshot("ball")
    #expect(bounced)
    #expect(touched)
    #expect(abs(state.position.y - 20) < 1)
    #expect(!state.awake)
    #expect(world.advance(elapsed: 1) == 0)
  }

  @Test func resizedScreenMovesWallsWithoutResettingBall() throws {
    let world = PhysicsWorld(bounds: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800))
    try world.addBall(id: "ball", center: WorldPoint(x: 400, y: 400), radius: 20, material: ball)
    let smaller = WorldRect(minX: 0, minY: 100, maxX: 800, maxY: 700)
    try world.updateBounds(smaller)
    #expect(world.bounds == smaller)
    for _ in 0..<900 { world.advance(elapsed: 1.0 / 60) }
    #expect(abs((try world.snapshot("ball")).position.y - 120) < 1)
  }

  @Test func screenChangeWakesBallRestingOnOldFloor() throws {
    let world = PhysicsWorld(bounds: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800))
    try world.addBall(id: "ball", center: WorldPoint(x: 400, y: 200), radius: 20, material: ball)
    for _ in 0..<1800 { world.advance(elapsed: 1.0 / 60) }
    #expect(!(try world.snapshot("ball")).awake)
    try world.updateBounds(WorldRect(minX: 0, minY: -100, maxX: 1000, maxY: 800))
    for _ in 0..<900 { world.advance(elapsed: 1.0 / 60) }
    #expect(abs((try world.snapshot("ball")).position.y - (-80)) < 1)
  }

  @Test func draggingDisablesCollisionsAndReleaseRestoresVelocity() throws {
    let world = PhysicsWorld(bounds: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800))
    try world.addBall(id: "ball", center: WorldPoint(x: 500, y: 200), radius: 20, material: ball)
    try world.beginDrag("ball")
    try world.drag("ball", to: WorldPoint(x: 100, y: 100))
    #expect(abs((try world.snapshot("ball")).position.x - 100) < 0.01)
    try world.endDrag("ball", velocity: WorldPoint(x: 150, y: 100))
    let state = try world.snapshot("ball")
    #expect(abs(state.velocity.x - 150) < 0.01)
    #expect(abs(state.velocity.y - 100) < 0.01)
  }

  @Test func fixedTimestepAccumulatesPartialFrames() throws {
    let world = PhysicsWorld(bounds: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800))
    try world.addBall(id: "ball", center: WorldPoint(x: 500, y: 200), radius: 20, material: ball)
    #expect(world.advance(elapsed: 1.0 / 120) == 0)
    #expect(world.advance(elapsed: 1.0 / 120) == 1)
    #expect(world.advance(elapsed: 1.0 / 30) == 2)
  }

  @Test func fallingBallContactsStationaryCatAndDoesNotPassThrough() throws {
    let world = PhysicsWorld(bounds: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800))
    let shape = [
      WorldPoint(x: -40, y: 0), WorldPoint(x: 40, y: 0), WorldPoint(x: 40, y: 80),
      WorldPoint(x: -40, y: 80),
    ]
    try world.addCat(id: "cat", foot: WorldPoint(x: 500, y: 200), polygon: shape)
    try world.addBall(id: "ball", center: WorldPoint(x: 500, y: 500), radius: 20, material: ball)
    var touched = false
    for _ in 0..<90 {
      world.advance(elapsed: 1.0 / 60)
      touched =
        touched || world.contacts.contains { Set([$0.first, $0.second]) == Set(["ball", "cat"]) }
      #expect((try world.snapshot("ball")).position.y >= 298)
    }
    #expect(touched)
  }

  @Test func fastBallDoesNotTunnelThroughMovingCat() throws {
    let world = PhysicsWorld(bounds: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800))
    let shape = [
      WorldPoint(x: -30, y: 0), WorldPoint(x: 30, y: 0), WorldPoint(x: 30, y: 80),
      WorldPoint(x: -30, y: 80),
    ]
    try world.addCat(id: "cat", foot: WorldPoint(x: 500, y: 200), polygon: shape)
    try world.addBall(id: "ball", center: WorldPoint(x: 250, y: 240), radius: 20, material: ball)
    try world.setVelocity("ball", pointsPerSecond: WorldPoint(x: 2000, y: 0))
    var hit = false
    for i in 1...24 {
      try world.moveCat("cat", to: WorldPoint(x: 500 - Double(i) * 3, y: 200))
      world.advance(elapsed: 1.0 / 60)
      hit = hit || world.contacts.contains { Set([$0.first, $0.second]) == Set(["ball", "cat"]) }
      let cat = try world.snapshot("cat")
      let b = try world.snapshot("ball")
      #expect(b.position.x <= cat.position.x + 30)
    }
    #expect(hit)
  }

  @Test func dragVelocityUsesLastHundredMillisecondsWithBoundaryInterpolation() {
    var tracker = DragVelocity()
    tracker.record(time: 0, point: WorldPoint(x: 0, y: 0))
    tracker.record(time: 0.15, point: WorldPoint(x: 15, y: 0))
    tracker.record(time: 0.2, point: WorldPoint(x: 25, y: 10))
    let velocity = tracker.velocity()
    #expect(abs(velocity.x - 150) < 0.001)
    #expect(abs(velocity.y - 100) < 0.001)
  }
}

@Suite(.serialized) struct RopeAndPawTests {
  @Test func articulatedRopeRemainsFiniteAndBoundedForOneMinute() throws {
    let world = PhysicsWorld(bounds: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800))
    let lure = PhysicsMaterial(
      density: 0.3, restitution: 0.1, friction: 0.4, linearDamping: 2, angularDamping: 3)
    let vertices = [
      WorldPoint(x: -10, y: -30), WorldPoint(x: 10, y: -30), WorldPoint(x: 10, y: 0),
      WorldPoint(x: -10, y: 0),
    ]
    try world.addRope(
      id: "rope", anchor: WorldPoint(x: 500, y: 600), segmentLength: 12, lureID: "lure",
      lurePolygon: vertices, lureMaterial: lure)
    for tick in 0..<3600 {
      if tick < 120 {
        try world.moveRopeAnchor(
          "rope", to: WorldPoint(x: 500 + 60 * sin(Double(tick) / 20), y: 600))
      }
      world.advance(elapsed: 1.0 / 60)
      let p = try world.ropePoints("rope")
      #expect(p.count == 14)
      #expect(
        p.allSatisfy { $0.x.isFinite && $0.y.isFinite && abs($0.x) < 2000 && abs($0.y) < 2000 })
      for i in 1..<p.count { #expect(hypot(p[i].x - p[i - 1].x, p[i].y - p[i - 1].y) < 40) }
    }
    try world.removeRope("rope")
  }
  @Test func pawReportsActualSensorOverlap() throws {
    let world = PhysicsWorld(bounds: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800))
    try world.addBall(id: "ball", center: WorldPoint(x: 500, y: 200), radius: 20, material: ball)
    try world.addPaw(id: "paw", position: WorldPoint(x: 500, y: 200), radius: 15)
    world.advance(elapsed: 1.0 / 60)
    #expect(world.contacts.contains { Set([$0.first, $0.second]) == Set(["ball", "paw"]) })
    try world.remove("paw")
  }
  @Test func impulseRunsInTheReportingPhysicsStep() throws {
    let world = PhysicsWorld(bounds: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800))
    try world.addBall(id: "ball", center: WorldPoint(x: 500, y: 200), radius: 20, material: ball)
    try world.addPaw(id: "paw", position: WorldPoint(x: 400, y: 200), radius: 10)
    world.advance(elapsed: 1.0 / 60)
    try world.moveCat("paw", to: WorldPoint(x: 600, y: 200))
    var observed: [Int] = []
    var before = 0.0
    var after = 0.0
    world.advance(elapsed: 2.0 / 60) { step, contacts in
      guard observed.isEmpty, contacts.contains(where: { $0.source == .sweep }) else { return }
      before = (try? world.snapshot("ball").velocity.x) ?? 0
      try? world.applyVelocityChange("ball", metresPerSecond: WorldPoint(x: 3, y: 0))
      after = (try? world.snapshot("ball").velocity.x) ?? 0
      observed.append(step)
    }
    #expect(observed == [2])
    #expect(abs((after - before) - 300) < 0.1)
  }
  @Test func fastPawSweepReportsRealShapeCastHit() throws {
    let world = PhysicsWorld(bounds: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800))
    try world.addBall(id: "ball", center: WorldPoint(x: 500, y: 200), radius: 20, material: ball)
    try world.addPaw(id: "paw", position: WorldPoint(x: 400, y: 200), radius: 10)
    world.advance(elapsed: 1.0 / 60)
    try world.moveCat("paw", to: WorldPoint(x: 600, y: 200))
    world.advance(elapsed: 1.0 / 60)
    #expect(
      world.contacts.contains {
        $0.source == .sweep && Set([$0.first, $0.second]) == Set(["ball", "paw"])
      })
    #expect(world.pawSweeps.count == 1)
  }
  @Test func pawSweepDoesNotReportToyOffThePath() throws {
    let world = PhysicsWorld(bounds: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800))
    try world.addBall(id: "ball", center: WorldPoint(x: 500, y: 300), radius: 20, material: ball)
    try world.addPaw(id: "paw", position: WorldPoint(x: 400, y: 200), radius: 10)
    world.advance(elapsed: 1.0 / 60)
    try world.moveCat("paw", to: WorldPoint(x: 600, y: 200))
    world.advance(elapsed: 1.0 / 60)
    #expect(!world.contacts.contains { $0.source == .sweep })
  }
  @Test func rodAnchorLimitsSpeedAndAccelerationAcrossAbruptRetargets() throws {
    let world = PhysicsWorld(bounds: WorldRect(minX: 0, minY: 0, maxX: 2000, maxY: 1000))
    let lure = PhysicsMaterial(
      density: 0.3, restitution: 0.1, friction: 0.4, linearDamping: 2, angularDamping: 3)
    let polygon = [
      WorldPoint(x: -10, y: -30), WorldPoint(x: 10, y: -30), WorldPoint(x: 10, y: 0),
      WorldPoint(x: -10, y: 0),
    ]
    try world.addRope(
      id: "rope", anchor: WorldPoint(x: 800, y: 600), segmentLength: 12, lureID: "lure",
      lurePolygon: polygon, lureMaterial: lure)
    var prior = try world.ropePoints("rope")[0]
    var lastV = WorldPoint(x: 0, y: 0)
    for t in 0..<240 {
      let target = t % 40 < 20 ? WorldPoint(x: 1400, y: 700) : WorldPoint(x: 300, y: 300)
      try world.moveRopeAnchor("rope", to: target)
      world.advance(elapsed: 1.0 / 60)
      let point = try world.ropePoints("rope")[0]
      let v = WorldPoint(x: (point.x - prior.x) * 60, y: (point.y - prior.y) * 60)
      #expect(hypot(v.x, v.y) <= 3001)
      #expect(hypot(v.x - lastV.x, v.y - lastV.y) <= 501)
      prior = point
      lastV = v
    }
  }
  @Test func rapidPointerMotionKeepsRopeBounded() throws {
    let world = PhysicsWorld(bounds: WorldRect(minX: 0, minY: 0, maxX: 2000, maxY: 1000))
    let lure = PhysicsMaterial(
      density: 0.3, restitution: 0.1, friction: 0.4, linearDamping: 2, angularDamping: 3)
    let polygon = [
      WorldPoint(x: -10, y: -30), WorldPoint(x: 10, y: -30), WorldPoint(x: 10, y: 0),
      WorldPoint(x: -10, y: 0),
    ]
    try world.addRope(
      id: "rope", anchor: WorldPoint(x: 400, y: 600), segmentLength: 12, lureID: "lure",
      lurePolygon: polygon, lureMaterial: lure)
    for tick in 1...30 {
      try world.moveRopeAnchor("rope", to: WorldPoint(x: 400 + Double(tick) * 20, y: 600))
      world.advance(elapsed: 1.0 / 60)
      let points = try world.ropePoints("rope")
      #expect(hypot(points[0].x - points[13].x, points[0].y - points[13].y) < 165)
    }
    for _ in 0..<60 { world.advance(elapsed: 1.0 / 60) }
    let settled = try world.ropePoints("rope")
    for i in 1..<settled.count {
      #expect(hypot(settled[i].x - settled[i - 1].x, settled[i].y - settled[i - 1].y) < 40)
    }
  }
  @Test func singleLargePointerJumpDoesNotLeaveRopeStretched() throws {
    let world = PhysicsWorld(bounds: WorldRect(minX: 0, minY: 0, maxX: 2000, maxY: 1000))
    let lure = PhysicsMaterial(
      density: 0.3, restitution: 0.1, friction: 0.4, linearDamping: 2, angularDamping: 3)
    let polygon = [
      WorldPoint(x: -10, y: -30), WorldPoint(x: 10, y: -30), WorldPoint(x: 10, y: 0),
      WorldPoint(x: -10, y: 0),
    ]
    try world.addRope(
      id: "rope", anchor: WorldPoint(x: 400, y: 600), segmentLength: 12, lureID: "lure",
      lurePolygon: polygon, lureMaterial: lure)
    try world.moveRopeAnchor("rope", to: WorldPoint(x: 1000, y: 600))
    world.advance(elapsed: 1.0 / 60)
    for _ in 0..<60 { world.advance(elapsed: 1.0 / 60) }
    let points = try world.ropePoints("rope")
    #expect(hypot(points[0].x - points[13].x, points[0].y - points[13].y) < 165)
  }
}
