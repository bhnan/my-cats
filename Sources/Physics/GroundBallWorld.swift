import Core
import Foundation

/// Ground positions use screen points; height is measured upward from that plane.
public struct GroundBallSnapshot: Sendable {
  public let ground: WorldPoint
  public let velocity: WorldPoint
  public let height: Double
  public let verticalVelocity: Double
  public let angle: Double
  public let radius: Double
  /// `ground` is the ball's contact point; `height` is the gap under the ball.
  public var screen: WorldPoint { WorldPoint(x: ground.x, y: ground.y + radius + height) }
}

/// A separate zero-gravity Box2D world for planar motion. Vertical flight is
/// integrated at the same fixed 60 Hz as the ground world.
public final class GroundBallWorld {
  private let world: PhysicsWorld
  private let id = "ball"
  private let radius: Double
  private var accumulator = 0.0
  private var height = 0.0
  private var verticalVelocity = 0.0
  private var held = false
  public var isHeld: Bool { held }
  private var catHeights: [String: Double] = [:]
  public var bounds: WorldRect { world.bounds }
  /// Actual Box2D world steps; vertical-only integration is counted separately.
  public var box2DSteps: Int { world.totalSteps }

  public init(
    bounds: WorldRect, center: WorldPoint, radius: Double, material: PhysicsMaterial,
    initialHeight: Double = 0
  ) throws {
    guard initialHeight.isFinite && initialHeight >= 0 else { throw PhysicsError.invalidGeometry }
    self.radius = radius
    self.height = initialHeight
    world = PhysicsWorld(bounds: bounds, gravity: WorldPoint(x: 0, y: 0), groundPlane: true)
    var damped = material
    damped.linearDamping = 1.8
    try world.addBall(id: id, center: center, radius: radius, material: damped)
  }
  public func updateBounds(_ bounds: WorldRect) throws { try world.updateBounds(bounds) }
  public func rehome(in bounds: WorldRect) throws {
    try world.updateBounds(bounds)
    let position = try world.snapshot(id).position
    try world.relocate(
      id,
      to: .init(
        x: min(bounds.maxX - radius, max(bounds.minX + radius, position.x)),
        y: min(bounds.maxY - radius, max(bounds.minY + radius, position.y))))
  }
  public func addCat(id: String, foot: WorldPoint, bodyLength: Double, sittingHeight: Double) throws
  {
    let polygon = (0..<8).map { i in
      let a = Double(i) * .pi / 4
      return WorldPoint(x: cos(a) * bodyLength * 0.45, y: sin(a) * bodyLength * 0.12)
    }
    try world.addCat(id: id, foot: foot, polygon: polygon)
    catHeights[id] = sittingHeight
    try world.setCatBallCollision(id, enabled: height < sittingHeight * 0.3)
  }
  public func moveCat(_ id: String, to foot: WorldPoint) throws { try world.moveCat(id, to: foot) }
  public func removeCat(_ id: String) throws {
    try world.remove(id)
    catHeights.removeValue(forKey: id)
  }
  public func touching(_ cat: String) -> Bool { world.touching(id, cat) }
  public func wakeForPawSweep() throws {
    try world.setVelocity(id, pointsPerSecond: world.snapshot(id).velocity)
  }
  public func pendingSteps(elapsed: Double) -> Int {
    max(0, Int((accumulator + max(0, elapsed) + 1e-10) / PhysicsWorld.timestep))
  }
  public func beginDrag() throws {
    try world.beginDrag(id)
    held = true
    height = radius * 2
    verticalVelocity = 0
  }
  public func drag(to screen: WorldPoint) throws {
    try world.drag(id, to: WorldPoint(x: screen.x, y: screen.y - radius - height))
  }
  public func endDrag(velocity: WorldPoint) throws {
    let position = try world.snapshot(id).position
    let area = world.bounds
    let x = min(area.maxX - radius, max(area.minX + radius, position.x))
    let y = min(area.maxY - radius, max(area.minY + radius, position.y))
    try world.drag(id, to: .init(x: x, y: y))
    try world.endDrag(id, velocity: velocity)
    held = false
    verticalVelocity = min(hypot(velocity.x, velocity.y) * 0.25, 400)
  }
  /// Plan an initial impulse against the ground world's linear drag. The
  /// result is a velocity change in metres/second, including existing motion.
  public static func rollDeltaVelocity(from: WorldPoint, velocity: WorldPoint, target: WorldPoint)
    -> WorldPoint
  {
    .init(
      x: ((target.x - from.x) * 1.8 - velocity.x) / 100,
      y: ((target.y - from.y) * 1.8 - velocity.y) / 100)
  }
  public func applyVelocityChange(_ velocity: WorldPoint) throws {
    try world.applyVelocityChange(id, metresPerSecond: velocity)
  }
  public func snapshot() throws -> GroundBallSnapshot {
    let p = try world.snapshot(id)
    return GroundBallSnapshot(
      ground: p.position, velocity: p.velocity, height: height,
      verticalVelocity: verticalVelocity, angle: p.angle, radius: radius)
  }
  @discardableResult public func advance(
    elapsed: Double,
    onStep: ((Int, GroundBallSnapshot, GroundBallSnapshot, [PhysicsContact]) -> Void)? = nil
  ) throws -> Int {
    guard elapsed.isFinite && elapsed > 0 else { return 0 }
    accumulator += elapsed
    var steps = 0
    let dt = PhysicsWorld.timestep
    while accumulator + 1e-10 >= dt {
      let before = try snapshot()
      let wasFlying = !held && (height > 0 || verticalVelocity != 0)
      if !held && (height > 0 || verticalVelocity > 0) {
        verticalVelocity -= 980 * dt
        height += verticalVelocity * dt
        if height <= 0 {
          height = 0
          verticalVelocity = -verticalVelocity * 0.45
          if verticalVelocity < 30 { verticalVelocity = 0 }
        }
      }
      for (cat, sittingHeight) in catHeights {
        try world.setCatBallCollision(cat, enabled: !held && height < 0.3 * sittingHeight)
      }
      let groundSteps = world.advance(elapsed: dt)
      // A held, stationary ball is neither flying nor physically advancing.
      // Do not manufacture 60 Hz visual updates while Box2D is asleep.
      if groundSteps == 0 && !wasFlying {
        accumulator = 0
        break
      }
      accumulator -= dt
      steps += 1
      if let onStep { onStep(world.totalSteps, before, try snapshot(), world.contacts) }
    }
    return steps
  }
}
