import AppKit
import Core
import CoreVideo
import Foundation
import Mind
import PetPackKit
import Physics
import Stage

public struct ToyDisplayConfig: Codable {
  public let format: String, ballRadiusPoints: Double, ballSpawnFraction: Double,
    lureHeightPoints: Double,
    wandLengthPoints: Double, wandAngleDegrees: Double, ropeSegmentLengthPoints: Double
  public let lureCenterFraction: Double, lureRadiusFraction: Double, idleInterestSeconds: Double,
    activeInterestSeconds: Double, movingThresholdPointsPerSecond: Double
  public let squeezeSeconds: Double, squeezeSpeedPointsPerSecond: Double,
    squeezeDeltaVMetresPerSecond: Double
}
public struct ToyTarget {
  public let position: WorldPoint, velocity: WorldPoint, radius: Double, gravity: Double
  public let groundPosition: WorldPoint?
  public let height: Double, verticalVelocity: Double
  public init(
    position: WorldPoint, velocity: WorldPoint, radius: Double, gravity: Double,
    groundPosition: WorldPoint? = nil, height: Double = 0, verticalVelocity: Double = 0
  ) {
    self.position = position
    self.velocity = velocity
    self.radius = radius
    self.gravity = gravity
    self.groundPosition = groundPosition
    self.height = height
    self.verticalVelocity = verticalVelocity
  }
}
@MainActor private final class ToyVisual {
  let package: ToyPackage, pixels: CVPixelBuffer, scale: Double
  let ballGeometry: BallOpaqueGeometry?
  init(root: URL, scale: Double) throws {
    package = try PackCodec.readToy(Data(contentsOf: root.appendingPathComponent("toy.json"))).value
    self.scale = scale
    let raw = try RasterImage.readPNG(root.appendingPathComponent(package.image))
    if package.type == .ball, let center = package.collision?.center {
      ballGeometry = try BallOpaqueGeometry(image: raw, canvas: package.canvas, anchor: center)
    } else {
      ballGeometry = nil
    }
    let ratio = min(1.0, 512.0 / Double(max(raw.width, raw.height)))
    let image = try raw.resized(
      width: max(1, Int(Double(raw.width) * ratio)), height: max(1, Int(Double(raw.height) * ratio))
    )
    var buffer: CVPixelBuffer?
    let attrs = [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary
    guard
      CVPixelBufferCreate(
        kCFAllocatorDefault, image.width, image.height, kCVPixelFormatType_32BGRA, attrs, &buffer)
        == kCVReturnSuccess, let buffer
    else { throw StageDecodeError.message("toy pixel allocation failed") }
    CVPixelBufferLockBaseAddress(buffer, [])
    guard let dst = CVPixelBufferGetBaseAddress(buffer) else {
      CVPixelBufferUnlockBaseAddress(buffer, [])
      throw StageDecodeError.message("toy pixel memory unavailable")
    }
    let stride = CVPixelBufferGetBytesPerRow(buffer)
    image.bgra.withUnsafeBytes { bytes in
      if let source = bytes.baseAddress {
        for y in 0..<image.height {
          memcpy(
            dst.advanced(by: y * stride), source.advanced(by: y * image.width * 4), image.width * 4)
        }
      }
    }
    CVPixelBufferUnlockBaseAddress(buffer, [])
    pixels = buffer
  }
  func sprite(
    id: String, point: WorldPoint, anchor: PackPoint, angle: Double, shadow: Bool = false,
    groundFoot: WorldPoint? = nil, shadowScale: Double = 1, shadowWidth: Double? = nil
  )
    -> StageSprite
  {
    let vx = (Double(package.canvas.width) / 2 - anchor.x) * scale
    let vy = (anchor.y - Double(package.canvas.height) / 2) * scale
    let c = cos(angle)
    let s = sin(angle)
    let center = WorldPoint(x: point.x + vx * c - vy * s, y: point.y + vx * s + vy * c)
    return StageSprite(
      id: id, foot: center, facing: .right, canvas: package.canvas,
      anchor: PackPoint(x: Double(package.canvas.width) / 2, y: Double(package.canvas.height) / 2),
      scale: scale, frame: pixels, outgoing: nil, blend: 1,
      mask: AlphaMask(width: 64, height: 64, alpha: [UInt8](repeating: 255, count: 4096)),
      label: id, castsShadow: shadow, rotation: angle, groundFoot: groundFoot,
      shadowScale: shadowScale, shadowWidth: shadowWidth)
  }
}
@MainActor public final class ToyRuntime {
  private let world: PhysicsWorld, config: ToyDisplayConfig, ball: ToyVisual, lure: ToyVisual,
    stick: ToyVisual
  private var catFeet: [String: WorldPoint] = [:]
  private var ground: GroundBallWorld?
  private var groundBounds: WorldRect
  private var groundCats: [String: String] = [:]
  private var previousTime: Double?, drag: DragVelocity?, lastPoint: WorldPoint?
  private var toyVisualDirty = false
  private var lastWandTip: WorldPoint?
  private struct Attack {
    let clip: String, strike: ToyStrike, token: Int
    var hit = false
  }
  private var attacks: [String: Attack] = [:], pawFeet: [String: WorldPoint] = [:]
  private var directContacts: Set<String> = []
  private var trappedSince: Double?, releasedTrap = false
  public let interaction: ToyInteractionConfig
  public var displayConfig: ToyDisplayConfig { config }
  public private(set) var ballOut = false, wandOut = false
  /// Count logical 60 Hz steps; each rope step has sixteen Box2D substeps.
  public private(set) var ropePhysicsSteps = 0, groundPhysicsSteps = 0, groundSimulationSteps = 0
  public var isDraggingBall: Bool { drag != nil }
  #if DEBUG
    /// Advance the same physics worlds in isolated integration tests without
    /// creating an AppKit window or disturbing the user's desktop.
    func advanceForTest(elapsed: Double, mouse: WorldPoint? = nil) throws {
      if wandOut, let mouse {
        let tip = wandTip(mouse)
        try world.moveRopeAnchor(ropeID, to: tip)
        lastWandTip = tip
      }
      world.advance(elapsed: elapsed)
      try ground?.advance(elapsed: elapsed)
    }
  #endif
  let ballID = "toy.ball", lureID = "toy.lure", ropeID = "toy.rope"
  private var targetFailures: Set<String> = []
  private let log: (String) -> Void
  public init(root: URL, bounds: WorldRect, configURL: URL, log: @escaping (String) -> Void) throws
  {
    self.log = log
    world = PhysicsWorld(bounds: bounds)
    groundBounds = bounds
    config = try JSONDecoder().decode(ToyDisplayConfig.self, from: Data(contentsOf: configURL))
    interaction = try ToyInteractionConfig.load(
      from: configURL.deletingLastPathComponent().appendingPathComponent("toy-interaction.json"))
    guard config.format == "mycats.toy-display/1", config.ballRadiusPoints > 0,
      (0...1).contains(config.ballSpawnFraction), config.lureHeightPoints > 0,
      config.wandLengthPoints > 0, config.ropeSegmentLengthPoints >= 3
    else { throw StageDecodeError.message("invalid toy-display config") }
    let dirs = try FileManager.default.contentsOfDirectory(
      at: root, includingPropertiesForKeys: nil
    ).filter { $0.pathExtension == "toy" }
    var packages: [ToyPackage.Kind: (URL, ToyPackage)] = [:]
    for dir in dirs {
      let pkg = try PackCodec.readToy(Data(contentsOf: dir.appendingPathComponent("toy.json")))
        .value
      packages[pkg.type] = (dir, pkg)
    }
    guard let (ballDir, bp) = packages[.ball], let radius = bp.collision?.radius,
      let (lureDir, lp) = packages[.lure], let (stickDir, sp) = packages[.stick],
      let anchors = sp.anchors, let handle = anchors["handle"], let tip = anchors["tip"]
    else { throw StageDecodeError.message("missing ball/lure/stick packages or anchors") }
    ball = try ToyVisual(root: ballDir, scale: config.ballRadiusPoints / radius)
    lure = try ToyVisual(root: lureDir, scale: config.lureHeightPoints / Double(lp.canvas.height))
    stick = try ToyVisual(
      root: stickDir, scale: config.wandLengthPoints / hypot(tip.x - handle.x, tip.y - handle.y))
  }
  private func material(_ package: ToyPackage) throws -> PhysicsMaterial {
    guard let p = package.physics else { throw StageDecodeError.message("missing toy physics") }
    return PhysicsMaterial(
      density: p.density, restitution: p.restitution, friction: p.friction,
      linearDamping: p.linearDamping, angularDamping: p.angularDamping,
      rollingResistance: p.rollingResistance ?? 0)
  }
  public func updateBounds(_ bounds: WorldRect) throws {
    try world.updateBounds(bounds)
    try updateGroundBounds(bounds)
  }
  /// Move the ball's boundary independently from the suspended wand world.
  public func updateGroundBounds(_ bounds: WorldRect) throws {
    guard bounds != groundBounds else { return }
    try ground?.updateBounds(bounds)
    groundBounds = bounds
  }
  public func rehomeBall(in bounds: WorldRect) throws {
    try ground?.rehome(in: bounds)
    groundBounds = bounds
    toyVisualDirty = true
  }
  public func updateSuspendedBounds(_ bounds: WorldRect) throws {
    try world.updateBounds(bounds)
  }
  public func releaseBall(cats: [CharacterPresentationAdapter], sittingHeight: Double) throws {
    guard !ballOut else { return }
    let occupied = cats.map {
      BallRelease.Cat(foot: $0.mover.foot, bodyLength: $0.package.body.length * $0.scale)
    }
    let release = try BallRelease.makeWorld(
      bounds: groundBounds, radius: config.ballRadiusPoints, sittingHeight: sittingHeight,
      cats: occupied, material: material(ball.package))
    ground = release.world
    groundCats.removeAll()
    ballOut = true
    toyVisualDirty = true
    log(
      "M6 ball released ground=\(release.plan.ground) height=\(release.plan.height) velocity=\(release.plan.velocity)"
    )
  }
  /// Roll from four body lengths ahead toward a point one length ahead.
  /// The ground world's 1.8/s damping turns initial velocity into distance.
  public func rollBall(toward cat: CharacterPresentationAdapter) throws {
    let bounds = groundBounds
    let length = cat.package.body.length * cat.scale
    guard length.isFinite, length > 0 else { return }
    let direction = cat.mover.facing == .right ? 1.0 : -1.0
    let radius = config.ballRadiusPoints
    func clampX(_ x: Double) -> Double { min(bounds.maxX - radius, max(bounds.minX + radius, x)) }
    func clampY(_ y: Double) -> Double { min(bounds.maxY - radius, max(bounds.minY + radius, y)) }
    let target = WorldPoint(
      x: clampX(cat.mover.foot.x + direction * length), y: clampY(cat.mover.foot.y))
    if !ballOut {
      let start = WorldPoint(
        x: clampX(cat.mover.foot.x + direction * 4 * length), y: clampY(cat.mover.foot.y))
      ground = try GroundBallWorld(
        bounds: bounds, center: start, radius: radius,
        material: material(ball.package))
      groundCats.removeAll()
      ballOut = true
    }
    guard let ground else { return }
    let snapshot = try ground.snapshot()
    try ground.applyVelocityChange(
      GroundBallWorld.rollDeltaVelocity(
        from: snapshot.ground, velocity: snapshot.velocity, target: target))
    toyVisualDirty = true
    log("N4 quick ball actor=\(cat.package.id) target=\(target)")
  }
  public func putBallAway() throws {
    if ballOut {
      ground = nil
      groundCats.removeAll()
      ballOut = false
      toyVisualDirty = true
      drag = nil
      log("M6 ball put away")
    }
  }
  private func wandTip(_ mouse: WorldPoint) -> WorldPoint {
    let a = config.wandAngleDegrees * .pi / 180
    return WorldPoint(
      x: mouse.x + config.wandLengthPoints * cos(a), y: mouse.y + config.wandLengthPoints * sin(a))
  }
  public func takeWand(mouse: WorldPoint) throws {
    guard !wandOut, let anchor = lure.package.anchors?["attachment"],
      let points = lure.package.collision?.points
    else { return }
    let local = points.map {
      WorldPoint(x: ($0.x - anchor.x) * lure.scale, y: (anchor.y - $0.y) * lure.scale)
    }
    let reduction = try world.addRope(
      id: ropeID, anchor: wandTip(mouse), segmentLength: config.ropeSegmentLengthPoints,
      lureID: lureID, lurePolygon: local, lureMaterial: material(lure.package))
    log(
      String(
        format: "M6 hull lure %d -> %d area=%.4f %@", points.count, reduction.points.count,
        reduction.areaRatio, reduction.shouldWarn ? "WARNING" : ""))
    wandOut = true
    toyVisualDirty = true
    lastWandTip = wandTip(mouse)
  }
  public func putWandAway() throws {
    if wandOut {
      try world.removeRope(ropeID)
      wandOut = false
      toyVisualDirty = true
      lastWandTip = nil
      log("M6 wand put away")
    }
  }
  public func pointerDown(id: String, point: WorldPoint, time: Double) throws -> Bool {
    guard id == ballID, ballOut else { return false }
    try ground?.beginDrag()
    #if MYCATS_TEST_DRIVER
      log("N131 ball drag started point=\(point)")
    #endif
    toyVisualDirty = true
    var t = DragVelocity()
    t.record(time: time, point: point)
    drag = t
    lastPoint = point
    return true
  }
  public func pointerMove(point: WorldPoint, time: Double) throws {
    if var tracker = drag {
      if lastPoint != point {
        try ground?.drag(to: point)
        lastPoint = point
        toyVisualDirty = true
      }
      // Retain stationary samples so release velocity still uses the last 100 ms.
      tracker.record(time: time, point: point)
      drag = tracker
    }
  }
  public func pointerUp(point: WorldPoint, time: Double) throws -> Bool {
    guard var tracker = drag else { return false }
    tracker.record(time: time, point: point)
    let velocity = tracker.velocity()
    try ground?.endDrag(velocity: velocity)
    toyVisualDirty = true
    drag = nil
    lastPoint = nil
    log(String(format: "M6 ball thrown vx=%.2f vy=%.2f pt/s", velocity.x, velocity.y))
    return true
  }
  public func target(_ name: String) -> ToyTarget? {
    do {
      let result: ToyTarget?
      if name == "ball", ballOut, let ground {
        let state = try ground.snapshot()
        result = ToyTarget(
          position: state.screen, velocity: state.velocity, radius: config.ballRadiusPoints,
          gravity: -980, groundPosition: state.ground,
          height: state.height, verticalVelocity: state.verticalVelocity)
      } else if name == "lure", wandOut {
        let state = try world.snapshot(lureID)
        let angle = state.angle
        let offset = config.lureHeightPoints * config.lureCenterFraction
        let velocity = try world.localPointVelocity(lureID, point: WorldPoint(x: 0, y: -offset))
        result = ToyTarget(
          position: WorldPoint(
            x: state.position.x + sin(angle) * offset, y: state.position.y - cos(angle) * offset),
          velocity: velocity, radius: config.lureHeightPoints * config.lureRadiusFraction,
          gravity: 0)
      } else {
        return nil
      }
      if targetFailures.remove(name) != nil { log("M6 toy target recovered toy=\(name)") }
      return result
    } catch {
      if targetFailures.insert(name).inserted {
        log("M6 toy target failed toy=\(name) error=\(error)")
      }
      return nil
    }
  }
  public func hideCat(_ actor: String) {
    catFeet.removeValue(forKey: actor)
    if groundCats.removeValue(forKey: actor) != nil, let ground {
      CancellationReporting.attempt(actor: actor, action: "hide/remove-ground-body", log: log) {
        try ground.removeCat(actor)
      }
    }
    attacks.removeValue(forKey: actor)
    directContacts.remove(actor)
    if pawFeet.removeValue(forKey: actor) != nil {
      CancellationReporting.attempt(actor: actor, action: "hide/remove-paw", log: log) {
        try world.remove("paw." + actor)
      }
    }
  }
  public func consumeDirectContact(_ actor: String) -> Bool { directContacts.remove(actor) != nil }
  public func startAttack(actor: String, clip: String, strike: ToyStrike, token: Int) {
    attacks[actor] = Attack(clip: clip, strike: strike, token: token)
    log("M6 strike start actor=\(actor) clip=\(clip) token=\(token)")
  }
  public func endAttack(actor: String) {
    if let attack = attacks.removeValue(forKey: actor) {
      log("M6 strike end actor=\(actor) hit=\(attack.hit)")
    }
  }
  public func pawPosition(_ p: PackPoint, cat: CharacterPresentationAdapter, pose: CharacterPose)
    -> WorldPoint
  {
    let axis = pose.mirrorAxisX ?? pose.foot.x
    let x = cat.mover.facing == .left ? 2 * axis - p.x - pose.foot.x : p.x - pose.foot.x
    return WorldPoint(
      x: cat.mover.foot.x + x * cat.scale, y: cat.mover.foot.y + (pose.foot.y - p.y) * cat.scale)
  }
  /// Do not integrate elapsed wall time after the display has been asleep.
  public func resetClock() { previousTime = nil }
  public func update(
    now: Double, cats: [CharacterPresentationAdapter], stage: StageWindow,
    screens: [UInt32: StageWindow] = [:], layout: DisplayLayout? = nil,
    membership: DisplayMembership? = nil
  ) throws -> Bool {
    let visualDirty = toyVisualDirty
    toyVisualDirty = false
    let groundBox2DBefore = ground?.box2DSteps ?? 0
    let elapsed = previousTime.map { min(0.25, max(0, now - $0)) } ?? 0
    previousTime = now
    if !ballOut && !wandOut {
      // Once the last toy and its paw overlays are cleared, an empty screen
      // needs no repeated layer updates while the global clock keeps running.
      if !visualDirty && pawFeet.isEmpty && attacks.isEmpty { return false }
      for actor in Array(pawFeet.keys) { try world.remove("paw." + actor) }
      pawFeet.removeAll()
      attacks.removeAll()
      stage.setPaws([])
      stage.setPawSweeps([])
      if screens.isEmpty {
        stage.setToys([], ball: nil, rope: [])
      } else {
        for screen in screens.values { screen.setToys([], ball: nil, rope: []) }
      }
      return visualDirty
    }
    let allowedGround = Set(
      cats.filter {
        membership?.sameDisplay($0.package.id, "toy.ball") ?? true
      }.map { $0.package.id })
    if let ground {
      for actor in Array(groundCats.keys) where !allowedGround.contains(actor) {
        try ground.removeCat(actor)
        groundCats.removeValue(forKey: actor)
      }
    }
    let priorCatFeet = catFeet
    for cat in cats {
      if let ground, allowedGround.contains(cat.package.id) {
        let length = cat.package.body.length * cat.scale
        let height = cat.package.body.sittingHeight * cat.scale
        let geometry = "\(length)/\(height)"
        if let previous = groundCats[cat.package.id], previous != geometry {
          try ground.removeCat(cat.package.id)
          groundCats.removeValue(forKey: cat.package.id)
        }
        if groundCats[cat.package.id] == nil {
          try ground.addCat(
            id: cat.package.id, foot: cat.mover.foot,
            bodyLength: length, sittingHeight: height)
          groundCats[cat.package.id] = geometry
        } else if catFeet[cat.package.id] != cat.mover.foot {
          try ground.moveCat(cat.package.id, to: cat.mover.foot)
        }
      }
      catFeet[cat.package.id] = cat.mover.foot
    }
    let priorPaws = pawFeet
    var pawOverlays: [(center: WorldPoint, radius: Double)] = []
    for cat in cats {
      let actor = cat.package.id
      let pawID = "paw." + actor
      let clip = attacks[actor].flatMap { attack in
        cat.package.clips.first(where: { $0.id == attack.clip })
      }
      let frame = cat.lastPresentation?.frame
      if let clip, let strike = clip.strike, let frame, frame.clip == clip.id,
        strike.activeRanges.contains(where: {
          frame.maskFrame >= $0.start && frame.maskFrame < $0.end
        }),
        let point = strike.pawPoints.first(where: { $0.frame == frame.maskFrame }),
        let pose = cat.package.poses.first(where: { $0.name == clip.fromPose })
      {
        let p = pawPosition(point.point, cat: cat, pose: pose)
        let radius = cat.package.body.length * cat.scale * interaction.pawRadiusBodies
        if pawFeet[actor] == nil {
          try world.addPaw(id: pawID, position: p, radius: radius)
        } else if pawFeet[actor] != p {
          try world.moveCat(pawID, to: p)
        }
        pawFeet[actor] = p
        pawOverlays.append((p, radius))
      } else if pawFeet.removeValue(forKey: actor) != nil {
        try world.remove(pawID)
      }
    }
    stage.setPaws(pawOverlays)
    let mouse = NSEvent.mouseLocation
    let mousePoint = WorldPoint(x: mouse.x, y: mouse.y)
    if wandOut {
      if let displays = layout?.displays, let first = displays.first {
        let area = displays.dropFirst().reduce(first.frame) { union, display in
          WorldRect(
            minX: min(union.minX, display.frame.minX), minY: min(union.minY, display.frame.minY),
            maxX: max(union.maxX, display.frame.maxX), maxY: max(union.maxY, display.frame.maxY))
        }
        if world.bounds != area { try updateSuspendedBounds(area) }
      }
      let tip = wandTip(mousePoint)
      if tip != lastWandTip {
        try world.moveRopeAnchor(ropeID, to: tip)
        lastWandTip = tip
      }
    }
    // Resolve paw contacts in the same fixed step in which Box2D reports them.
    // Snapshot velocity on either side of the impulse for auditable evidence.
    let steps = world.advance(elapsed: elapsed) { [self] step, contacts in
      for contact in contacts {
        let ids = [contact.first, contact.second]
        for cat in cats
        where ids.contains(cat.package.id) && (ids.contains(ballID) || ids.contains(lureID)) {
          directContacts.insert(cat.package.id)
          log(
            "M6 body contact step=\(step) actor=\(cat.package.id) toy=\(ids.contains(ballID) ? ballID:lureID)"
          )
        }
        guard let paw = ids.first(where: { $0.hasPrefix("paw.") }),
          let toy = ids.first(where: { $0 == ballID || $0 == lureID })
        else { continue }
        let actor = String(paw.dropFirst(4))
        if let layout, let membership, toy == lureID {
          do {
            let targetScreen = layout.display(at: try world.snapshot(lureID).position)?.id
            guard membership.owners[actor] == targetScreen else { continue }
          } catch {
            log("M6 lure display lookup failed: \(error)")
            continue
          }
        }
        guard var attack = attacks[actor], !attack.hit,
          let cat = cats.first(where: { $0.package.id == actor }),
          let delta = ToyInteraction.velocityChange(
            for: attack.strike, facing: cat.mover.facing, config: interaction)
        else { continue }
        do {
          let before = try world.snapshot(toy).velocity
          let magnitude = hypot(delta.x, delta.y)
          let factor = toy == lureID && magnitude > 1.7 ? 1.7 / magnitude : 1
          let applied = WorldPoint(x: delta.x * factor, y: delta.y * factor)
          try world.applyVelocityChange(toy, metresPerSecond: applied)
          let after = try world.snapshot(toy).velocity
          attack.hit = true
          attacks[actor] = attack
          let frame = cat.lastPresentation?.frame.maskFrame ?? -1
          log(
            "M6 paw contact+impulse step=\(step) actor=\(actor) toy=\(toy) token=\(attack.token) clip=\(attack.clip) pawFrame=\(frame) source=\(contact.source) deltaV_mps=(\(applied.x),\(applied.y)) before_ptsps=(\(before.x),\(before.y)) after_ptsps=(\(after.x),\(after.y))"
          )
        } catch { log("M6 contact impulse error step=\(step) actor=\(actor): \(error)") }
      }
    }
    if steps > 0 { stage.setPawSweeps(world.pawSweeps.map { (from: $0.from, to: $0.to) }) }
    var groundSteps = 0
    if let ground {
      let count = max(1, ground.pendingSteps(elapsed: elapsed))
      var stepIndex = 0
      if !pawFeet.isEmpty && !ground.isHeld { try ground.wakeForPawSweep() }
      groundSteps = try ground.advance(elapsed: elapsed) { [self] step, before, after, contacts in
        for cat in cats
        where contacts.contains(where: {
          Set([$0.first, $0.second]) == Set(["ball", cat.package.id])
        }) {
          directContacts.insert(cat.package.id)
          log("N1 ground body contact step=\(step) actor=\(cat.package.id)")
        }
        let f0 = Double(stepIndex) / Double(count)
        let f1 = Double(stepIndex + 1) / Double(count)
        stepIndex += 1
        for cat in cats where allowedGround.contains(cat.package.id) {
          let actor = cat.package.id
          guard !ground.isHeld, var attack = attacks[actor], !attack.hit, let end = pawFeet[actor]
          else { continue }
          let start = priorPaws[actor] ?? end
          let foot = cat.mover.foot
          let priorFoot = priorCatFeet[actor] ?? foot
          func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
          let p0 = WorldPoint(x: mix(start.x, end.x, f0), y: mix(priorFoot.y, foot.y, f0))
          let p1 = WorldPoint(x: mix(start.x, end.x, f1), y: mix(priorFoot.y, foot.y, f1))
          let z0 = mix(start.y - priorFoot.y, end.y - foot.y, f0)
          let z1 = mix(start.y - priorFoot.y, end.y - foot.y, f1)
          let length = cat.package.body.length * cat.scale
          let pawRadius = length * interaction.pawRadiusBodies
          guard
            GroundPawSweep.firstContact(
              pawStart: p0, pawEnd: p1, pawHeightStart: z0, pawHeightEnd: z1,
              ballStart: before.ground, ballEnd: after.ground,
              ballHeightStart: before.height + before.radius,
              ballHeightEnd: after.height + after.radius,
              horizontalRadius: pawRadius + config.ballRadiusPoints,
              groundYTolerance: 0.15 * length, heightTolerance: pawRadius + config.ballRadiusPoints
            ) != nil,
            let impulse = ToyInteraction.velocityChange(
              for: attack.strike, facing: cat.mover.facing, config: interaction)
          else { continue }
          let magnitude = hypot(impulse.x, impulse.y)
          let sign = cat.mover.facing == .right ? 1.0 : -1.0
          let lateral = max(-1, min(1, (after.ground.y - foot.y) / max(length, 1)))
          let factor = magnitude / hypot(1, lateral)
          let delta = WorldPoint(x: sign * factor, y: lateral * factor)
          do {
            let prior = try ground.snapshot().velocity
            try ground.applyVelocityChange(delta)
            let next = try ground.snapshot().velocity
            attack.hit = true
            attacks[actor] = attack
            log(
              "N1 ground paw sweep+impulse step=\(step) actor=\(actor) frame=\(cat.lastPresentation?.frame.maskFrame ?? -1) delta=\(delta) before=\(prior) after=\(next)"
            )
          } catch { log("N1 ground paw impulse error step=\(step) actor=\(actor): \(error)") }
        }
      }
    }
    ropePhysicsSteps += steps
    groundSimulationSteps += groundSteps
    groundPhysicsSteps += max(0, (ground?.box2DSteps ?? 0) - groundBox2DBefore)
    if ballOut, let ground, let state = try? ground.snapshot(),
      cats.filter({ ground.touching($0.package.id) }).count >= 2,
      hypot(state.velocity.x, state.velocity.y) < config.squeezeSpeedPointsPerSecond
    {
      if trappedSince == nil { trappedSince = now }
      if !releasedTrap, now - (trappedSince ?? now) >= config.squeezeSeconds {
        try ground.applyVelocityChange(WorldPoint(x: 0, y: config.squeezeDeltaVMetresPerSecond))
        releasedTrap = true
        log("M6 trapped ball release deltaV=\(config.squeezeDeltaVMetresPerSecond) m/s")
      }
    } else {
      trappedSince = nil
      releasedTrap = false
    }
    var sprites: [StageSprite] = []
    var hit: (id: String, center: WorldPoint, radius: Double)?
    var rope: [WorldPoint] = []
    var lurePosition: WorldPoint?
    if ballOut, let anchor = ball.package.collision?.center {
      guard let ground else { throw StageDecodeError.message("missing ground ball world") }
      let b = try ground.snapshot()
      let shadowScale = StageGroundDepth.shadowScale(
        height: b.height, diameter: 2 * config.ballRadiusPoints)
      guard let geometry = ball.ballGeometry else {
        throw StageDecodeError.message("ball opaque geometry unavailable")
      }
      // The physics center and hit test remain unchanged. Only the artwork is
      // shifted so its opaque bottom touches the ground point at z = 0.
      let artwork = geometry.placement(
        physicsCenter: b.screen, collisionRadius: config.ballRadiusPoints,
        scale: ball.scale, angle: b.angle)
      sprites.append(
        ball.sprite(
          id: ballID, point: artwork.point, anchor: anchor, angle: b.angle,
          shadow: true, groundFoot: b.ground, shadowScale: shadowScale,
          shadowWidth: artwork.shadowWidth))
      hit = (ballID, b.screen, config.ballRadiusPoints)
    }
    if wandOut, let anchors = stick.package.anchors, let handle = anchors["handle"],
      let attachment = lure.package.anchors?["attachment"]
    {
      let angle = config.wandAngleDegrees * .pi / 180
      let b = try world.snapshot(lureID)
      lurePosition = b.position
      sprites.append(stick.sprite(id: "toy.stick", point: mousePoint, anchor: handle, angle: angle))
      sprites.append(lure.sprite(id: lureID, point: b.position, anchor: attachment, angle: b.angle))
      rope = try world.ropePoints(ropeID)
    }
    if screens.isEmpty || layout == nil || membership == nil {
      stage.setToys(sprites, ball: hit, rope: rope)
    } else if let layout, let membership {
      let ballScreen = membership.owners["toy.ball"]
      let stickScreen = layout.display(at: mousePoint)?.id
      let lureScreen = lurePosition.flatMap { layout.display(at: $0)?.id }
      for (id, targetStage) in screens {
        let visible = sprites.filter {
          switch $0.id {
          case ballID: return id == ballScreen
          case "toy.stick": return id == stickScreen
          case lureID: return id == lureScreen
          default: return false
          }
        }
        let screenFrame = layout.display(id: id)?.frame
        let hasRope =
          screenFrame.map { frame in
            guard let first = rope.first else { return false }
            let bounds = rope.dropFirst().reduce(
              WorldRect(minX: first.x, minY: first.y, maxX: first.x, maxY: first.y)
            ) { r, p in
              WorldRect(
                minX: min(r.minX, p.x), minY: min(r.minY, p.y),
                maxX: max(r.maxX, p.x), maxY: max(r.maxY, p.y))
            }
            return bounds.maxX >= frame.minX && bounds.minX <= frame.maxX
              && bounds.maxY >= frame.minY && bounds.minY <= frame.maxY
          } ?? false
        targetStage.setToys(visible, ball: id == ballScreen ? hit : nil, rope: hasRope ? rope : [])
      }
    }
    return steps > 0 || groundSteps > 0 || visualDirty
  }
}

extension ToyRuntime: ToyObservationSource {
  public func observedToy(_ name: String) -> ToyTargetSnapshot? {
    guard let value = target(name) else { return nil }
    return ToyTargetSnapshot(
      position: value.position, velocity: value.velocity, radius: value.radius,
      gravity: value.gravity, groundPosition: value.groundPosition,
      height: value.height, verticalVelocity: value.verticalVelocity)
  }
  public func consumeToyContact(actor: String) -> Bool { consumeDirectContact(actor) }
}

extension ToyRuntime: ToyAttackSink {
  public func beginToyAttack(actor: String, clipID: String, direction: String, token: Int) {
    guard let kind = ToyStrike(rawValue: direction) else { return }
    startAttack(actor: actor, clip: clipID, strike: kind, token: token)
  }
  public func endToyAttack(actor: String) { endAttack(actor: actor) }
}
