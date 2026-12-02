import Box2D
import Core
import Foundation

/// Public positions and velocities use screen points and points/second. Box2D
/// uses metres, kilograms and seconds; positive y is upward in both worlds.
public struct PhysicsMaterial: Equatable, Sendable {
  public var density: Double, restitution: Double, friction: Double
  public var linearDamping: Double, angularDamping: Double, rollingResistance: Double
  public init(
    density: Double, restitution: Double, friction: Double, linearDamping: Double,
    angularDamping: Double, rollingResistance: Double = 0
  ) {
    self.density = density
    self.restitution = restitution
    self.friction = friction
    self.linearDamping = linearDamping
    self.angularDamping = angularDamping
    self.rollingResistance = rollingResistance
  }
}
public struct PhysicsContact: Equatable, Sendable {
  public enum Source: Equatable, Sendable { case collision, sensor, sweep }
  public let first: String, second: String
  public let source: Source
  public init(_ first: String, _ second: String, source: Source = .collision) {
    self.first = first
    self.second = second
    self.source = source
  }
}
public struct PawSweep: Equatable, Sendable {
  public let actor: String, from: WorldPoint, to: WorldPoint, radius: Double
}
private final class ShapeCastCollector { var shapes: [UInt64] = [] }
public struct PhysicsSnapshot: Equatable, Sendable {
  public let position: WorldPoint, velocity: WorldPoint
  public let angle: Double, awake: Bool
}
public enum PhysicsError: Error, Equatable {
  case duplicateID(String)
  case invalidGeometry
  case missingID(String)
}

/// Owns an isolated Box2D world. The caller drives `advance` with elapsed
/// monotonic time, independently of display refresh; no UI frameworks used.
public final class PhysicsWorld {
  public static let pointsPerMetre = 100.0
  public static let timestep = 1.0 / 60.0
  // Box2D 3.2 keeps its world-slot pool in an unsynchronised global array.
  private static let worldAllocationLock = NSLock()
  private enum Category {
    static let boundary: UInt64 = 1 << 0, ball: UInt64 = 1 << 1, cat: UInt64 = 1 << 2
    static let rope: UInt64 = 1 << 3, lure: UInt64 = 1 << 4, paw: UInt64 = 1 << 5
  }
  private struct Body {
    var id: b2BodyId, shape: b2ShapeId, filter: b2Filter
    var isDynamic: Bool, held: Bool
  }
  private struct Rope {
    var anchor: b2BodyId, segments: [b2BodyId], lureID: String
    var lureVertices: [WorldPoint]
  }
  private let world: b2WorldId
  private var bodies: [String: Body] = [:]
  private var ropes: [String: Rope] = [:]
  private var boundaries: [b2BodyId] = []
  private var ropeTargets: [String: WorldPoint] = [:]
  private var ropeVelocities: [String: WorldPoint] = [:]
  private var shapeIDs: [UInt64: String] = [:]
  private var activeContacts: [String: PhysicsContact] = [:]
  private var accumulator = 0.0
  private var kinematicMoving = false
  private var targets: [String: WorldPoint] = [:]
  private var pawRadii: [String: Double] = [:]
  private let groundPlane: Bool
  public private(set) var totalSteps = 0
  public private(set) var contacts: [PhysicsContact] = []
  public private(set) var pawSweeps: [PawSweep] = []
  public private(set) var bounds: WorldRect

  public init(
    bounds: WorldRect, gravity: WorldPoint = WorldPoint(x: 0, y: -980), groundPlane: Bool = false
  ) {
    precondition(bounds.maxX > bounds.minX && bounds.maxY > bounds.minY)
    self.bounds = bounds
    self.groundPlane = groundPlane
    var def = b2DefaultWorldDef()
    def.gravity = b2Vec2(x: Float(gravity.x / 100), y: Float(gravity.y / 100))
    Self.worldAllocationLock.lock()
    world = b2CreateWorld(&def)
    Self.worldAllocationLock.unlock()
    addBoundaries(bounds)
  }
  /// Rebuild only static boundaries; dynamic toy and rope bodies keep their state.
  public func updateBounds(_ next: WorldRect) throws {
    guard next.minX.isFinite, next.minY.isFinite, next.maxX.isFinite, next.maxY.isFinite,
      next.maxX > next.minX, next.maxY > next.minY
    else { throw PhysicsError.invalidGeometry }
    guard bounds != next else { return }
    for body in boundaries { b2DestroyBody(body) }
    boundaries.removeAll()
    shapeIDs = shapeIDs.filter { $0.value != "boundary" }
    activeContacts = activeContacts.filter {
      $0.value.first != "boundary" && $0.value.second != "boundary"
    }
    bounds = next
    addBoundaries(next)
    for body in bodies.values where body.isDynamic && !body.held {
      b2Body_SetAwake(body.id, true)
    }
  }
  private func addBoundaries(_ bounds: WorldRect) {
    // Walls extend above the activity area so a dropped ball cannot escape.
    let width = bounds.maxX - bounds.minX
    let height = bounds.maxY - bounds.minY
    addBoundary(
      center: WorldPoint(x: (bounds.minX + bounds.maxX) / 2, y: bounds.minY - 10),
      halfWidth: width / 2 + 20, halfHeight: 10)
    addBoundary(
      center: WorldPoint(x: bounds.minX - 10, y: bounds.minY + height), halfWidth: 10,
      halfHeight: height + 20)
    addBoundary(
      center: WorldPoint(x: bounds.maxX + 10, y: bounds.minY + height), halfWidth: 10,
      halfHeight: height + 20)
    if groundPlane {
      addBoundary(
        center: WorldPoint(x: (bounds.minX + bounds.maxX) / 2, y: bounds.maxY + 10),
        halfWidth: width / 2 + 20, halfHeight: 10)
    }
  }

  deinit {
    Self.worldAllocationLock.lock()
    b2DestroyWorld(world)
    Self.worldAllocationLock.unlock()
  }
  private func vector(_ p: WorldPoint) -> b2Vec2 {
    b2Vec2(x: Float(p.x / Self.pointsPerMetre), y: Float(p.y / Self.pointsPerMetre))
  }
  private func points(_ v: b2Vec2) -> WorldPoint {
    WorldPoint(x: Double(v.x) * Self.pointsPerMetre, y: Double(v.y) * Self.pointsPerMetre)
  }
  private func addBoundary(center: WorldPoint, halfWidth: Double, halfHeight: Double) {
    var bd = b2DefaultBodyDef()
    bd.position = vector(center)
    let body = b2CreateBody(world, &bd)
    boundaries.append(body)
    var shape = b2DefaultShapeDef()
    shape.filter.categoryBits = Category.boundary
    shape.filter.maskBits = Category.ball | Category.rope | Category.lure
    var box = b2MakeBox(
      Float(halfWidth / Self.pointsPerMetre), Float(halfHeight / Self.pointsPerMetre))
    let sid = b2CreatePolygonShape(body, &shape, &box)
    shapeIDs[b2StoreShapeId(sid)] = "boundary"
  }
  private func createShapeDefinition(_ material: PhysicsMaterial, category: UInt64, mask: UInt64)
    -> b2ShapeDef
  {
    var def = b2DefaultShapeDef()
    def.density = Float(material.density)
    def.material.restitution = Float(material.restitution)
    def.material.friction = Float(material.friction)
    def.material.rollingResistance = Float(material.rollingResistance)
    def.filter.categoryBits = category
    def.filter.maskBits = mask
    def.enableContactEvents = true
    def.enableSensorEvents = true
    return def
  }
  public func addBall(id: String, center: WorldPoint, radius: Double, material: PhysicsMaterial)
    throws
  {
    guard bodies[id] == nil else { throw PhysicsError.duplicateID(id) }
    guard radius > 0 && radius.isFinite else { throw PhysicsError.invalidGeometry }
    var bd = b2DefaultBodyDef()
    bd.type = b2_dynamicBody
    bd.position = vector(center)
    bd.isBullet = true
    bd.linearDamping = Float(material.linearDamping)
    bd.angularDamping = Float(material.angularDamping)
    let body = b2CreateBody(world, &bd)
    var sd = createShapeDefinition(
      material, category: Category.ball,
      mask: Category.boundary | Category.cat | Category.paw | Category.lure)
    var circle = b2Circle(center: b2Vec2(x: 0, y: 0), radius: Float(radius / Self.pointsPerMetre))
    let shape = b2CreateCircleShape(body, &sd, &circle)
    shapeIDs[b2StoreShapeId(shape)] = id
    bodies[id] = Body(id: body, shape: shape, filter: sd.filter, isDynamic: true, held: false)
  }
  /// Vertices are relative to the character foot in points, already transformed
  /// for the current facing. The original pack polygon can have > 8 vertices.
  @discardableResult public func addCat(id: String, foot: WorldPoint, polygon: [WorldPoint]) throws
    -> SimplifiedPolygon
  {
    guard bodies[id] == nil else { throw PhysicsError.duplicateID(id) }
    let reduced = PolygonSimplifier.simplify(polygon)
    var hull = try makeHull(reduced.points)
    var bd = b2DefaultBodyDef()
    bd.type = b2_kinematicBody
    bd.position = vector(foot)
    let body = b2CreateBody(world, &bd)
    var sd = b2DefaultShapeDef()
    sd.filter.categoryBits = Category.cat
    sd.filter.maskBits = Category.ball
    sd.enableContactEvents = true
    var poly = b2MakePolygon(&hull, 0)
    let shape = b2CreatePolygonShape(body, &sd, &poly)
    shapeIDs[b2StoreShapeId(shape)] = id
    bodies[id] = Body(id: body, shape: shape, filter: sd.filter, isDynamic: false, held: false)
    return reduced
  }
  @discardableResult public func replaceCatShape(_ id: String, polygon: [WorldPoint]) throws
    -> SimplifiedPolygon
  {
    guard var body = bodies[id], !body.isDynamic else { throw PhysicsError.missingID(id) }
    let reduced = PolygonSimplifier.simplify(polygon)
    var hull = try makeHull(reduced.points)
    var sd = b2DefaultShapeDef()
    sd.filter = body.filter
    sd.enableContactEvents = true
    var poly = b2MakePolygon(&hull, 0)
    activeContacts = activeContacts.filter { $0.value.first != id && $0.value.second != id }
    shapeIDs.removeValue(forKey: b2StoreShapeId(body.shape))
    b2DestroyShape(body.shape, true)
    body.shape = b2CreatePolygonShape(body.id, &sd, &poly)
    shapeIDs[b2StoreShapeId(body.shape)] = id
    bodies[id] = body
    return reduced
  }
  private func makeHull(_ points: [WorldPoint]) throws -> b2Hull {
    guard (3...8).contains(points.count), points.allSatisfy({ $0.x.isFinite && $0.y.isFinite })
    else { throw PhysicsError.invalidGeometry }
    let vertices = points.map(vector)
    let hull = vertices.withUnsafeBufferPointer { b2ComputeHull($0.baseAddress, Int32($0.count)) }
    guard hull.count >= 3 else { throw PhysicsError.invalidGeometry }
    return hull
  }
  /// Moves a kinematic body over the next fixed step instead of teleporting it,
  /// allowing Box2D's continuous collision handling to see its motion.
  public func moveCat(_ id: String, to foot: WorldPoint) throws {
    guard let body = bodies[id], !body.isDynamic else { throw PhysicsError.missingID(id) }
    targets[id] = foot
    kinematicMoving = true
  }
  public func setCatBallCollision(_ id: String, enabled: Bool) throws {
    guard var body = bodies[id], !body.isDynamic else { throw PhysicsError.missingID(id) }
    let mask = enabled ? Category.ball : 0
    guard body.filter.maskBits != mask else { return }
    body.filter.maskBits = mask
    b2Shape_SetFilter(body.shape, body.filter)
    bodies[id] = body
    for candidate in bodies.values where candidate.isDynamic { b2Body_SetAwake(candidate.id, true) }
  }
  /// A paw is a sensor only while the authored strike interval is active.
  public func addPaw(id: String, position: WorldPoint, radius: Double) throws {
    guard bodies[id] == nil else { throw PhysicsError.duplicateID(id) }
    guard radius > 0 && radius.isFinite else { throw PhysicsError.invalidGeometry }
    var bd = b2DefaultBodyDef()
    bd.type = b2_kinematicBody
    bd.position = vector(position)
    let body = b2CreateBody(world, &bd)
    var sd = b2DefaultShapeDef()
    sd.filter.categoryBits = Category.paw
    sd.filter.maskBits = Category.ball | Category.lure
    sd.isSensor = true
    sd.enableSensorEvents = true
    var circle = b2Circle(center: b2Vec2(x: 0, y: 0), radius: Float(radius / Self.pointsPerMetre))
    let shape = b2CreateCircleShape(body, &sd, &circle)
    shapeIDs[b2StoreShapeId(shape)] = id
    bodies[id] = Body(id: body, shape: shape, filter: sd.filter, isDynamic: false, held: false)
    pawRadii[id] = radius
    kinematicMoving = true
  }
  /// Twelve articulated segments, with a dynamic convex lure attached at the
  /// end. `lurePolygon` is relative to the attachment point, in screen points.
  @discardableResult public func addRope(
    id: String, anchor: WorldPoint, segmentLength: Double, lureID: String,
    lurePolygon: [WorldPoint], lureMaterial: PhysicsMaterial
  ) throws -> SimplifiedPolygon {
    guard ropes[id] == nil, bodies[lureID] == nil else { throw PhysicsError.duplicateID(id) }
    guard segmentLength >= 3 && segmentLength.isFinite else { throw PhysicsError.invalidGeometry }
    let reduced = PolygonSimplifier.simplify(lurePolygon)
    var hull = try makeHull(reduced.points)
    var anchorDef = b2DefaultBodyDef()
    anchorDef.type = b2_kinematicBody
    anchorDef.position = vector(anchor)
    let anchorBody = b2CreateBody(world, &anchorDef)
    let half = Float(segmentLength / Self.pointsPerMetre / 2)
    var previous = anchorBody
    var segments: [b2BodyId] = []
    for index in 0..<12 {
      var bd = b2DefaultBodyDef()
      bd.type = b2_dynamicBody
      bd.position = vector(
        WorldPoint(x: anchor.x, y: anchor.y - (Double(index) + 0.5) * segmentLength))
      bd.linearDamping = 0.1
      bd.angularDamping = 8
      let body = b2CreateBody(world, &bd)
      segments.append(body)
      var sd = b2DefaultShapeDef()
      sd.density = 0.1
      sd.filter.categoryBits = Category.rope
      sd.filter.maskBits = Category.boundary
      let radius: Float = 0.01
      var capsule = b2Capsule(
        center1: b2Vec2(x: 0, y: -half + radius), center2: b2Vec2(x: 0, y: half - radius),
        radius: radius)
      _ = b2CreateCapsuleShape(body, &sd, &capsule)
      var joint = b2DefaultRevoluteJointDef()
      joint.base.bodyIdA = previous
      joint.base.bodyIdB = body
      joint.base.localFrameA.p = b2Vec2(x: 0, y: index == 0 ? 0 : -half)
      joint.base.localFrameB.p = b2Vec2(x: 0, y: half)
      _ = b2CreateRevoluteJoint(world, &joint)
      previous = body
    }
    var bd = b2DefaultBodyDef()
    bd.type = b2_dynamicBody
    bd.position = vector(WorldPoint(x: anchor.x, y: anchor.y - 12 * segmentLength))
    bd.linearDamping = 1.5
    bd.angularDamping = 8
    let lure = b2CreateBody(world, &bd)
    var sd = createShapeDefinition(
      lureMaterial, category: Category.lure, mask: Category.boundary | Category.paw | Category.ball)
    var poly = b2MakePolygon(&hull, 0)
    let shape = b2CreatePolygonShape(lure, &sd, &poly)
    shapeIDs[b2StoreShapeId(shape)] = lureID
    bodies[lureID] = Body(id: lure, shape: shape, filter: sd.filter, isDynamic: true, held: false)
    var joint = b2DefaultRevoluteJointDef()
    joint.base.bodyIdA = previous
    joint.base.bodyIdB = lure
    joint.base.localFrameA.p = b2Vec2(x: 0, y: -half)
    joint.base.localFrameB.p = b2Vec2(x: 0, y: 0)
    _ = b2CreateRevoluteJoint(world, &joint)
    // An upper-only distance constraint limits total stretch. Spring enabled
    // with zero hertz disables the spring while retaining the limit in Box2D.
    var limit = b2DefaultDistanceJointDef()
    limit.base.bodyIdA = anchorBody
    limit.base.bodyIdB = lure
    limit.enableSpring = true
    limit.hertz = 0
    limit.enableLimit = true
    limit.minLength = 0
    limit.maxLength = Float(12 * segmentLength / Self.pointsPerMetre)
    limit.length = limit.maxLength
    _ = b2CreateDistanceJoint(world, &limit)
    ropes[id] = Rope(
      anchor: anchorBody, segments: segments, lureID: lureID, lureVertices: lurePolygon)
    return reduced
  }
  public func moveRopeAnchor(_ id: String, to point: WorldPoint) throws {
    guard ropes[id] != nil else { throw PhysicsError.missingID(id) }
    ropeTargets[id] = point
    kinematicMoving = true
  }
  public func ropePoints(_ id: String) throws -> [WorldPoint] {
    guard let rope = ropes[id], let lure = bodies[rope.lureID] else {
      throw PhysicsError.missingID(id)
    }
    return [points(b2Body_GetPosition(rope.anchor))]
      + rope.segments.map { points(b2Body_GetPosition($0)) } + [points(b2Body_GetPosition(lure.id))]
  }
  public func removeRope(_ id: String) throws {
    guard let rope = ropes.removeValue(forKey: id) else { throw PhysicsError.missingID(id) }
    ropeTargets.removeValue(forKey: id)
    ropeVelocities.removeValue(forKey: id)
    try remove(rope.lureID)
    for body in rope.segments { b2DestroyBody(body) }
    b2DestroyBody(rope.anchor)
  }
  public func snapshot(_ id: String) throws -> PhysicsSnapshot {
    guard let body = bodies[id] else { throw PhysicsError.missingID(id) }
    let rot = b2Body_GetRotation(body.id)
    return PhysicsSnapshot(
      position: points(b2Body_GetPosition(body.id)),
      velocity: points(b2Body_GetLinearVelocity(body.id)),
      angle: atan2(Double(rot.s), Double(rot.c)), awake: b2Body_IsAwake(body.id))
  }
  /// Velocity at an authored local point, including the body's rotation.
  public func localPointVelocity(_ id: String, point: WorldPoint) throws -> WorldPoint {
    guard let body = bodies[id] else { throw PhysicsError.missingID(id) }
    return points(b2Body_GetLocalPointVelocity(body.id, vector(point)))
  }
  public func setVelocity(_ id: String, pointsPerSecond: WorldPoint) throws {
    guard let body = bodies[id] else { throw PhysicsError.missingID(id) }
    b2Body_SetLinearVelocity(body.id, vector(pointsPerSecond))
    b2Body_SetAwake(body.id, true)
  }
  /// Rehome a body after a display disappears while preserving its velocity.
  public func relocate(_ id: String, to position: WorldPoint) throws {
    guard position.x.isFinite, position.y.isFinite else { throw PhysicsError.invalidGeometry }
    guard let body = bodies[id] else { throw PhysicsError.missingID(id) }
    b2Body_SetTransform(body.id, vector(position), b2Body_GetRotation(body.id))
    b2Body_SetAwake(body.id, true)
  }
  public func applyVelocityChange(_ id: String, metresPerSecond: WorldPoint) throws {
    guard let body = bodies[id] else { throw PhysicsError.missingID(id) }
    let mass = b2Body_GetMass(body.id)
    b2Body_ApplyLinearImpulseToCenter(
      body.id, b2Vec2(x: Float(metresPerSecond.x) * mass, y: Float(metresPerSecond.y) * mass), true)
  }
  public func beginDrag(_ id: String) throws {
    guard var body = bodies[id] else { throw PhysicsError.missingID(id) }
    guard !body.held else { return }
    var filter = body.filter
    filter.maskBits = 0
    b2Shape_SetFilter(body.shape, filter)
    b2Body_SetType(body.id, b2_kinematicBody)
    b2Body_SetLinearVelocity(body.id, b2Vec2(x: 0, y: 0))
    body.held = true
    bodies[id] = body
  }
  public func drag(_ id: String, to position: WorldPoint) throws {
    guard let body = bodies[id], body.held else { throw PhysicsError.missingID(id) }
    b2Body_SetTransform(body.id, vector(position), b2MakeRot(0))
    kinematicMoving = true
  }
  public func endDrag(_ id: String, velocity: WorldPoint) throws {
    guard var body = bodies[id], body.held else { throw PhysicsError.missingID(id) }
    b2Body_SetType(body.id, b2_dynamicBody)
    b2Shape_SetFilter(body.shape, body.filter)
    b2Body_SetLinearVelocity(body.id, vector(velocity))
    b2Body_SetAwake(body.id, true)
    body.held = false
    bodies[id] = body
    kinematicMoving = false
  }
  public func remove(_ id: String) throws {
    guard let body = bodies.removeValue(forKey: id) else { throw PhysicsError.missingID(id) }
    activeContacts = activeContacts.filter { $0.value.first != id && $0.value.second != id }
    pawRadii.removeValue(forKey: id)
    targets.removeValue(forKey: id)
    shapeIDs.removeValue(forKey: b2StoreShapeId(body.shape))
    b2DestroyBody(body.id)
  }
  public func touching(_ a: String, _ b: String) -> Bool {
    activeContacts.values.contains {
      ($0.first == a && $0.second == b) || ($0.first == b && $0.second == a)
    }
  }
  private func contactKey(_ a: b2ShapeId, _ b: b2ShapeId) -> String {
    let x = b2StoreShapeId(a)
    let y = b2StoreShapeId(b)
    return x < y ? "\(x):\(y)" : "\(y):\(x)"
  }
  /// Performs only complete fixed-size steps. Returns the count performed.
  @discardableResult public func advance(
    elapsed: Double, onStepContacts: ((Int, [PhysicsContact]) -> Void)? = nil
  ) -> Int {
    guard elapsed.isFinite, elapsed > 0 else { return 0 }
    guard
      kinematicMoving
        || bodies.values.contains(where: { $0.isDynamic && !$0.held && b2Body_IsAwake($0.id) })
        || ropes.values.contains(where: { $0.segments.contains(where: { b2Body_IsAwake($0) }) })
    else {
      accumulator = 0
      contacts = []
      pawSweeps = []
      return 0
    }
    accumulator += elapsed
    var steps = 0
    let stepCount = max(1, Int((accumulator + 1e-10) / Self.timestep))
    let ropeStarts = Dictionary(
      uniqueKeysWithValues: ropeTargets.keys.compactMap { id in
        ropes[id].map { (id, points(b2Body_GetPosition($0.anchor))) }
      })
    contacts = []
    pawSweeps = []
    while accumulator + 1e-10 >= Self.timestep {
      let contactStart = contacts.count
      for (id, target) in targets {
        guard let body = bodies[id] else { continue }
        let p = b2Body_GetPosition(body.id)
        let t = vector(target)
        if let radius = pawRadii[id], hypot(Double(t.x - p.x), Double(t.y - p.y)) > 1e-9 {
          let delta = b2Vec2(x: t.x - p.x, y: t.y - p.y)
          var origin = b2Vec2(x: 0, y: 0)
          var proxy = b2MakeProxy(&origin, 1, Float(radius / Self.pointsPerMetre))
          var filter = b2DefaultQueryFilter()
          filter.categoryBits = Category.paw
          filter.maskBits = Category.ball | Category.lure
          let collector = ShapeCastCollector()
          let context = Unmanaged.passUnretained(collector).toOpaque()
          _ = b2World_CastShape(
            world, p, &proxy, delta, filter,
            { shape, _, _, _, context in
              guard let context else { return 1 }
              Unmanaged<ShapeCastCollector>.fromOpaque(context).takeUnretainedValue().shapes.append(
                b2StoreShapeId(shape))
              return 1
            }, context)
          pawSweeps.append(PawSweep(actor: id, from: points(p), to: target, radius: radius))
          for shape in collector.shapes {
            if let other = shapeIDs[shape] {
              contacts.append(PhysicsContact(id, other, source: .sweep))
            }
          }
        }
        b2Body_SetLinearVelocity(
          body.id,
          b2Vec2(x: (t.x - p.x) / Float(Self.timestep), y: (t.y - p.y) / Float(Self.timestep)))
      }
      for (id, target) in ropeTargets {
        guard let rope = ropes[id], let start = ropeStarts[id] else { continue }
        let fraction = min(1.0, Double(steps + 1) / Double(stepCount))
        let desired = WorldPoint(
          x: start.x + (target.x - start.x) * fraction,
          y: start.y + (target.y - start.y) * fraction)
        let current = points(b2Body_GetPosition(rope.anchor))
        var vx = (desired.x - current.x) / Self.timestep
        var vy = (desired.y - current.y) / Self.timestep
        let speed = hypot(vx, vy)
        if speed > 3000 {
          vx *= 3000 / speed
          vy *= 3000 / speed
        }
        let previous = ropeVelocities[id] ?? WorldPoint(x: 0, y: 0)
        var ax = vx - previous.x
        var ay = vy - previous.y
        let change = hypot(ax, ay)
        let limit = 30000 * Self.timestep
        if change > limit {
          ax *= limit / change
          ay *= limit / change
        }
        let velocity = WorldPoint(x: previous.x + ax, y: previous.y + ay)
        ropeVelocities[id] = velocity
        b2Body_SetLinearVelocity(rope.anchor, vector(velocity))
      }
      // Box2D clears forces after each world step. Advance sixteen explicit
      // substeps so drag is recomputed from each body's current velocity.
      for _ in 0..<16 {
        for rope in ropes.values {
          guard let lure = bodies[rope.lureID] else { continue }
          for (index, body) in (rope.segments + [lure.id]).enumerated() {
            let v = b2Body_GetLinearVelocity(body)
            let speed = hypot(v.x, v.y)
            if speed > 0.0001 {
              let mass = b2Body_GetMass(body)
              let coefficient: Float = index == rope.segments.count ? 0.16 : 8.0
              let force = b2Vec2(
                x: -coefficient * mass * speed * v.x,
                y: -coefficient * mass * speed * v.y)
              b2Body_ApplyForceToCenter(body, force, true)
            }
          }
        }
        b2World_Step(world, Float(Self.timestep / 16), 1)
        for rope in ropes.values {
          guard let lure = bodies[rope.lureID] else { continue }
          let v = b2Body_GetLinearVelocity(lure.id)
          let angular = b2Body_GetAngularVelocity(lure.id)
          let speed = max(
            hypot(v.x, v.y),
            rope.lureVertices.map { vertex in
              let velocity = b2Body_GetLocalPointVelocity(lure.id, vector(vertex))
              return hypot(velocity.x, velocity.y)
            }.max() ?? 0)
          if speed > 15 {
            b2Body_SetLinearVelocity(lure.id, b2Vec2(x: v.x * 15 / speed, y: v.y * 15 / speed))
            b2Body_SetAngularVelocity(lure.id, angular * 15 / speed)
          }
        }
        collectBox2DEvents()
      }
      accumulator -= Self.timestep
      steps += 1
      totalSteps += 1
      for id in targets.keys {
        if let body = bodies[id] { b2Body_SetLinearVelocity(body.id, b2Vec2(x: 0, y: 0)) }
      }
      targets.removeAll()
      for (id, target) in ropeTargets {
        guard let rope = ropes[id] else { continue }
        let p = points(b2Body_GetPosition(rope.anchor))
        let velocity = ropeVelocities[id] ?? WorldPoint(x: 0, y: 0)
        if hypot(target.x - p.x, target.y - p.y) < 0.01,
          hypot(velocity.x, velocity.y) <= 30000 * Self.timestep
        {
          b2Body_SetLinearVelocity(rope.anchor, b2Vec2(x: 0, y: 0))
          ropeVelocities[id] = WorldPoint(x: 0, y: 0)
          ropeTargets.removeValue(forKey: id)
        }
      }
      if contacts.count > contactStart {
        onStepContacts?(totalSteps, Array(contacts[contactStart...]))
      }
    }
    kinematicMoving = !targets.isEmpty || !ropeTargets.isEmpty
    return steps
  }
  private func collectBox2DEvents() {
    let events = b2World_GetContactEvents(world)
    if let begin = events.beginEvents {
      for i in 0..<Int(events.beginCount) {
        let e = begin[i]
        if let a = shapeIDs[b2StoreShapeId(e.shapeIdA)],
          let b = shapeIDs[b2StoreShapeId(e.shapeIdB)]
        {
          let contact = PhysicsContact(a, b)
          contacts.append(contact)
          activeContacts[contactKey(e.shapeIdA, e.shapeIdB)] = contact
        }
      }
    }
    if let end = events.endEvents {
      for i in 0..<Int(events.endCount) {
        let e = end[i]
        activeContacts.removeValue(forKey: contactKey(e.shapeIdA, e.shapeIdB))
      }
    }
    let sensors = b2World_GetSensorEvents(world)
    if let begin = sensors.beginEvents {
      for i in 0..<Int(sensors.beginCount) {
        let e = begin[i]
        if let a = shapeIDs[b2StoreShapeId(e.sensorShapeId)],
          let b = shapeIDs[b2StoreShapeId(e.visitorShapeId)]
        {
          let contact = PhysicsContact(a, b, source: .sensor)
          contacts.append(contact)
          activeContacts[contactKey(e.sensorShapeId, e.visitorShapeId)] = contact
        }
      }
    }
    if let end = sensors.endEvents {
      for i in 0..<Int(sensors.endCount) {
        let e = end[i]
        activeContacts.removeValue(forKey: contactKey(e.sensorShapeId, e.visitorShapeId))
      }
    }
  }

}
