import Core
import Foundation
import PetPackKit

public struct ToyImpactConfig: Codable, Equatable, Sendable {
  public let deltaV: Double, angleDegrees: Double
}
public struct ToyInteractionConfig: Codable, Equatable, Sendable {
  public let format: String, attentionBodies: Double, heightToleranceSittingHeights: Double,
    positionToleranceBodies: Double, turnDeadZoneBodies: Double, pawRadiusBodies: Double,
    minimumSeparationBodies: Double, waitingDistanceBodies: Double
  public let chaseReplanSeconds: Double, chaseLostSeconds: Double, chaseNoNearSeconds: Double,
    chaseNearBodies: Double
  public let opportunityDistanceBodies: Double, opportunityIntervalSeconds: Double,
    opportunityProbability: Double, strikeCooldownSeconds: Double
  public let impacts: [String: ToyImpactConfig]
  public static func load(from url: URL) throws -> ToyInteractionConfig {
    let value = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    guard value.format == "mycats.toy-interaction/1", value.attentionBodies > 0,
      value.pawRadiusBodies > 0,
      value.heightToleranceSittingHeights >= 0, value.positionToleranceBodies >= 0,
      value.turnDeadZoneBodies >= 0,
      value.minimumSeparationBodies > 0, value.waitingDistanceBodies >= 1,
      value.waitingDistanceBodies <= 1.5,
      value.chaseReplanSeconds > 0, value.chaseLostSeconds > 0, value.chaseNoNearSeconds > 0,
      value.chaseNearBodies > 0,
      value.opportunityDistanceBodies > 0, value.opportunityIntervalSeconds > 0,
      (0...1).contains(value.opportunityProbability), value.strikeCooldownSeconds >= 0,
      ["forward", "ground", "up", "catch"].allSatisfy({ value.impacts[$0] != nil })
    else { throw ToyInteractionError.invalidConfig }
    return value
  }
}
public enum ToyInteractionError: Error { case invalidConfig }
public enum ToyStrike: String, Equatable, Sendable { case forward, ground, up, `catch` }
public enum ToyChoice: Equatable, Sendable {
  case ignore, turn, chase, wait
  case strike(ToyStrike)
}
public struct ToyPlan: Equatable, Sendable {
  public let choice: ToyChoice, clipID: String?, idealFootX: Double?, targetFootY: Double?,
    desiredFacing: Facing?
}
public struct TimedPawPoint: Equatable, Sendable {
  public let time: Double, position: WorldPoint
  public init(time: Double, position: WorldPoint) {
    self.time = time
    self.position = position
  }
}
public struct StrikeReach: Equatable, Sendable {
  public let clipID: String, kind: ToyStrike, minHeight: Double, maxHeight: Double, offsetX: Double
  public let startsInMovePose: Bool
  public init(
    clipID: String, kind: ToyStrike, minHeight: Double, maxHeight: Double, offsetX: Double,
    startsInMovePose: Bool? = nil
  ) {
    self.clipID = clipID
    self.kind = kind
    self.minHeight = minHeight
    self.maxHeight = maxHeight
    self.offsetX = offsetX
    self.startsInMovePose = startsInMovePose ?? (kind == .forward || kind == .ground)
  }
}
public enum StrikePlacement {
  /// Coordinates in the package are canvas pixels with y downward. The result
  /// is in screen points with y upward, after the same mirror as the renderer.
  public static func reach(clip: CharacterClip, pose: CharacterPose, facing: Facing, scale: Double)
    -> StrikeReach?
  {
    guard scale > 0, let strike = clip.strike,
      let capability = clip.capabilities.first(where: { $0.hasPrefix("play.strike.") }),
      let kind = ToyStrike(rawValue: String(capability.dropFirst("play.strike.".count)))
    else { return nil }
    let points = strike.pawPoints.filter { point in
      strike.activeRanges.contains { point.frame >= $0.start && point.frame < $0.end }
    }
    guard
      let farthest = points.max(by: { a, b in
        hypot(a.point.x - pose.foot.x, a.point.y - pose.foot.y)
          < hypot(b.point.x - pose.foot.x, b.point.y - pose.foot.y)
      })
    else { return nil }
    let heights = points.map { (pose.foot.y - $0.point.y) * scale }
    let axis = pose.mirrorAxisX ?? pose.foot.x
    let dx =
      facing == .left ? 2 * axis - farthest.point.x - pose.foot.x : farthest.point.x - pose.foot.x
    return StrikeReach(
      clipID: clip.id, kind: kind, minHeight: heights.min()!, maxHeight: heights.max()!,
      offsetX: dx * scale, startsInMovePose: pose.purpose == .move)
  }
  public static func reaches(package: CharacterPackage, facing: Facing, scale: Double)
    -> [StrikeReach]
  {
    package.clips.compactMap { clip in
      guard let pose = package.poses.first(where: { $0.name == clip.fromPose }) else { return nil }
      return reach(clip: clip, pose: pose, facing: facing, scale: scale)
    }
  }
}
public enum ToyInteraction {
  /// d is actor foot to the candidate's ideal foot, not toy-to-foot distance.
  public static func plan(
    toy: WorldPoint, toyRadius: Double = 0, foot: WorldPoint, facing: Facing, bodyLength: Double,
    sittingHeight: Double, sleeping: Bool, directContact: Bool, config: ToyInteractionConfig,
    reaches: [StrikeReach]
  ) -> ToyPlan {
    func answer(_ choice: ToyChoice, _ id: String? = nil, _ x: Double? = nil, _ y: Double? = nil)
      -> ToyPlan
    { ToyPlan(choice: choice, clipID: id, idealFootX: x, targetFootY: y, desiredFacing: nil) }
    guard bodyLength > 0, sittingHeight > 0 else { return answer(.ignore) }
    if sleeping && !directContact { return answer(.ignore) }
    let dx = toy.x - foot.x
    let dy = toy.y - foot.y
    guard hypot(dx, dy) <= config.attentionBodies * bodyLength || directContact else {
      return answer(.ignore)
    }
    let tolerance = config.heightToleranceSittingHeights * sittingHeight
    let eligible = reaches.filter {
      dy >= $0.minHeight - tolerance && dy <= $0.maxHeight + tolerance
    }
    guard !eligible.isEmpty else {
      // A target below the actor is on a lower ground plane, not unreachable
      // overhead. Descend first and re-evaluate all authored trajectories.
      if dy < 0 { return answer(.chase, nil, foot.x, toy.y - max(0, toyRadius)) }
      return answer(.wait)
    }
    // A front-view raised paw can be on the other side of the authored foot.
    // Treat that authored reachable span as "above the body", not behind;
    // otherwise reaching the ideal foot immediately triggers the opposite turn.
    let raisedReach =
      eligible.filter { $0.kind == .up || $0.kind == .catch }.map { abs($0.offsetX) }.max() ?? 0
    let deadZone = max(
      config.turnDeadZoneBodies * bodyLength,
      raisedReach + config.positionToleranceBodies * bodyLength)
    let forward = facing == .right ? dx : -dx
    if forward < -deadZone { return answer(.turn) }
    var best: StrikeReach?
    var ideal = 0.0
    var bestDistance = Double.infinity
    for reach in eligible {
      let x = toy.x - reach.offsetX
      let distance = abs(foot.x - x)
      if distance < bestDistance
        || (distance == bestDistance && reach.clipID < (best?.clipID ?? ""))
      {
        best = reach
        ideal = x
        bestDistance = distance
      }
    }
    guard let best else { return answer(.wait) }
    return answer(
      bestDistance <= config.positionToleranceBodies * bodyLength ? .strike(best.kind) : .chase,
      best.clipID, ideal)
  }
  public struct OccupiedSeat: Equatable, Sendable {
    public let footX: Double, bodyLength: Double, reservedX: Double?
    public init(footX: Double, bodyLength: Double, reservedX: Double? = nil) {
      self.footX = footX
      self.bodyLength = bodyLength
      self.reservedX = reservedX
    }
  }
  /// Select an authored, height-eligible paw position from either mirror.
  /// Occupied/reserved coordinates are excluded before scoring distance.
  public static func planWithSeats(
    toy: WorldPoint, toyRadius: Double, foot: WorldPoint, facing: Facing, bodyLength: Double,
    sittingHeight: Double, config: ToyInteractionConfig, right: [StrikeReach], left: [StrikeReach],
    occupied: [OccupiedSeat], bounds: WorldRect, suspended: Bool = false
  ) -> ToyPlan {
    func result(
      _ choice: ToyChoice, _ id: String? = nil, _ x: Double? = nil, _ y: Double? = nil,
      _ face: Facing? = nil
    ) -> ToyPlan {
      ToyPlan(choice: choice, clipID: id, idealFootX: x, targetFootY: y, desiredFacing: face)
    }
    let dy = toy.y - foot.y
    let tolerance = config.heightToleranceSittingHeights * sittingHeight
    let allReaches = right + left
    let radius = suspended ? max(0, toyRadius) : 0
    func heightGap(_ reach: StrikeReach) -> Double {
      max(0, reach.minHeight - tolerance - radius - dy, dy - reach.maxHeight - tolerance - radius)
    }
    let minimumGap = allReaches.map(heightGap).min() ?? .infinity
    let allowNearest = suspended && minimumGap > 0 && minimumGap <= tolerance
    let eligible = ([(Facing.right, right), (Facing.left, left)]).flatMap { face, reaches in
      reaches.filter { reach in
        let gap = heightGap(reach)
        return gap == 0 || (allowNearest && abs(gap - minimumGap) < 1e-9)
      }.compactMap { reach -> (Facing, StrikeReach, Double)? in
        let x = toy.x - reach.offsetX
        // Side-view actions face toward the toy; front-view strikes use the
        // actual authored paw in either mirror, irrespective of facing label.
        if (reach.kind == .forward || reach.kind == .ground)
          && ((face == .right && x > toy.x) || (face == .left && x < toy.x))
        {
          return nil
        }
        guard x >= bounds.minX && x <= bounds.maxX else { return nil }
        return (face, reach, x)
      }
    }
    func free(_ x: Double) -> Bool {
      occupied.allSatisfy { other in
        let gap = config.minimumSeparationBodies * max(bodyLength, other.bodyLength)
        return abs(x - other.footX) >= gap && (other.reservedX.map { abs(x - $0) >= gap } ?? true)
      }
    }
    func waitingX() -> Double? {
      [
        toy.x - config.waitingDistanceBodies * bodyLength,
        toy.x + config.waitingDistanceBodies * bodyLength,
      ]
      .filter { $0 >= bounds.minX && $0 <= bounds.maxX && free($0) }
      .min { abs(foot.x - $0) < abs(foot.x - $1) }
    }
    if eligible.isEmpty {
      if dy < 0 {
        if free(foot.x) { return result(.chase, nil, foot.x, toy.y - max(0, toyRadius)) }
        return result(.wait, nil, waitingX(), foot.y)
      }
      return result(.wait)
    }
    let available = eligible.filter { free($0.2) }.sorted {
      if $0.1.startsInMovePose != $1.1.startsInMovePose { return $0.1.startsInMovePose }
      let a = abs(foot.x - $0.2)
      let b = abs(foot.x - $1.2)
      if abs(a - b) > 1e-9 { return a < b }
      if $0.1.clipID != $1.1.clipID { return $0.1.clipID < $1.1.clipID }
      return $0.0 == facing && $1.0 != facing
    }
    if let (face, reach, x) = available.first {
      let near = abs(foot.x - x) <= config.positionToleranceBodies * bodyLength
      return result(
        near ? (face == facing ? .strike(reach.kind) : .turn) : .chase, reach.clipID, x, nil, face)
    }
    // Wait at a configurable 1–1.5 body lengths away, not on either seat.
    return result(.wait, nil, waitingX(), foot.y)
  }
  /// Paw samples are in screen coordinates; gravity is points/second². A
  /// prediction only schedules an action and never constitutes contact.
  public static func predictsContact(
    paw: [TimedPawPoint], toy: WorldPoint, velocity: WorldPoint, gravity: Double,
    combinedRadius: Double
  ) -> Bool {
    guard combinedRadius >= 0 else { return false }
    return paw.contains { sample in
      guard sample.time >= 0 else { return false }
      let x = toy.x + velocity.x * sample.time
      let y = toy.y + velocity.y * sample.time + gravity * sample.time * sample.time / 2
      return hypot(x - sample.position.x, y - sample.position.y) <= combinedRadius
    }
  }
  /// Prediction only: actual strikes still require a same-step swept contact.
  public static func predictsGroundContact(
    paw: [TimedPawPoint], foot: WorldPoint, ground: WorldPoint, velocity: WorldPoint,
    height: Double, verticalVelocity: Double, gravity: Double,
    horizontalRadius: Double, groundYTolerance: Double, heightTolerance: Double,
    centerHeightOffset: Double = 0
  ) -> Bool {
    guard horizontalRadius >= 0, groundYTolerance >= 0, heightTolerance >= 0 else { return false }
    return paw.contains { sample in
      let t = sample.time
      guard t >= 0 else { return false }
      let x = ground.x + velocity.x * t
      let y = ground.y + velocity.y * t
      let z = centerHeightOffset + max(0, height + verticalVelocity * t + gravity * t * t / 2)
      let pawHeight = sample.position.y - foot.y
      return abs(x - sample.position.x) <= horizontalRadius
        && abs(y - foot.y) <= groundYTolerance
        && abs(z - pawHeight) <= heightTolerance
    }
  }
  public static func velocityChange(
    for strike: ToyStrike, facing: Facing, config: ToyInteractionConfig
  ) -> WorldPoint? {
    guard let entry = config.impacts[strike.rawValue] else { return nil }
    let angle = entry.angleDegrees * .pi / 180
    let sign = facing == .right ? 1.0 : -1.0
    return WorldPoint(x: cos(angle) * entry.deltaV * sign, y: sin(angle) * entry.deltaV)
  }
}
public struct StrikeImpactGate: Sendable {
  private var consumed: Set<String> = []
  public init() {}
  public mutating func acceptContact(token: String) -> Bool { consumed.insert(token).inserted }
  public mutating func finish(token: String) { consumed.remove(token) }
}

/// State uses monotonic seconds supplied by the caller; fake clocks can cover
/// the same abandonment and probability boundaries without OS dependencies.
public struct ToyPursuitState: Sendable {
  public private(set) var startedAt: Double?, outsideSince: Double?, lastNearAt: Double?
  private var pausedAt: Double?
  public private(set) var nextReplanAt = 0.0, nextOpportunityAt = 0.0, nextStrikeAt = 0.0
  public init() {}
  public mutating func pause(now: Double) {
    if pausedAt == nil { pausedAt = now }
  }
  public mutating func resume(now: Double) {
    guard let pausedAt else { return }
    let elapsed = max(0, now - pausedAt)
    if let value = startedAt { startedAt = value + elapsed }
    if let value = lastNearAt { lastNearAt = value + elapsed }
    self.pausedAt = nil
  }
  public mutating func observe(
    now: Double, distanceBodies: Double, nearDistanceBodies: Double? = nil,
    config: ToyInteractionConfig
  ) -> String? {
    if startedAt == nil { startedAt = now }
    if (nearDistanceBodies ?? distanceBodies) <= config.chaseNearBodies { lastNearAt = now }
    if now - (lastNearAt ?? startedAt ?? now) >= config.chaseNoNearSeconds { return "no_near_20s" }
    return nil
  }
  public mutating func requestReplan() { nextReplanAt = 0 }
  public mutating func shouldReplan(now: Double, config: ToyInteractionConfig) -> Bool {
    guard now >= nextReplanAt else { return false }
    if nextReplanAt == 0 {
      nextReplanAt = now + config.chaseReplanSeconds
    } else {
      let missed = floor((now - nextReplanAt) / config.chaseReplanSeconds) + 1
      nextReplanAt += max(1, missed) * config.chaseReplanSeconds
    }
    return true
  }
  public mutating func shouldStrike(
    now: Double, predicted: Bool, eligibleDistanceBodies: Double?, random: Double,
    config: ToyInteractionConfig
  ) -> String? {
    guard now >= nextStrikeAt else { return nil }
    if predicted { return "prediction" }
    guard let d = eligibleDistanceBodies, d <= config.opportunityDistanceBodies,
      now >= nextOpportunityAt
    else { return nil }
    nextOpportunityAt = now + config.opportunityIntervalSeconds
    return random < config.opportunityProbability ? "opportunity" : nil
  }
  public mutating func resetChase() {
    startedAt = nil
    pausedAt = nil
    outsideSince = nil
    lastNearAt = nil
    nextReplanAt = 0
    nextOpportunityAt = 0
  }
  public mutating func strikeFinished(now: Double, config: ToyInteractionConfig) {
    nextStrikeAt = now + config.strikeCooldownSeconds
    resetChase()
  }
}
