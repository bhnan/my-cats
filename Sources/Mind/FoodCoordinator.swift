import Core
import Foundation
import PetPackKit

/// Food-specific personality defaults shared by every host and imported cat.
public struct FoodParameters: Equatable, Sendable {
  public let smellRadiusBodies: Double?
  public let preferredGait: String
  public let batTreatChance: Double
  public static func fromPersonality(_ personality: [String: PackJSON]) -> FoodParameters {
    let smell: Double?
    switch personality["smellRadiusBodies"] {
    case .number(let value): smell = value
    case .string("screen"): smell = nil
    default: smell = 6
    }
    let gait: String
    if case .string(let value) = personality["foodGait"] { gait = value } else { gait = "walk" }
    let chance: Double
    if case .number(let value) = personality["batTreatChance"] {
      chance = value
    } else {
      chance = 0
    }
    return FoodParameters(smellRadiusBodies: smell, preferredGait: gait, batTreatChance: chance)
  }
}

public struct FoodApproach: Equatable, Sendable {
  public let facing: Facing
  public let target: WorldPoint
  public let targetAfterBat: WorldPoint
  public init(
    foot: WorldPoint, bodyLength: Double, ground: WorldPoint, bounds: WorldRect,
    offsetBodies: Double
  ) {
    facing = foot.x <= ground.x ? .right : .left
    let sign = facing == .right ? 1.0 : -1.0
    let x = min(bounds.maxX, max(bounds.minX, ground.x - bodyLength * offsetBodies * sign))
    let y = min(bounds.maxY, max(bounds.minY, ground.y))
    target = WorldPoint(x: x, y: y)
    targetAfterBat = WorldPoint(
      x: min(bounds.maxX, max(bounds.minX, x + bodyLength * 0.5 * sign)), y: y)
  }
}

/// Plans food without depending on the renderer or physics. The host supplies
/// authored gait speeds and smell distances; TreatStore owns exclusive claims.
public struct FoodActor: Sendable {
  public let id: String
  public let foot: WorldPoint
  public let bodyLength: Double
  public let sleeping: Bool
  public let canEat: Bool
  public let canBeg: Bool
  /// nil means the whole screen, not zero.
  public let smellRadiusBodies: Double?
  public let gait: String
  public let speedPointsPerSecond: Double
  public let hunger: Double
  public init(
    id: String, foot: WorldPoint, bodyLength: Double, sleeping: Bool,
    canEat: Bool, canBeg: Bool, smellRadiusBodies: Double?, gait: String,
    speedPointsPerSecond: Double, hunger: Double
  ) {
    self.id = id
    self.foot = foot
    self.bodyLength = bodyLength
    self.sleeping = sleeping
    self.canEat = canEat
    self.canBeg = canBeg
    self.smellRadiusBodies = smellRadiusBodies
    self.gait = gait
    self.speedPointsPerSecond = speedPointsPerSecond
    self.hunger = hunger
  }
  /// Builds an eligible requester from a world actor and authored gait speeds.
  public static func candidate(
    actor: MindActor, personality: [String: PackJSON],
    gaitSpeeds: [String: Double]
  ) -> FoodActor? {
    guard let hunger = actor.needs?.hunger, hunger >= 0.15 else { return nil }
    let parameters = FoodParameters.fromPersonality(personality)
    let gait =
      actor.capabilities.contains("move." + parameters.preferredGait)
      ? parameters.preferredGait : "walk"
    guard let speed = gaitSpeeds[gait], speed.isFinite, speed > 0 else { return nil }
    return FoodActor(
      id: actor.id, foot: actor.foot, bodyLength: actor.bodyLength,
      sleeping: actor.state == "sleep",
      canEat: ["eat.in", "eat.loop", "eat.out"].allSatisfy(actor.capabilities.contains),
      canBeg: actor.capabilities.contains("beg"), smellRadiusBodies: parameters.smellRadiusBodies,
      gait: gait, speedPointsPerSecond: speed * actor.bodyLength, hunger: hunger)
  }
}
public struct FoodCoordinator: Sendable {
  public struct Assignment: Equatable, Sendable {
    public let actor: String
    public let treat: Int
    public let ground: WorldPoint
    public let gait: String
  }
  public enum ConsumeCommand: Equatable, Sendable {
    case play(actor: String, capability: String, duration: Double?)
    case ate(actor: String, treat: Int)
    case finished(actor: String)
  }
  private struct EatingRun: Sendable {
    enum Phase: Sendable { case intro, loop, outro }
    let treat: Int
    let duration: Double
    var phase: Phase
  }
  private var eatingRuns: [String: EatingRun] = [:]
  private var mousePosition: WorldPoint?
  private var mouseStillSince: Double?
  private var lastBeg: [String: Double] = [:]
  private var begConsumedForStillness = false
  public init() {}
  /// Allocate free treats by shortest estimated arrival across all eligible
  /// actor/treat pairs. Existing claims are never stolen.
  public mutating func assign(
    actors: [FoodActor], store: inout TreatStore,
    visibleTreats: [String: Set<Int>]? = nil
  ) -> [Assignment] {
    struct Candidate {
      let actor: FoodActor
      let treat: Int
      let ground: WorldPoint
      let seconds: Double
    }
    var candidates: [Candidate] = []
    for actor in actors
    where !actor.sleeping && actor.canEat && actor.bodyLength > 0
      && actor.speedPointsPerSecond.isFinite && actor.speedPointsPerSecond > 0
    {
      for treat in store.treats where treat.owner == nil && !treat.beingDragged {
        if let visibleTreats, visibleTreats[actor.id]?.contains(treat.id) != true { continue }
        let distance = hypot(actor.foot.x - treat.ground.x, actor.foot.y - treat.ground.y)
        guard actor.smellRadiusBodies.map({ distance <= $0 * actor.bodyLength }) ?? true else {
          continue
        }
        candidates.append(
          Candidate(
            actor: actor, treat: treat.id, ground: treat.ground,
            seconds: distance / actor.speedPointsPerSecond))
      }
    }
    candidates.sort {
      if $0.seconds != $1.seconds { return $0.seconds < $1.seconds }
      if $0.treat != $1.treat { return $0.treat < $1.treat }
      return $0.actor.id < $1.actor.id
    }
    var assignedActors: Set<String> = []
    var result: [Assignment] = []
    for candidate in candidates where !assignedActors.contains(candidate.actor.id) {
      guard store.claim(candidate.treat, actor: candidate.actor.id) != nil else { continue }
      assignedActors.insert(candidate.actor.id)
      result.append(
        Assignment(
          actor: candidate.actor.id, treat: candidate.treat,
          ground: candidate.ground, gait: candidate.actor.gait))
    }
    return result
  }
  /// Called only after the cat reached its claimed treat. Animation completion
  /// is acknowledged by the host, so slow clips cannot be mistaken for done.
  public mutating func beginConsume(actor: String, treat: Int, duration: Double, store: TreatStore)
    -> ConsumeCommand?
  {
    guard duration.isFinite, duration > 0, eatingRuns[actor] == nil,
      store.treats.contains(where: { $0.id == treat && $0.owner == actor })
    else { return nil }
    eatingRuns[actor] = EatingRun(treat: treat, duration: duration, phase: .intro)
    return .play(actor: actor, capability: "eat.in", duration: nil)
  }
  public mutating func animationFinished(
    actor: String, capability: String, now: Double,
    store: inout TreatStore
  ) -> ConsumeCommand? {
    guard var run = eatingRuns[actor] else { return nil }
    switch (run.phase, capability) {
    case (.intro, "eat.in"):
      guard store.startEating(run.treat, actor: actor, at: now, duration: run.duration) != nil
      else {
        eatingRuns[actor] = nil
        return nil
      }
      run.phase = .loop
      eatingRuns[actor] = run
      return .play(actor: actor, capability: "eat.loop", duration: run.duration)
    case (.outro, "eat.out"):
      eatingRuns[actor] = nil
      return .finished(actor: actor)
    default: return nil
    }
  }
  /// Apply the returned ate event to the needs model exactly once.
  public mutating func advanceConsumption(now: Double, store: inout TreatStore) -> [ConsumeCommand]
  {
    var commands: [ConsumeCommand] = []
    for event in store.advance(to: now) {
      guard case .completed(let id, let actor) = event, var run = eatingRuns[actor],
        run.treat == id, run.phase == .loop
      else { continue }
      run.phase = .outro
      eatingRuns[actor] = run
      commands.append(.ate(actor: actor, treat: id))
      commands.append(.play(actor: actor, capability: "eat.out", duration: nil))
    }
    return commands
  }
  /// Lift or hold cancels the eating run and leaves the treat on the ground.
  public mutating func cancelConsumption(actor: String, store: inout TreatStore) {
    eatingRuns[actor] = nil
    _ = store.release(actor: actor)
  }
  /// Returns the first eligible actor. The caller must call committedBeg only
  /// after the behavior is actually accepted by the priority scheduler.
  public mutating func observePointer(now: Double, mouse: WorldPoint) {
    guard now.isFinite, mouse.x.isFinite, mouse.y.isFinite else { return }
    if let previous = mousePosition, mouse == previous {
      if mouseStillSince == nil { mouseStillSince = now }
    } else {
      mouseStillSince = now
      mousePosition = mouse
      begConsumedForStillness = false
    }
  }
  public mutating func observeBeg(now: Double, mouse: WorldPoint, actors: [FoodActor]) -> String? {
    guard now.isFinite, mouse.x.isFinite, mouse.y.isFinite else { return nil }
    observePointer(now: now, mouse: mouse)
    guard !begConsumedForStillness, let start = mouseStillSince, now - start >= 2 else { return nil }
    return actors.filter { a in
      !a.sleeping && a.canBeg && a.hunger >= 0.7 && a.bodyLength > 0
        && now - lastBeg[a.id, default: -.infinity] >= 120
        && hypot(mouse.x - a.foot.x, mouse.y - a.foot.y) <= 3 * a.bodyLength
    }.sorted { $0.id < $1.id }.first?.id
  }
  public mutating func committedBeg(actor: String, at now: Double) {
    lastBeg[actor] = now
    begConsumedForStillness = true
  }
}

/// Provisional bite timing and approach geometry, replaceable without code.
public struct FoodBehaviorConfig: Codable, Sendable {
  public let format: String
  public let defaultEatingSeconds: Double
  public let eatingSeconds: [String: Double]
  public let approachOffsetBodies: Double
  public let slideDurationSeconds: Double
  public init(
    format: String = "mycats.food-behavior/1", defaultEatingSeconds: Double = 3,
    eatingSeconds: [String: Double] = [:], approachOffsetBodies: Double = 0.3,
    slideDurationSeconds: Double = 0.25
  ) {
    self.format = format
    self.defaultEatingSeconds = defaultEatingSeconds
    self.eatingSeconds = eatingSeconds
    self.approachOffsetBodies = approachOffsetBodies
    self.slideDurationSeconds = slideDurationSeconds
  }
  public func validate() -> Bool {
    format == "mycats.food-behavior/1" && defaultEatingSeconds.isFinite && defaultEatingSeconds > 0
      && approachOffsetBodies.isFinite && approachOffsetBodies >= 0
      && slideDurationSeconds.isFinite && slideDurationSeconds > 0
      && eatingSeconds.values.allSatisfy { $0.isFinite && $0 > 0 }
  }
}
