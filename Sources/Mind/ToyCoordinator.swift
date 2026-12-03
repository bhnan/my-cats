import Core
import Foundation
import PetPackKit

/// Owns toy selection and destination reservations, without accessing UI,
/// renderer or the concrete physics implementation.
@MainActor public final class ToyCoordinator {
  public struct Shot {
    public let clipID: String, kind: ToyStrike, facing: Facing, reason: String
    public init(clipID: String, kind: ToyStrike, facing: Facing, reason: String) {
      self.clipID = clipID
      self.kind = kind
      self.facing = facing
      self.reason = reason
    }
  }
  public struct InterestPolicy {
    public let movingThreshold: Double, activeSeconds: Double, idleSeconds: Double
    public init(movingThreshold: Double, activeSeconds: Double, idleSeconds: Double) {
      self.movingThreshold = movingThreshold
      self.activeSeconds = activeSeconds
      self.idleSeconds = idleSeconds
    }
  }
  public struct Choice {
    public let actor: String, toy: String, direct: Bool
  }
  public var nextInterest: [String: Double] = [:]
  public var wasReserved: Set<String> = []
  public var seatReservations: [String: Double] = [:]
  public var waitingActors: Set<String> = []
  public var pursuits: [String: ToyPursuitState] = [:]
  public var queuedShots: [String: Shot] = [:]
  public var queuedShotTargets: [String: WorldPoint] = [:]
  public var queuedShotGoals: [String: WorldPoint] = [:]
  public init() {}
  /// Cancel an actor's toy behavior and release every transient reservation.
  public func cancel(actor: String, sink: (any ToyAttackSink)?) {
    sink?.endToyAttack(actor: actor)
    seatReservations.removeValue(forKey: actor)
    waitingActors.remove(actor)
    queuedShots.removeValue(forKey: actor)
    queuedShotTargets.removeValue(forKey: actor)
    queuedShotGoals.removeValue(forKey: actor)
    if var pursuit = pursuits[actor] {
      pursuit.resetChase()
      pursuits[actor] = pursuit
    }
  }
  public func finishRetreat(actor: String) { seatReservations.removeValue(forKey: actor) }
  /// Drop an unplayed attack and sample the latest toy after the gait stops.
  public func prepareRetarget(actor: String) {
    queuedShots.removeValue(forKey: actor)
    queuedShotTargets.removeValue(forKey: actor)
    queuedShotGoals.removeValue(forKey: actor)
    if var state = pursuits[actor] {
      state.requestReplan()
      pursuits[actor] = state
    }
  }
  public func pausePursuit(actor: String, now: Double) {
    var state = pursuits[actor] ?? ToyPursuitState()
    state.pause(now: now)
    pursuits[actor] = state
  }
  /// Keep abandonment timers advancing while a gait finishes or a ball is held.
  public func observeWhileWaiting(
    now: Double, name: String, target: ToyTargetSnapshot,
    actor: any SocialCharacterView, plan: ToyPlan?, config: ToyInteractionConfig
  ) -> (reason: String, distance: Double)? {
    let length = actor.socialBodyLength * actor.socialScale
    guard length > 0 else { return nil }
    let ground = target.groundPosition ?? target.position
    let distance = hypot(ground.x - actor.socialFoot.x, ground.y - actor.socialFoot.y) / length
    let near = name == "lure"
      ? plan?.idealFootX.map { abs($0 - actor.socialFoot.x) / length } ?? .infinity
      : distance
    var state = pursuits[actor.socialID] ?? ToyPursuitState()
    let reason = state.observe(
      now: now, distanceBodies: distance, nearDistanceBodies: near, config: config)
    pursuits[actor.socialID] = state
    return reason.map { ($0, name == "lure" ? near : distance) }
  }

  public func consider(
    now: Double, engine: ScriptEngine, actors: [MindActor], source: any ToyObservationSource,
    config: ToyInteractionConfig, policy: InterestPolicy,
    onDeclined: ((String, String, String) -> Void)? = nil
  ) -> [Choice] {
    var choices: [Choice] = []
    for actor in actors {
      let direct = source.consumeToyContact(actor: actor.id)
      if let needs = actor.needs, !needs.eligible(for: .toy), !direct {
        if actor.state != "sleep",
          let nearest = ["ball", "lure"].compactMap({ name -> (String, Double)? in
            guard let toy = source.observedToy(name) else { return nil }
            let point = toy.groundPosition ?? toy.position
            let distance = hypot(point.x - actor.foot.x, point.y - actor.foot.y)
            return distance <= config.attentionBodies * actor.bodyLength ? (name, distance) : nil
          }).min(by: { $0.1 < $1.1 })
        { onDeclined?(actor.id, nearest.0, "need_below_threshold") }
        continue
      }
      if engine.reservations[actor.id]?.hasPrefix("toy_") == true {
        wasReserved.insert(actor.id)
        continue
      }
      if wasReserved.remove(actor.id) != nil {
        seatReservations.removeValue(forKey: actor.id)
        waitingActors.remove(actor.id)
        let speed =
          ["ball", "lure"].compactMap { source.observedToy($0) }.map {
            hypot($0.velocity.x, $0.velocity.y)
          }.max() ?? 0
        nextInterest[actor.id] =
          now + (speed > policy.movingThreshold ? policy.activeSeconds : policy.idleSeconds)
      }
      if !direct && now < nextInterest[actor.id, default: 0] { continue }
      let candidates = ["ball", "lure"].compactMap { name -> (String, ToyTargetSnapshot, Double)? in
        guard let target = source.observedToy(name) else { return nil }
        let position = target.groundPosition ?? target.position
        let distance = hypot(position.x - actor.foot.x, position.y - actor.foot.y)
        guard distance <= config.attentionBodies * actor.bodyLength || direct else { return nil }
        return (name, target, distance)
      }
      guard let choice = candidates.min(by: { $0.2 < $1.2 }) else { continue }
      if engine.requestToy(
        scriptID: "toy_" + choice.0, actor: actor, at: now, directContact: direct)
      {
        let speed = hypot(choice.1.velocity.x, choice.1.velocity.y)
        nextInterest[actor.id] =
          now + (speed > policy.movingThreshold ? policy.activeSeconds : policy.idleSeconds)
        choices.append(Choice(actor: actor.id, toy: choice.0, direct: direct))
      }
    }
    return choices
  }

  public func plan(
    actorID: String, actor: any SocialCharacterView, package: CharacterPackage, isMoving: Bool,
    others: [any SocialCharacterView], target: ToyTargetSnapshot, config: ToyInteractionConfig,
    suspended: Bool = false
  ) -> ToyPlan {
    let occupied = others.filter { $0.socialID != actorID }.map {
      ToyInteraction.OccupiedSeat(
        footX: $0.socialFoot.x, bodyLength: $0.socialBodyLength * $0.socialScale,
        reservedX: seatReservations[$0.socialID])
    }
    let decisionPosition =
      target.groundPosition.map {
        WorldPoint(x: $0.x, y: actor.socialFoot.y + target.height + target.radius)
      }
      ?? target.position
    var plan = ToyInteraction.planWithSeats(
      toy: decisionPosition, toyRadius: target.radius, foot: actor.socialFoot,
      facing: actor.socialFacing, bodyLength: actor.socialBodyLength * actor.socialScale,
      sittingHeight: package.body.sittingHeight * actor.socialScale, config: config,
      right: StrikePlacement.reaches(package: package, facing: .right, scale: actor.socialScale),
      left: StrikePlacement.reaches(package: package, facing: .left, scale: actor.socialScale),
      occupied: occupied, bounds: actor.socialBounds, suspended: suspended)
    if let ground = target.groundPosition, let x = plan.idealFootX,
      abs(ground.y - actor.socialFoot.y) > 0.15 * actor.socialBodyLength * actor.socialScale,
      plan.choice != .wait && plan.choice != .ignore
    {
      plan = ToyPlan(
        choice: .chase, clipID: plan.clipID, idealFootX: x,
        targetFootY: ground.y, desiredFacing: plan.desiredFacing)
    }
    if plan.choice == .chase || plan.choice == .wait || plan.clipID != nil, let x = plan.idealFootX
    {
      seatReservations[actorID] = x
    } else if !isMoving {
      seatReservations.removeValue(forKey: actorID)
    }
    if plan.choice == .wait { waitingActors.insert(actorID) } else { waitingActors.remove(actorID) }
    return plan
  }
  public enum ChaseOutcome {
    case waiting(replanned: Bool)
    case stoppedForStrike(replanned: Bool, ready: Bool)
    case gaveUp(reason: String, distanceBodies: Double)
    case shotQueued(shot: Shot, distanceBodies: Double, ready: Bool, replanned: Bool)
  }

  /// One chase step driven by the existing monotonic timeline. The caller
  /// renders/logs the result; all movement is sent through the Core Body port.
  public func chase(
    now: Double, name: String, target: ToyTargetSnapshot, actor: any CharacterBodyControl,
    package: CharacterPackage, others: [any SocialCharacterView], config: ToyInteractionConfig,
    previousPlan: ToyPlan?, stoppingForStrike: Bool, random: Double
  ) throws -> (ChaseOutcome, ToyPlan?) {
    let id = actor.socialID
    var pursuit = pursuits[id] ?? ToyPursuitState()
    pursuit.resume(now: now)
    let length = actor.socialBodyLength * actor.socialScale
    let targetGround = target.groundPosition ?? target.position
    let distance =
      hypot(targetGround.x - actor.socialFoot.x, targetGround.y - actor.socialFoot.y) / length
    if stoppingForStrike {
      pursuits[id] = pursuit
      return (.stoppedForStrike(replanned: false, ready: !actor.isMoving), previousPlan)
    }
    var nextPlan = previousPlan
    let replanned = pursuit.shouldReplan(now: now, config: config)
    if replanned {
      nextPlan = plan(
        actorID: id, actor: actor, package: package, isMoving: actor.isMoving,
        others: others, target: target, config: config, suspended: name == "lure")
    }
    // Only the ground ideal-foot distance decides the lure's 20-second
    // near timer. Preserve the existing 2-D attention-range rule and ball path.
    let nearDistance =
      name == "lure"
      ? nextPlan?.idealFootX.map { abs($0 - actor.socialFoot.x) / length } ?? .infinity
      : distance
    if let reason = pursuit.observe(
      now: now, distanceBodies: distance, nearDistanceBodies: nearDistance, config: config)
    {
      pursuits[id] = pursuit
      queuedShots.removeValue(forKey: id)
      if actor.isMoving { try actor.stopMotion() }
      return (
        .gaveUp(reason: reason, distanceBodies: name == "lure" ? nearDistance : distance), nextPlan
      )
    }
    guard let plan = nextPlan else {
      pursuits[id] = pursuit
      return (.waiting(replanned: replanned), nil)
    }
    if name == "lure" && plan.choice == .wait && plan.idealFootX == nil && actor.isMoving {
      try actor.stopMotion()
    }
    if let ground = target.groundPosition, abs(ground.y - actor.socialFoot.y) > 0.15 * length {
      if plan.choice == .chase {
        try approach(actor: actor, target: target, plan: plan, name: name)
      }
      pursuits[id] = pursuit
      return (.waiting(replanned: replanned), plan)
    }
    if let clipID = plan.clipID, let x = plan.idealFootX, let facing = plan.desiredFacing,
      let clip = package.clips.first(where: { $0.id == clipID }),
      let kind = clip.strike.flatMap({ _ in
        clip.capabilities.compactMap {
          $0.hasPrefix("play.strike.")
            ? ToyStrike(rawValue: String($0.dropFirst("play.strike.".count))) : nil
        }.first
      })
    {
      let d = abs(x - actor.socialFoot.x) / length
      let predicted = predicts(
        actor: actor, package: package, clip: clip, target: target, config: config)
      if let reason = pursuit.shouldStrike(
        now: now, predicted: predicted,
        eligibleDistanceBodies: d, random: random, config: config)
      {
        let shot = Shot(clipID: clipID, kind: kind, facing: facing, reason: reason)
        queuedShots[id] = shot
        queuedShotTargets[id] = targetGround
        queuedShotGoals[id] = WorldPoint(x: x, y: plan.targetFootY ?? actor.socialFoot.y)
        let wasMoving = actor.isMoving
        if wasMoving { try actor.stopMotionAtGaitPose() }
        pursuits[id] = pursuit
        return (
          .shotQueued(shot: shot, distanceBodies: d, ready: !wasMoving, replanned: replanned),
          plan
        )
      } else if d <= config.opportunityDistanceBodies && actor.isMoving {
        try actor.stopMotionAtGaitPose()
      } else if d > config.opportunityDistanceBodies {
        try approach(actor: actor, target: target, plan: plan, name: name)
      }
    } else if plan.choice == .chase || plan.choice == .wait {
      try approach(actor: actor, target: target, plan: plan, name: name)
    }
    pursuits[id] = pursuit
    return (.waiting(replanned: replanned), plan)
  }

  public func moveSafely(
    actor: any CharacterBodyControl, to desired: WorldPoint, retarget: Bool = false
  ) throws {
    let b = actor.socialBounds
    let point = WorldPoint(
      x: min(b.maxX, max(b.minX, desired.x)), y: min(b.maxY, max(b.minY, desired.y)))
    guard hypot(point.x - actor.socialFoot.x, point.y - actor.socialFoot.y) > 1 else { return }
    try actor.move(to: point, retarget: retarget)
  }
  private func approach(
    actor: any CharacterBodyControl, target: ToyTargetSnapshot, plan: ToyPlan, name: String
  ) throws {
    guard let x = plan.idealFootX else { return }
    let y =
      plan.targetFootY
      ?? (target.groundPosition?.y
        ?? (name == "ball" ? target.position.y - target.radius : actor.socialFoot.y))
    try moveSafely(actor: actor, to: WorldPoint(x: x, y: y), retarget: true)
  }
  private func predicts(
    actor: any CharacterBodyControl, package: CharacterPackage, clip: CharacterClip,
    target: ToyTargetSnapshot, config: ToyInteractionConfig
  ) -> Bool {
    guard let strike = clip.strike,
      let pose = package.poses.first(where: { $0.name == clip.fromPose }),
      let prior = try? actor.strikePreparationSeconds(clipID: clip.id)
    else { return false }
    let axis = pose.mirrorAxisX ?? pose.foot.x
    let paw = strike.pawPoints.filter { p in
      strike.activeRanges.contains { p.frame >= $0.start && p.frame < $0.end }
    }.map { point in
      let x =
        actor.socialFacing == .left
        ? 2 * axis - point.point.x - pose.foot.x : point.point.x - pose.foot.x
      return TimedPawPoint(
        time: prior + Double(point.frame) / 24,
        position: WorldPoint(
          x: actor.socialFoot.x + x * actor.socialScale,
          y: actor.socialFoot.y + (pose.foot.y - point.point.y) * actor.socialScale))
    }
    if let ground = target.groundPosition {
      return ToyInteraction.predictsGroundContact(
        paw: paw, foot: actor.socialFoot, ground: ground, velocity: target.velocity,
        height: target.height, verticalVelocity: target.verticalVelocity, gravity: target.gravity,
        horizontalRadius: target.radius + actor.socialBodyLength * actor.socialScale
          * config.pawRadiusBodies,
        groundYTolerance: 0.15 * actor.socialBodyLength * actor.socialScale,
        heightTolerance: target.radius, centerHeightOffset: target.radius)
    }
    return ToyInteraction.predictsContact(
      paw: paw, toy: target.position, velocity: target.velocity,
      gravity: target.gravity,
      combinedRadius: target.radius + actor.socialBodyLength * actor.socialScale
        * config.pawRadiusBodies)
  }

  public enum StrikeStart {
    case missingShot
    case waitingForTurn
    case started(Shot)
  }
  public func beginStrike(actor: any CharacterBodyControl, token: Int, sink: any ToyAttackSink)
    throws -> StrikeStart
  {
    guard let shot = queuedShots[actor.socialID] else { return .missingShot }
    if actor.socialFacing != shot.facing {
      try actor.face(shot.facing)
      return .waitingForTurn
    }
    try actor.play(shot.clipID)
    queuedShots.removeValue(forKey: actor.socialID)
    sink.beginToyAttack(
      actor: actor.socialID, clipID: shot.clipID, direction: shot.kind.rawValue, token: token)
    return .started(shot)
  }

  /// Ends a strike and reserves a safe retreat only if another actor is waiting.
  /// Returns true while the actor is retreating; otherwise releases the seat.
  public func finishStrike(
    now: Double, actor: any CharacterBodyControl,
    others: [any SocialCharacterView], target: ToyTargetSnapshot, config: ToyInteractionConfig,
    sink: any ToyAttackSink
  ) throws -> Bool {
    let id = actor.socialID
    sink.endToyAttack(actor: id)
    var pursuit = pursuits[id] ?? ToyPursuitState()
    pursuit.strikeFinished(now: now, config: config)
    pursuits[id] = pursuit
    guard !waitingActors.subtracting([id]).isEmpty else {
      seatReservations.removeValue(forKey: id)
      return false
    }
    let length = actor.socialBodyLength * actor.socialScale
    let distance = config.waitingDistanceBodies * length
    let options = [target.position.x - distance, target.position.x + distance].filter { x in
      guard x >= actor.socialBounds.minX && x <= actor.socialBounds.maxX else { return false }
      return others.filter { $0.socialID != id }.allSatisfy { other in
        let gap =
          config.minimumSeparationBodies * max(length, other.socialBodyLength * other.socialScale)
        return abs(x - other.socialFoot.x) >= gap
          && (seatReservations[other.socialID].map { abs(x - $0) >= gap } ?? true)
      }
    }
    guard let x = options.min(by: { abs($0 - actor.socialFoot.x) < abs($1 - actor.socialFoot.x) })
    else {
      seatReservations.removeValue(forKey: id)
      return false
    }
    seatReservations[id] = x
    try moveSafely(actor: actor, to: WorldPoint(x: x, y: actor.socialFoot.y))
    if actor.isMoving { return true }
    seatReservations.removeValue(forKey: id)
    return false
  }

}
