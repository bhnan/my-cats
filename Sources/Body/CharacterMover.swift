import Core
import Foundation
import PetPackKit

/// Coordinates safe turns and gait-driven movement; no renderer, clocks, or OS APIs.
public struct CharacterMover {
  public private(set) var foot: WorldPoint
  public private(set) var facing: Facing
  public private(set) var scheduler: PlaybackScheduler
  private let character: CharacterPackage
  var parkourCharacter: CharacterPackage { character }
  var parkourScale: Double { displayScale }
  private var displayScale: Double
  private var bounds: WorldRect
  private var waypoints: [WorldPoint] = []
  private var movementClipID = "walk"
  private var parkourSprint = false
  private var finishingAtGaitPose = false
  private var movementSpeedOverride: Double?
  private var movementSlope = 0.5
  private struct JumpRun {
    enum Phase { case takeoff, air, landing }
    var phase: Phase = .takeoff
    let takeoff: String, air: String, landing: String, arc: ParkourArc, ticks: Int
    var elapsed = 0, seen = false, emergencyFall = false
  }
  private var jumpRun: JumpRun?
  private enum Phase {
    case idle, prepare, turning, turnFade, waypointFade, facePrepare, faceFade, walking, stopping, stalkExit, skidForTurn
  }
  private var skidSeen = false
  private var stalkExitClip: String?
  private var stalkExitSeen = false
  private var turnFramesRemaining = 0
  public private(set) var turnProgress: Double?
  private var lastFrame: PlaybackScheduler.Frame?
  private var cancelAfterRest = false
  private var requestedFacing: Facing?
  private var pendingRetarget: WorldPoint?
  private var phase: Phase = .idle
  public var isMoving: Bool { phase != .idle || jumpRun != nil }
  /// Host replanning runs before each tick, so this is the safe point at which
  /// the previous loop has ended and the next one has not yet started.
  public var isGaitLoopBoundary: Bool {
    guard phase == .walking, scheduler.activeClip == movementClipID,
      let clip = character.clips.first(where: { $0.id == movementClipID }),
      clip.segments.indices.contains(scheduler.segmentIndex)
    else { return false }
    return clip.segments[scheduler.segmentIndex].name == "loop" && scheduler.frameIndex == 0
  }
  public var plannedRoute: [WorldPoint] { waypoints }
  public init(
    character: CharacterPackage, pose: String, foot: WorldPoint, facing: Facing,
    displayScale: Double, bounds: WorldRect
  ) {
    self.character = character
    self.scheduler = PlaybackScheduler(character: character, pose: pose)
    self.foot = foot
    self.facing = facing
    self.displayScale = displayScale
    self.bounds = bounds
  }
  /// Update display geometry without replacing the playback scheduler.
  public mutating func updateGeometry(displayScale: Double, bounds: WorldRect) throws {
    guard displayScale.isFinite, displayScale > 0, bounds.minX <= bounds.maxX,
      bounds.minY <= bounds.maxY
    else { throw BodyError.invalidRoute }
    let target = pendingRetarget ?? waypoints.last
    self.displayScale = displayScale
    self.bounds = bounds
    foot = WorldPoint(
      x: min(bounds.maxX, max(bounds.minX, foot.x)), y: min(bounds.maxY, max(bounds.minY, foot.y)))
    if isMoving, let target {
      let clamped = WorldPoint(
        x: min(bounds.maxX, max(bounds.minX, target.x)),
        y: min(bounds.maxY, max(bounds.minY, target.y)))
      try retarget(to: clamped)
    }
  }
  public struct ArrivalEstimate: Equatable, Sendable {
    public let distancePoints: Double, transitionSeconds: Double, walkSeconds: Double,
      turnSeconds: Double
    public var totalSeconds: Double { transitionSeconds + walkSeconds + turnSeconds }
  }
  /// Run the real Body state machine on a value copy at 24 Hz, including the
  /// currently playing clip, gait intro/loop/outro and four-tick turns.
  public func estimateArrival(to destination: WorldPoint) throws -> ArrivalEstimate {
    guard let walk = character.clips.first(where: { $0.id == "walk" }),
      (walk.gaitSpeed ?? 0) > 0, character.body.length > 0, displayScale > 0
    else { throw BodyError.invalidRoute }
    var copy = self
    var transitionFrames = 0
    var gaitFrames = 0
    var turnFrames = 0
    var frames = 0
    func advance() throws {
      guard frames < 24 * 120 else { throw BodyError.invalidRoute }
      let frame = try copy.tick()
      frames += 1
      if copy.turnProgress != nil {
        turnFrames += 1
      } else if frame?.current.clip == walk.id {
        gaitFrames += 1
      } else {
        transitionFrames += 1
      }
    }
    if copy.isMoving || copy.canExitStalk {
      try copy.stop()
      while copy.isMoving { try advance() }
    }
    guard let route = WalkRoute.plan(from: copy.foot, to: destination, within: copy.bounds) else {
      throw BodyError.invalidRoute
    }
    var prior = copy.foot
    var distance = 0.0
    for point in route {
      distance += hypot(point.x - prior.x, point.y - prior.y)
      prior = point
    }
    try copy.move(to: destination)
    while copy.isMoving { try advance() }
    return ArrivalEstimate(
      distancePoints: distance, transitionSeconds: Double(transitionFrames) / 24,
      walkSeconds: Double(gaitFrames) / 24, turnSeconds: Double(turnFrames) / 24)
  }
  /// Restore an already stationary actor to the authored exit of a pair clip.
  public mutating func restoreFromPair(foot: WorldPoint, facing: Facing) throws {
    guard !isMoving, bounds.contains(foot) else { throw BodyError.invalidRoute }
    self.foot = foot
    self.facing = facing
  }
  /// Move a supported actor with its platform. Future route segments are
  /// deliberately discarded by the host before an emergency descent.
  public mutating func followPlatform(to point: WorldPoint) throws {
    guard jumpRun == nil, point.x.isFinite, point.y.isFinite, bounds.contains(point) else {
      throw BodyError.invalidRoute
    }
    foot = point
  }
  public mutating func play(_ id: String) throws {
    guard !isMoving else { throw BodyError.invalidRoute }
    try scheduler.request(id)
  }
  /// Stop path motion immediately; user handling has higher priority than
  /// gait safe points. The caller waits until a joint segment has completed.
  public mutating func takeCompletedHandlingClips() -> [String] {
    scheduler.takeCompletedHandlingClips()
  }
  public mutating func interruptForHandling(_ id: String) throws {
    try scheduler.interruptForHandling(id)
    jumpRun = nil
    waypoints.removeAll()
    pendingRetarget = nil
    requestedFacing = nil
    cancelAfterRest = false
    turnFramesRemaining = 0
    turnProgress = nil
    stalkExitClip = nil
    stalkExitSeen = false
    phase = .idle
  }
  public mutating func freezeRestForHandling() throws {
    try scheduler.freezeRestForHandling()
    jumpRun = nil
    waypoints.removeAll()
    pendingRetarget = nil
    requestedFacing = nil
    cancelAfterRest = false
    turnFramesRemaining = 0
    turnProgress = nil
    stalkExitClip = nil
    stalkExitSeen = false
    phase = .idle
  }
  public mutating func unfreezeHandling() { scheduler.unfreezeHandling() }
  public mutating func recoverToRest() throws {
    try freezeRestForHandling()
    scheduler.hardCutAfterRecovery()
  }
  /// Position during manual handling. Clamp against the current display bounds.
  public mutating func setHandlingFoot(_ point: WorldPoint) throws {
    guard point.x.isFinite, point.y.isFinite else { throw BodyError.invalidRoute }
    foot = WorldPoint(
      x: min(bounds.maxX, max(bounds.minX, point.x)), y: min(bounds.maxY, max(bounds.minY, point.y))
    )
  }
  /// Use only for the lift/hold entry selected by the handling channel.
  public mutating func playHandlingTransition(_ id: String) throws {
    guard !isMoving else { throw BodyError.invalidRoute }
    try scheduler.requestHandlingTransition(id)
  }
  public mutating func move(
    to destination: WorldPoint, gait: String = "walk",
    speedBodiesPerSecond: Double? = nil, maxSlope: Double = 0.5
  ) throws {
    guard
      let movement = character.clips.first(where: {
        $0.type == .gait
          && ($0.capabilities.contains("move." + gait) || (gait == "walk" && $0.id == "walk"))
      })
    else { throw BodyError.missingClip("move." + gait) }
    guard !isMoving, speedBodiesPerSecond.map({ $0.isFinite && $0 > 0 }) ?? true,
      let route = WalkRoute.plan(from: foot, to: destination, within: bounds, maxSlope: maxSlope)
    else {
      throw BodyError.invalidRoute
    }
    movementClipID = movement.id
    parkourSprint = gait == "sprint"
    finishingAtGaitPose = false
    movementSpeedOverride = speedBodiesPerSecond
    movementSlope = maxSlope
    waypoints = route
    phase = .prepare
  }
  /// Replan an active pursuit without restarting the gait on every update.
  /// A reversal is deferred until the current gait has safely reached rest.
  public mutating func retarget(to destination: WorldPoint) throws {
    guard bounds.contains(destination),
      let route = WalkRoute.plan(
        from: foot, to: destination, within: bounds, maxSlope: movementSlope)
    else { throw BodyError.invalidRoute }
    if !isMoving {
      try move(to: destination)
      return
    }
    if phase == .stopping || phase == .facePrepare || phase == .faceFade || phase == .waypointFade {
      pendingRetarget = destination
      return
    }
    let desired = route.first.flatMap { p -> Facing? in
      abs(p.x - foot.x) < 1e-9 ? nil : (p.x < foot.x ? .left : .right)
    }
    if phase == .walking, let desired, desired != facing {
      // The gait request may still be queued behind stand_up; there is no
      // active gait to finish yet. Preserve the fresh route until its first
      // loop boundary instead of requesting an invalid gait interruption.
      if scheduler.activeClip != movementClipID {
        waypoints = route
        return
      }
      pendingRetarget = destination
      cancelAfterRest = false
      try scheduler.finishGaitAtPose()
      finishingAtGaitPose = true
      phase = .stopping
    } else {
      waypoints = route
    }
  }
  private var canExitStalk: Bool {
    character.clips.contains { clip in
      clip.capabilities.contains("stalk.strike") && clip.fromPose == scheduler.pose
    } || character.clips.contains { clip in
      clip.id == scheduler.activeClip && clip.capabilities.contains("stalk.in")
    }
  }
  public mutating func stop() throws {
    finishingAtGaitPose = false
    pendingRetarget = nil
    if canExitStalk, let exit = character.clips.first(where: {
      $0.capabilities.contains("stalk.strike")
    }) {
      waypoints.removeAll()
      cancelAfterRest = true
      stalkExitClip = exit.id
      stalkExitSeen = scheduler.activeClip == exit.id
      if !stalkExitSeen { try scheduler.request(exit.id) }
      phase = .stalkExit
      return
    }
    cancelAfterRest = isMoving
    try scheduler.request("idle")
    if isMoving { phase = .stopping }
  }
  /// Finish a gait at its authored exit pose when a target or behaviour
  /// interrupts movement. The next behaviour can start without an extra sit.
  public mutating func stopAtGaitPose() throws {
    guard (phase == .walking || phase == .stopping), scheduler.activeClip == movementClipID,
      character.clips.contains(where: { $0.id == movementClipID && $0.type == .gait })
    else { try stop(); return }
    pendingRetarget = nil
    cancelAfterRest = true
    try scheduler.finishGaitAtPose()
    finishingAtGaitPose = true
    phase = .stopping
  }
  /// A held object pauses pursuit in the gait's authored exit pose.
  public mutating func stopForHeldTarget() throws { try stopAtGaitPose() }
  /// Keep a pursuit's current gait alive until its loop boundary even if its
  /// old destination already caused an exit to be scheduled.
  public mutating func deferPursuitReplan() throws {
    guard phase == .stopping, scheduler.activeClip == movementClipID,
      let clip = character.clips.first(where: { $0.id == movementClipID && $0.type == .gait }),
      clip.segments.indices.contains(scheduler.segmentIndex)
    else { return }
    if clip.segments[scheduler.segmentIndex].name == "loop" {
      try scheduler.continueGaitLoop()
      finishingAtGaitPose = false
      cancelAfterRest = false
      phase = .walking
    } else if clip.segments[scheduler.segmentIndex].name == "outro" {
      try stopForHeldTarget()
    }
  }
  public mutating func face(_ direction: Facing) throws {
    guard !isMoving else { throw BodyError.invalidRoute }
    guard direction != facing else { return }
    if scheduler.activeClip == nil,
      character.clips.contains(where: {
        $0.type == .gait && $0.capabilities.contains("move.stalk") && $0.fromPose == scheduler.pose
      })
    {
      // A steep approach may end on the far side of its target. Turn at the
      // authored crouch boundary rather than attempting an impossible idle path.
      facing = direction
      turnFramesRemaining = 4
      phase = .faceFade
      return
    }
    if character.poses.first(where: { $0.name == scheduler.pose })?.purpose == .move,
      scheduler.activeClip == nil
    {
      facing = direction
      turnFramesRemaining = 4
      phase = .faceFade
      return
    }
    requestedFacing = direction
    phase = .facePrepare
    if !isRest { try scheduler.request("idle") }
  }
  private var isRest: Bool { character.poses.first { $0.name == scheduler.pose }?.purpose == .rest }
  /// zoom.in is a front-to-side transition: already being in B is a no-op.
  public var parkourIntroAlreadySatisfied: Bool {
    character.poses.first { $0.name == scheduler.pose }?.purpose == .move
  }
  private var direction: Facing? {
    guard let target = waypoints.first, abs(target.x - foot.x) > 0.000001 else { return nil }
    return target.x < foot.x ? .left : .right
  }
  private func remaining() -> Double {
    guard let point = waypoints.first else { return 0 }
    return hypot(point.x - foot.x, point.y - foot.y)
  }
  private func remainingRoute() -> Double {
    var previous = foot
    var result = 0.0
    for point in waypoints {
      result += hypot(point.x - previous.x, point.y - previous.y)
      previous = point
    }
    return result
  }
  /// Takeoff, airborne loop and landing use authored clips. Movement during
  /// flight shares the same 24 Hz ticks as the animation scheduler.
  public mutating func jump(to destination: WorldPoint, maxRise: Double, duration: Double) throws {
    guard !isMoving, bounds.contains(destination), maxRise.isFinite, maxRise > 0,
      duration.isFinite, duration > 0,
      let airPose = character.poses.first(where: { $0.purpose == .air })?.name,
      let takeoff = character.clips.first(where: {
        $0.capabilities.contains("move.jump") && $0.toPose == airPose && $0.fromPose != airPose
      }),
      let air = character.clips.first(where: {
        $0.capabilities.contains("move.jump") && $0.fromPose == airPose && $0.toPose == airPose
      }),
      let landing = character.clips.first(where: {
        $0.capabilities.contains("move.jump") && $0.fromPose == airPose && $0.toPose != airPose
      })
    else { throw BodyError.invalidRoute }
    try scheduler.request(takeoff.id)
    jumpRun = JumpRun(
      takeoff: takeoff.id, air: air.id, landing: landing.id,
      arc: ParkourArc(from: foot, to: destination, maxRise: maxRise),
      ticks: max(1, Int((duration * 24).rounded(.up))))
  }
  /// The platform vanished: fall from the current foot position without a
  /// takeoff. The same authored air and landing clips are used.
  public mutating func fall(to destination: WorldPoint, maxRise: Double, duration: Double) throws {
    guard bounds.contains(destination), destination.y <= foot.y, maxRise.isFinite, maxRise > 0,
      duration.isFinite, duration > 0,
      let airPose = character.poses.first(where: { $0.purpose == .air })?.name,
      let air = character.clips.first(where: {
        $0.capabilities.contains("move.jump") && $0.fromPose == airPose && $0.toPose == airPose
      }),
      let landing = character.clips.first(where: {
        $0.capabilities.contains("move.jump") && $0.fromPose == airPose && $0.toPose != airPose
      })
    else { throw BodyError.invalidRoute }
    waypoints.removeAll()
    pendingRetarget = nil
    phase = .idle
    try scheduler.beginEmergencyFall(air.id)
    var run = JumpRun(
      takeoff: "", air: air.id, landing: landing.id,
      arc: ParkourArc(from: foot, to: destination, maxRise: maxRise),
      ticks: max(1, Int((duration * 24).rounded(.up))))
    run.phase = .air
    run.emergencyFall = true
    jumpRun = run
  }
  private mutating func jumpTick() throws -> PlaybackScheduler.Frame? {
    guard var run = jumpRun else { return nil }
    let frame = try scheduler.tick()
    switch run.phase {
    case .takeoff:
      if frame?.current.clip == run.takeoff { run.seen = true }
      if run.seen && scheduler.activeClip != run.takeoff {
        try scheduler.request(run.air)
        run.phase = .air
        run.seen = false
      }
    case .air:
      if frame?.current.clip == run.air { run.seen = true }
      if run.seen {
        run.elapsed = min(run.ticks, run.elapsed + 1)
        let progress = Double(run.elapsed) / Double(run.ticks)
        if run.emergencyFall {
          foot = .init(
            x: run.arc.from.x + (run.arc.to.x - run.arc.from.x) * progress,
            y: run.arc.from.y + (run.arc.to.y - run.arc.from.y) * progress * progress)
        } else {
          foot = run.arc.point(at: progress)
        }
        if run.elapsed == run.ticks {
          try scheduler.request(run.landing)
          run.phase = .landing
          run.seen = false
        }
      }
    case .landing:
      if frame?.current.clip == run.landing { run.seen = true }
      if run.seen && scheduler.activeClip != run.landing {
        foot = run.arc.to
        jumpRun = nil
        lastFrame = frame
        return frame
      }
    }
    jumpRun = run
    lastFrame = frame
    return frame
  }
  public mutating func tick() throws -> PlaybackScheduler.Frame? {
    turnProgress = nil
    if jumpRun != nil { return try jumpTick() }
    switch phase {
    case .prepare:
      guard let desired = direction else {
        phase = .idle
        break
      }
      if desired != facing {
        if isRest
          || (character.poses.first(where: { $0.name == scheduler.pose })?.purpose == .move
            && scheduler.activeClip == nil)
          || (character.clips.first(where: { $0.id == movementClipID }).map {
            $0.capabilities.contains("move.stalk") && $0.fromPose == scheduler.pose
              && scheduler.activeClip == nil
          } ?? false)
        {
          // A slope-constrained stalk can require an excursion followed by a
          // reversal. Stay in its authored crouch and mirror at the gait's
          // safe boundary; routing through ordinary idle is impossible here.
          facing = desired
          turnFramesRemaining = 4
          phase = .turnFade
        } else {
          try scheduler.request("idle")
          phase = .turning
        }
      } else {
        try scheduler.request(movementClipID)
        phase = .walking
      }
    case .turning:
      if isRest && (scheduler.activeClip == nil || scheduler.activeClip == "idle") {
        if let desired = direction {
          facing = desired
          turnFramesRemaining = 4
          phase = .turnFade
        }
      }
    case .turnFade:
      if turnFramesRemaining == 0 {
        if let desired = direction, desired != facing {
          phase = .prepare
        } else {
          try scheduler.request(movementClipID)
          phase = .walking
        }
      }
    case .waypointFade:
      if turnFramesRemaining == 0 {
        if let target = pendingRetarget {
          pendingRetarget = nil
          waypoints = WalkRoute.plan(from: foot, to: target, within: bounds, maxSlope: movementSlope) ?? []
        }
        phase = waypoints.isEmpty ? .idle : .walking
      }
    case .facePrepare:
      if isRest && (scheduler.activeClip == nil || scheduler.activeClip == "idle") {
        if let requestedFacing {
          facing = requestedFacing
          self.requestedFacing = nil
          turnFramesRemaining = 4
          phase = .faceFade
        }
      }
    case .faceFade:
      if turnFramesRemaining == 0 {
        if let target = pendingRetarget {
          pendingRetarget = nil
          waypoints =
            WalkRoute.plan(from: foot, to: target, within: bounds, maxSlope: movementSlope) ?? []
          phase = waypoints.isEmpty ? .idle : .prepare
        } else {
          phase = .idle
        }
      }
    case .walking:
      if scheduler.activeClip == movementClipID,
        let walk = character.clips.first(where: { $0.id == movementClipID }),
        walk.segments.indices.contains(scheduler.segmentIndex),
        walk.segments[scheduler.segmentIndex].name == "loop", scheduler.frameIndex == 0
      {
        if let desired = direction, desired != facing, let target = waypoints.last {
          pendingRetarget = target
          try scheduler.finishGaitAtPose()
          finishingAtGaitPose = true
          phase = .stopping
          break
        }
        let unit =
          character.body.length * displayScale * (movementSpeedOverride ?? walk.gaitSpeed ?? 0) / 24
        let loopDistance = Double(walk.segments[scheduler.segmentIndex].frames) * unit
        let outroDistance =
          walk.segments.first(where: { $0.name == "outro" }).map { seg in
            (0..<seg.frames).reduce(0.0) {
              $0 + unit * WalkSpeed.factor(segment: "outro", frame: $1, count: seg.frames)
            }
          } ?? 0
        if waypoints.count == 1 && remainingRoute() <= loopDistance + outroDistance + 1e-6 {
          try scheduler.finishGaitAtPose()
          finishingAtGaitPose = true
          phase = .stopping
        }
      }
    case .stopping:
      if (isRest && (scheduler.activeClip == "idle" || scheduler.activeClip == nil))
        || (finishingAtGaitPose && scheduler.activeClip == nil
          && character.clips.first(where: { $0.id == movementClipID })?.toPose == scheduler.pose)
      {
        finishingAtGaitPose = false
        if let target = pendingRetarget {
          pendingRetarget = nil
          waypoints =
            WalkRoute.plan(from: foot, to: target, within: bounds, maxSlope: movementSlope) ?? []
          if !waypoints.isEmpty, let desired = direction, desired != facing,
            let gait = character.clips.first(where: { $0.id == movementClipID }),
            (gait.capabilities.contains("move.run") || gait.capabilities.contains("move.sprint")),
            let skid = character.clips.first(where: { $0.capabilities.contains("move.skid") && $0.fromPose == scheduler.pose })
          {
            skidSeen = false
            try scheduler.request(skid.id)
            phase = .skidForTurn
          } else {
            phase = waypoints.isEmpty ? .idle : .prepare
          }
        } else if cancelAfterRest {
          waypoints.removeAll()
          cancelAfterRest = false
          phase = .idle
        } else if waypoints.isEmpty {
          phase = .idle
        } else if remaining() <= 1e-6 {
          waypoints.removeFirst()
          phase = waypoints.isEmpty ? .idle : .prepare
        } else {
          phase = .prepare
        }
      }
    case .skidForTurn:
      if let id = scheduler.activeClip,
        character.clips.first(where: { $0.id == id })?.capabilities.contains("move.skid") == true
      { skidSeen = true }
      if skidSeen && scheduler.activeClip == nil { phase = .prepare }
    case .stalkExit:
      if scheduler.activeClip == stalkExitClip { stalkExitSeen = true }
      if stalkExitSeen && scheduler.activeClip != stalkExitClip {
        stalkExitClip = nil
        stalkExitSeen = false
        try scheduler.request("idle")
        phase = .stopping
      }
    case .idle: break
    }
    // Freeze the resting image while the renderer interpolates the mirror over
    // four shared-clock ticks; walking can start on the following tick.
    if (phase == .turnFade || phase == .waypointFade || phase == .faceFade) && turnFramesRemaining > 0 {
      turnProgress = Double(5 - turnFramesRemaining) / 4
      turnFramesRemaining -= 1
      if let lastFrame { return lastFrame }
      let frame = try scheduler.tick()
      lastFrame = frame
      return frame
    }
    let frame = try scheduler.tick()
    lastFrame = frame
    if let frame, frame.current.clip == movementClipID, phase == .walking || phase == .stopping,
      let target = waypoints.first,
      let walk = character.clips.first(where: { $0.id == movementClipID })
    {
      let dx = target.x - foot.x
      let dy = target.y - foot.y
      let distance = hypot(dx, dy)
      if distance > 0 {
        let amount = min(
          distance,
          WalkSpeed.step(
            bodyLength: character.body.length * displayScale,
            gaitSpeed: movementSpeedOverride ?? walk.gaitSpeed ?? 0,
            segment: frame.current.segment, frame: frame.current.frame, count: frame.segmentFrames))
        foot = WorldPoint(x: foot.x + dx / distance * amount, y: foot.y + dy / distance * amount)
      }
      if remaining() <= 1e-6 && waypoints.count > 1 {
        waypoints.removeFirst()
        if let desired = direction, desired != facing {
          facing = desired
          turnFramesRemaining = 4
          phase = .waypointFade
        }
      }
    }
    return frame
  }
}
