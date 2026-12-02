import Core
import Foundation

/// Menu-release planning uses ground coordinates, not the displayed ball position.
public enum BallRelease {
  public struct Cat: Sendable {
    public let foot: WorldPoint, bodyLength: Double
    public init(foot: WorldPoint, bodyLength: Double) {
      self.foot = foot
      self.bodyLength = bodyLength
    }
  }
  public struct Plan: Sendable {
    public let ground: WorldPoint, velocity: WorldPoint, height: Double
  }
  public enum Error: Swift.Error, Equatable {
    case invalidGeometry
    case noClearPosition
  }

  /// Randomly choose the central 60% x central 50%, conservatively avoiding
  /// the expanded axis-aligned bounds of each cat's elliptical ground collider.
  public static func plan(
    bounds: WorldRect, radius: Double, sittingHeight: Double, cats: [Cat],
    randomUnit: () -> Double = { Double.random(in: 0..<1) }
  ) throws -> Plan {
    let width = bounds.maxX - bounds.minX
    let height = bounds.maxY - bounds.minY
    guard width.isFinite, height.isFinite, width > 0, height > 0,
      radius.isFinite, radius > 0, sittingHeight.isFinite, sittingHeight > 0,
      cats.allSatisfy({
        $0.foot.x.isFinite && $0.foot.y.isFinite && $0.bodyLength.isFinite && $0.bodyLength > 0
      })
    else { throw Error.invalidGeometry }
    let xMin = max(bounds.minX + width * 0.2, bounds.minX + radius)
    let xMax = min(bounds.maxX - width * 0.2, bounds.maxX - radius)
    let yMin = max(bounds.minY + height * 0.25, bounds.minY + radius)
    // Keep visible headroom above the ball; the first moment must not look
    // like a drop from the top edge. It also accommodates the brief upward
    // ground motion while the ball is still airborne.
    let headroom = min(64, height * 0.08)
    let yMax = min(
      bounds.maxY - height * 0.25, bounds.maxY - sittingHeight - 2 * radius - headroom)
    guard xMin <= xMax && yMin <= yMax else { throw Error.invalidGeometry }
    func clear(_ p: WorldPoint) -> Bool {
      cats.allSatisfy { cat in
        abs(p.x - cat.foot.x) > cat.bodyLength * 0.45 + radius
          || abs(p.y - cat.foot.y) > cat.bodyLength * 0.12 + radius
      }
    }
    func unit() throws -> Double {
      let value = randomUnit()
      guard value.isFinite, (0...1).contains(value) else { throw Error.invalidGeometry }
      return value
    }
    var chosen: WorldPoint?
    for _ in 0..<128 {
      let p = try WorldPoint(x: xMin + (xMax - xMin) * unit(), y: yMin + (yMax - yMin) * unit())
      if clear(p) {
        chosen = p
        break
      }
    }
    if chosen == nil {
      // A deterministic fallback prevents unlucky random draws from hiding an available spot.
      for row in 0...32 {
        for column in 0...32 {
          let p = WorldPoint(
            x: xMin + (xMax - xMin) * Double(column) / 32,
            y: yMin + (yMax - yMin) * Double(row) / 32)
          if clear(p) {
            chosen = p
            break
          }
        }
        if chosen != nil { break }
      }
    }
    guard let ground = chosen else { throw Error.noClearPosition }
    let angle = try unit() * 2 * Double.pi
    let dx = cos(angle)
    let dy = sin(angle)
    var speed = try 120 + unit() * 180
    // The planar world's damping is 1.8/s. Bound the travel distance so that
    // an undisturbed ball settles well away from the screen edge even on a small display.
    let xMargin = max(radius + 8, width * 0.1)
    let yMargin = max(radius + 8, height * 0.1)
    let availableX = dx >= 0 ? bounds.maxX - xMargin - ground.x : ground.x - bounds.minX - xMargin
    let availableY = dy >= 0 ? bounds.maxY - yMargin - ground.y : ground.y - bounds.minY - yMargin
    if abs(dx) > 1e-9 { speed = min(speed, max(0, availableX) * 1.8 * 0.9 / abs(dx)) }
    if abs(dy) > 1e-9 { speed = min(speed, max(0, availableY) * 1.8 * 0.9 / abs(dy)) }
    return Plan(
      ground: ground, velocity: WorldPoint(x: dx * speed, y: dy * speed), height: sittingHeight)
  }

  /// The same factory is used by menu release and by deterministic physics tests.
  public static func makeWorld(
    bounds: WorldRect, radius: Double, sittingHeight: Double, cats: [Cat],
    material: PhysicsMaterial,
    randomUnit: () -> Double = { Double.random(in: 0..<1) }
  ) throws -> (plan: Plan, world: GroundBallWorld) {
    let result = try plan(
      bounds: bounds, radius: radius, sittingHeight: sittingHeight, cats: cats,
      randomUnit: randomUnit)
    let world = try GroundBallWorld(
      bounds: bounds, center: result.ground, radius: radius, material: material,
      initialHeight: result.height)
    try world.applyVelocityChange(
      WorldPoint(x: result.velocity.x / 100, y: result.velocity.y / 100))
    return (result, world)
  }
}
