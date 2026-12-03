import Core
import Foundation

public enum ActivityLevel: String, Sendable {
  case low, medium, high
  public var relocationRange: ClosedRange<Double> {
    switch self {
    case .low: return 300...600
    case .medium: return 180...360
    case .high: return 60...180
    }
  }
}
public struct ClaimedFood: Sendable {
  public var id: Int
  public var point: WorldPoint
  public var duration: Double
  public init(id: Int, point: WorldPoint, duration: Double) {
    self.id = id
    self.point = point
    self.duration = duration
  }
}
public struct MindActor: Sendable {
  public var id: String, tags: Set<String>, capabilities: Set<String>, state: String
  public var stateFlags: Set<String>
  public var states: Set<String> { stateFlags.union([state]) }
  public var foot: WorldPoint, bodyLength: Double, personality: [String: Double],
    movementBounds: WorldRect?, footprint: WorldRect?
  public var facing: Facing, folderFootprints: [String: WorldRect]
  public var needs: NeedsState?
  /// Current cursor in screen points, supplied by the host for v2 attention.
  public var cursor: WorldPoint?
  public var claimedFood: ClaimedFood?
  public init(
    id: String, tags: Set<String> = [], capabilities: Set<String>, state: String = "idle",
    stateFlags: Set<String> = [], foot: WorldPoint, bodyLength: Double,
    personality: [String: Double] = [:], movementBounds: WorldRect? = nil,
    footprint: WorldRect? = nil, facing: Facing = .right,
    folderFootprints: [String: WorldRect] = [:], needs: NeedsState? = nil,
    cursor: WorldPoint? = nil, claimedFood: ClaimedFood? = nil
  ) {
    self.id = id
    self.tags = tags
    self.capabilities = capabilities
    self.state = state
    self.stateFlags = stateFlags
    self.foot = foot
    self.bodyLength = bodyLength
    self.personality = personality
    self.movementBounds = movementBounds
    self.footprint = footprint
    self.facing = facing
    self.folderFootprints = folderFootprints
    self.needs = needs
    self.cursor = cursor
    self.claimedFood = claimedFood
  }
}
public enum MindAction: Equatable, Sendable {
  case go(WorldPoint)
  case goWithGait(WorldPoint, String)
  case pose(String)
  case face(String)
  case play(capability: String, count: Int?, duration: Double?, until: String?)
  case effect(String)
  case chase(String)
  case strike(String)
  case consume(treat: Int, duration: Double)
  case cancel
  /// Discard queued host work without changing the currently displayed pose.
  case cancelPreservingPose
}
public struct MindCommand: Equatable, Sendable {
  public var token: Int, actor: String, action: MindAction
  public init(token: Int, actor: String, action: MindAction) {
    self.token = token
    self.actor = actor
    self.action = action
  }
}
public struct MindFeedback: Sendable {
  public var token: Int, success: Bool
  public init(token: Int, success: Bool) {
    self.token = token
    self.success = success
  }
}
public struct MindLog: Equatable, Sendable {
  public var time: Double, actor: String, script: String, event: String
}
struct Generator {
  var state: UInt64
  mutating func next() -> Double {
    state ^= state << 13
    state ^= state >> 7
    state ^= state << 17
    return Double(state >> 11) / Double(UInt64(1) << 53)
  }
  mutating func range(_ lower: Double, _ upper: Double) -> Double {
    lower + (upper - lower) * next()
  }
}
/// One immutable decision snapshot and independently sampled random control.
public struct LandingDecision: Sendable {
  public let actor: String, mode: String, point: WorldPoint, candidates: [WorldPoint],
    window: WorldWindow?, overlap: Double?, controlSamples: [Double]
}
public enum LandingPicker {
  /// Candidates intersecting the current foreground window are penalized by
  /// the covered fraction of the actor's visible resting footprint.
  public static func score(
    _ point: WorldPoint, bounds: WorldRect, bodyLength: Double, others: [MindActor],
    frontWindow: WorldRect? = nil, footprint: WorldRect? = nil
  ) -> Double {
    let edge = min(
      point.x - bounds.minX, bounds.maxX - point.x, point.y - bounds.minY, bounds.maxY - point.y)
    var score = min(1, max(0, edge / max(1, bodyLength)))
    for other in others {
      let d = hypot(point.x - other.foot.x, point.y - other.foot.y)
      if d < (bodyLength + other.bodyLength) / 2 { score -= 2 }
    }
    if let frontWindow {
      let local =
        footprint
        ?? WorldRect(minX: -bodyLength / 2, minY: 0, maxX: bodyLength / 2, maxY: bodyLength)
      let actor = local.offsetBy(x: point.x, y: point.y)
      if actor.area > 0 { score -= actor.intersectionArea(frontWindow) / actor.area }
    }
    return score
  }
}
final class Node {
  let step: ScriptStep
  var start: Double?, sampledDuration: Double?, token: Int?, children: [Node]?, index = 0,
    iteration = 0, done = false, repeatStart: Double?
  init(_ step: ScriptStep) { self.step = step }
}
final class Run {
  let script: ScriptDefinition, actor: String, objectTarget: WorldPoint?, objectFacing: Facing?
  let folderRestUntilRelocation: Bool
  var nodes: [Node], index = 0, cancelling = false
  var pendingReaction: String?, cancelSent = false, preserveSleep = false
  init(
    _ script: ScriptDefinition, _ actor: String, objectTarget: WorldPoint? = nil,
    objectFacing: Facing? = nil, folderRestUntilRelocation: Bool = false
  ) {
    self.script = script
    self.actor = actor
    self.objectTarget = objectTarget
    self.objectFacing = objectFacing
    self.folderRestUntilRelocation = folderRestUntilRelocation
    nodes = script.steps.map(Node.init)
  }
  func cancel(reaction: String?, preserveSleep: Bool, preserveMovementPose: Bool = false) {
    guard !cancelling else {
      if let reaction { pendingReaction = reaction }
      return
    }
    cancelling = true
    pendingReaction = reaction
    self.preserveSleep = preserveSleep
    index = 0
    nodes =
      preserveSleep
      ? []
      : (script.onCancel ?? (preserveMovementPose ? [] : [ScriptStep(kind: .pose, value: "rest", timeoutSec: 30)])).map(Node.init)
  }
}
/// Pure deterministic scheduling and execution; callers supply world snapshots and command completions.
public final class ScriptEngine {
  public internal(set) var scripts: [ScriptDefinition]
  public internal(set) var activity: ActivityLevel
  public let bounds: WorldRect
  let automatic: Bool
  var worldSnapshot: WorldSnapshot?
  var actorWorldSnapshots: [String: WorldSnapshot] = [:]
  var actorVisibleIDs: [String: Set<String>] = [:]
  var needsTracker = NeedsTracker()
  public internal(set) var history: [MindLog] = []
  public var onLandingDecision: ((LandingDecision) -> Void)?
  /// Optional host callback at the instant autonomous cleanup has finished.
  /// It refreshes approach estimates against the actors' actual Body state.
  public var onSocialReady: ((ScriptDefinition) -> [String: Double]?)?
  public var landingControlSampleCount = 0
  var active: [String: Run] = [:], lastStarted: [String: Double] = [:],
    nextRelocation: [String: Double] = [:]
  var rhythmParameters: [String: NeedsParameters] = [:], nextGroom: [String: Double] = [:]
  var relocationSources: [String: String] = [:]
  var folderConsideredDeadline: [String: Double] = [:]
  public func takeRelocationSource(actor: String) -> String {
    relocationSources.removeValue(forKey: actor) ?? "unknown"
  }
  var sleepDeadline: [String: Double] = [:], nextSleep: [String: Double] = [:]
  var feedback: [Int: Bool] = [:], rng: Generator, nextToken = 0, petting: Set<String> = []
  var pending: [String: String] = [:]
  var parkourRecovery: Set<String> = []
  var handling: Set<String> = []
  var handlingCleanup: [String: [ScriptStep]] = [:]
  var afterHandlingCleanup: [String: String] = [:]
  var lastAttention: [String: Double] = [:]
  var lastCursorAttention: [String: Double] = [:]
  var lastCompanionRequest: [String: Double] = [:]
  var pendingObject: [String: (point: WorldPoint, facing: Facing?, timeout: Double?, safeReturn: WorldPoint?, relocation: Bool)] = [:]
  var socialPending:
    (
      script: ScriptDefinition, cast: [String: String], estimates: [String: Double],
      capabilities: [String: Set<String>]
    )?
  var socialRun: SocialExecution?
  var socialReserved: Set<String> = []
  var socialID: String?

  public init(
    library: ScriptLibrary, activity: ActivityLevel = .low, bounds: WorldRect, seed: UInt64 = 42,
    automatic: Bool = true
  ) {
    scripts = Self.supportedScripts(library)
    self.activity = activity
    self.bounds = bounds
    self.automatic = automatic
    rng = Generator(state: seed == 0 ? 1 : seed)
  }
  static func supportedScripts(_ library: ScriptLibrary) -> [ScriptDefinition] {
    func supported(_ steps: [ScriptStep], toy: Bool) -> Bool {
      steps.allSatisfy {
        $0.kind != .joint && ![.route, .flee].contains($0.kind)
          && !($0.kind == .goto && ["hideSpot", "platform"].contains($0.value ?? ""))
          && (toy || ![.chase, .strike].contains($0.kind))
          && supported($0.steps ?? [], toy: toy)
      }
    }
    return library.scripts.filter {
      !$0.unavailableInN4 && supported($0.steps, toy: $0.kind == .toy)
        && supported($0.onCancel ?? [], toy: $0.kind == .toy)
        && [.autonomous, .reaction, .toy, .object].contains($0.kind)
    }.map { script in
      var script = script
      script.steps = ScriptStep.expandFood(script.steps)
      if let cancel = script.onCancel { script.onCancel = ScriptStep.expandFood(cancel) }
      return script
    }
  }
  /// New runs use the new library; existing runs retain their immutable script.
  public func replaceLibrary(_ library: ScriptLibrary) { scripts = Self.supportedScripts(library) }
  /// Apply an activity change immediately, re-planning future relocation deadlines.
  public func setActivity(_ level: ActivityLevel, at now: Double) {
    activity = level
    let range = level.relocationRange
    for id in Array(nextRelocation.keys) {
      nextRelocation[id] = now + rng.range(range.lowerBound, range.upperBound)
    }
  }
  /// Replaces the immutable snapshot only; existing movement is not cancelled.
  public func updateWorldSnapshot(_ snapshot: WorldSnapshot) { worldSnapshot = snapshot }
  /// Host supplies only the part of the world visible to this actor.
  public func updateActorWorldSnapshot(
    _ snapshot: WorldSnapshot, actor: String, visibleActorIDs: Set<String>
  ) {
    actorWorldSnapshots[actor] = snapshot
    actorVisibleIDs[actor] = visibleActorIDs
  }
  /// The host sends immutable observations; registration does not reset an existing state.
  public func registerNeeds(actor: String, parameters: NeedsParameters, at now: Double) {
    needsTracker.register(actor, parameters: parameters, at: now)
    if rhythmParameters[actor] == nil { rhythmParameters[actor] = parameters }
  }
  public func observeNeeds(actor: String, at now: Double, observation: NeedsTracker.Observation) {
    needsTracker.observe(actor, at: now, observation: observation)
  }
  public func needsState(actor: String) -> NeedsState? { needsTracker.state(for: actor) }
  public func recordNeedsEvent(actor: String, event: NeedsState.Event) {
    needsTracker.apply(event, to: actor)
  }

  /// Includes a fright queued during another script's safe cleanup so quick
  /// controls cannot appear actionable between the event and reservation.
  public func isStartlePendingOrActive(actor: String) -> Bool {
    pending[actor]?.hasPrefix("__startle_") == true
      || active[actor]?.script.id.hasPrefix("__startle_") == true
      || active[actor]?.pendingReaction?.hasPrefix("__startle_") == true
  }
  public var reservations: [String: String] {
    var result = active.mapValues { $0.script.id }
    if let id = socialID { for actor in socialReserved { result[actor] = id } }
    for actor in handling { result[actor] = "__handling" }
    for actor in parkourRecovery { result[actor] = "__parkour_recovery" }
    return result
  }
  public func deliver(_ items: [MindFeedback]) {
    for item in items { feedback[item.token] = item.success }
  }
  func log(_ time: Double, _ actor: String, _ id: String, _ event: String) {
    history.append(MindLog(time: time, actor: actor, script: id, event: event))
  }
  func key(_ actor: String, _ script: String) -> String { actor + "\u{1f}" + script }
  public func isHandling(actor: String) -> Bool { handling.contains(actor) }
  /// Toy scripts may preempt autonomous activity, but never a reaction or a
  /// reserved social interaction. Sleeping actors are ignored unless touched.
  @discardableResult public func requestToy(
    scriptID: String, actor: MindActor, at time: Double, directContact: Bool = false
  ) -> Bool {
    guard !handling.contains(actor.id), actor.state != "sleep" || directContact,
      !socialReserved.contains(actor.id),
      pending[actor.id] == nil,
      let script = scripts.first(where: { $0.id == scriptID && $0.kind == .toy }),
      matches(script, actor, time)
    else { return false }
    if let run = active[actor.id] {
      guard [.autonomous, .object].contains(run.script.kind), !run.cancelling else { return false }
      run.cancel(reaction: scriptID, preserveSleep: false)
      log(time, actor.id, run.script.id, "preempted by toy \(scriptID)")
    } else {
      pending[actor.id] = scriptID
    }
    return true
  }
  /// One folder-candidate draw per due relocation; no independent folder timer.
  public func shouldConsiderFolderDestination(actor: MindActor, at now: Double) -> Bool {
    guard automatic, actor.state != "sleep", canRequestObject(actor: actor.id),
      let due = nextRelocation[actor.id], now >= due,
      folderConsideredDeadline[actor.id] != due else { return false }
    folderConsideredDeadline[actor.id] = due
    // Draw between the folder and the other §5.2 destination categories.
    return rng.next() < 0.65
  }
  public func isRelocationArrival(actor: String, point: WorldPoint) -> Bool {
    guard let run = active[actor], !run.cancelling else { return false }
    if run.script.id == "relocate" { return true }
    return run.folderRestUntilRelocation && run.objectTarget == point && run.index == 0
  }
  public func canRequestObject(actor: String) -> Bool {
    guard !handling.contains(actor), !parkourRecovery.contains(actor),
      !socialReserved.contains(actor), pending[actor] == nil
    else {
      return false
    }
    guard let run = active[actor] else { return true }
    return run.script.kind == .autonomous && !run.cancelling
  }
  /// If direct handling interrupts an edge-folder script, return to the
  /// ordinary all-pose safe area before resuming autonomous activity.
  @discardableResult public func requestFolderSafetyRetreat(
    actor: MindActor, destination: WorldPoint, at now: Double
  ) -> Bool {
    guard canRequestObject(actor: actor.id) else { return false }
    let id = "__folder_safety_" + actor.id
    let script = ScriptDefinition(format: "mycats.scripts/2", id: id, kind: .reaction,
      cast: ["cat": ScriptCast()], score: .init(weight: 1),
      steps: [.init(kind: .goto, point: destination, timeoutSec: 180)])
    scripts.removeAll { $0.id == id }
    scripts.append(script)
    if let run = active[actor.id] {
      run.cancel(reaction: id, preserveSleep: false)
    } else { pending[actor.id] = id }
    log(now, actor.id, id, "return to normal bounds after folder")
    return true
  }
  /// A cursor stalk reserves one actor and uses the ordinary cancellation and
  /// Body feedback paths. The cursor is only observed; it is never moved.
  @discardableResult public func requestCursorStalk(
    actor: MindActor, target: WorldPoint, at now: Double
  ) -> Bool {
    guard canRequestObject(actor: actor.id), actor.state != "sleep",
      actor.states.isDisjoint(with: ["held", "startled", "hiding", "parkour", "joint"]),
      (actor.needs?.play ?? 0) >= 0.6, actor.bodyLength > 0,
      ["stalk.in", "move.stalk", "stalk.strike"].allSatisfy(actor.capabilities.contains),
      target.x.isFinite, target.y.isFinite
    else { return false }
    let dx = actor.foot.x - target.x
    let dy = actor.foot.y - target.y
    let distance = hypot(dx, dy)
    guard distance <= 5 * actor.bodyLength else { return false }
    let b = actor.movementBounds ?? bounds
    var steps: [ScriptStep] = [
      .init(kind: .face, value: target.x < actor.foot.x ? "left" : "right"),
      .init(kind: .play, value: "stalk.in", count: 1),
    ]
    if distance > 1.2 * actor.bodyLength {
      // Use a little margin inside the required distance after clamping.
      let factor = 1.1 * actor.bodyLength / distance
      let point = WorldPoint(
        x: min(b.maxX, max(b.minX, target.x + dx * factor)),
        y: min(b.maxY, max(b.minY, target.y + dy * factor)))
      guard hypot(point.x - target.x, point.y - target.y) <= 1.2 * actor.bodyLength else {
        return false
      }
      steps.append(.init(kind: .goto, point: point, timeoutSec: 240, gait: "stalk"))
    }
    // A slope-limited detour may approach from the opposite side; make the
    // strike face the fixed cursor target after the gait has stopped.
    steps.append(.init(kind: .face, value: target.x < actor.foot.x ? "left" : "right"))
    steps.append(.init(kind: .play, value: "stalk.strike", count: 1))
    let id = "__cursor_stalk_" + actor.id
    let script = ScriptDefinition(
      format: "mycats.scripts/2", id: id, kind: .toy,
      cast: ["cat": ScriptCast()], score: .init(weight: 1), steps: steps)
    scripts.removeAll { $0.id == id }
    scripts.append(script)
    if let run = active[actor.id] {
      run.cancel(reaction: id, preserveSleep: false, preserveMovementPose: true)
    } else {
      pending[actor.id] = id
    }
    log(now, actor.id, id, "cursor stalk target=\(target)")
    return true
  }
  /// Follow an ambushed companion for four seconds using the ordinary toy
  /// priority channel. The host replans against the live companion position.
  @discardableResult public func requestAmbushChase(
    actor: MindActor, victim: String, at now: Double
  ) -> Bool {
    guard actor.id != victim, canRequestObject(actor: actor.id), actor.state != "sleep",
      actor.capabilities.contains("move.run")
    else { return false }
    let id = "__ambush_chase_" + actor.id
    let script = ScriptDefinition(
      format: "mycats.scripts/2", id: id, kind: .toy,
      cast: ["cat": ScriptCast()], score: .init(weight: 1),
      steps: [.init(kind: .chase, value: "actor:" + victim, timeoutSec: 30)])
    scripts.removeAll { $0.id == id }
    scripts.append(script)
    if let run = active[actor.id] {
      run.cancel(reaction: id, preserveSleep: false)
    } else {
      pending[actor.id] = id
    }
    log(now, actor.id, id, "ambush chase victim=" + victim)
    return true
  }
  @discardableResult public func requestCompanion(
    actor: MindActor, companion: MindActor, at now: Double
  ) -> Bool {
    guard !handling.contains(actor.id), actor.id != companion.id, actor.state != "sleep",
      (actor.needs?.social ?? 0) >= 0.6,
      !socialReserved.contains(actor.id), pending[actor.id] == nil,
      now - lastCompanionRequest[actor.id, default: -.infinity] >= 8
    else { return false }
    let meanLength = (actor.bodyLength + companion.bodyLength) / 2
    guard meanLength > 0,
      hypot(actor.foot.x - companion.foot.x, actor.foot.y - companion.foot.y) > 1.5 * meanLength
    else { return false }
    if let run = active[actor.id], run.script.kind != .autonomous || run.cancelling { return false }
    let bounds = actor.movementBounds ?? self.bounds
    let x = companion.foot.x + (actor.foot.x < companion.foot.x ? -meanLength : meanLength)
    let point = WorldPoint(
      x: min(bounds.maxX, max(bounds.minX, x)),
      y: min(bounds.maxY, max(bounds.minY, companion.foot.y)))
    let id = "__find_companion_" + actor.id
    let script = ScriptDefinition(
      format: "mycats.scripts/2", id: id, kind: .autonomous,
      cast: ["cat": ScriptCast()], score: ScriptScore(weight: 1),
      steps: [ScriptStep(kind: .goto, point: point, timeoutSec: 240)])
    scripts.removeAll { $0.id == id }
    scripts.append(script)
    if let run = active[actor.id] {
      run.cancel(reaction: id, preserveSleep: false)
    } else {
      pending[actor.id] = id
    }
    lastCompanionRequest[actor.id] = now
    log(now, actor.id, id, "request companion=" + companion.id)
    return true
  }
  /// Test driver: request exactly one real relocate when an actor is idle.
  @discardableResult public func requestRelocation(actor: String) -> Bool {
    guard !handling.contains(actor), active[actor] == nil, pending[actor] == nil,
      !socialReserved.contains(actor),
      scripts.contains(where: { $0.id == "relocate" && $0.kind == .autonomous })
    else { return false }
    pending[actor] = "relocate"
    return true
  }
  public func canForgetActor(_ actor: String) -> Bool {
    !socialReserved.contains(actor) && !handling.contains(actor)
  }
  /// Hide or reload an actor only when it is not reserved by a joint scene.
  @discardableResult public func forgetActor(_ actor: String) -> Bool {
    guard !socialReserved.contains(actor), !handling.contains(actor) else { return false }
    active.removeValue(forKey: actor)
    pending.removeValue(forKey: actor)
    pendingObject.removeValue(forKey: actor)
    nextRelocation.removeValue(forKey: actor)
    petting.remove(actor)
    return true
  }
  public func isScheduled(actor: String, scriptID: String) -> Bool {
    active[actor].map { $0.script.id == scriptID || $0.pendingReaction == scriptID } == true
      || pending[actor] == scriptID
  }
  @discardableResult public func requestObject(
    scriptID: String, actor: MindActor, point: WorldPoint, facing: Facing?,
    arrivalTimeout: Double? = nil, at time: Double, asRelocation: Bool = false
  ) -> Bool {
    guard !socialReserved.contains(actor.id), pending[actor.id] == nil,
      let script = scripts.first(where: { $0.id == scriptID && $0.kind == .object }),
      matches(script, actor, time)
    else { return false }
    if asRelocation {
      guard let due = nextRelocation[actor.id], time >= due else { return false }
    }
    let safeReturn: WorldPoint?
    if let normal = actor.movementBounds, !normal.contains(point) {
      safeReturn = WorldPoint(x: min(normal.maxX, max(normal.minX, point.x)),
                              y: min(normal.maxY, max(normal.minY, point.y)))
    } else { safeReturn = nil }
    if let run = active[actor.id] {
      guard run.script.kind == .autonomous, !run.cancelling else { return false }
      pendingObject[actor.id] = (point, facing, arrivalTimeout, safeReturn, asRelocation)
      run.cancel(reaction: scriptID, preserveSleep: false)
      log(time, actor.id, run.script.id, "preempted by object \(scriptID)")
    } else {
      pendingObject[actor.id] = (point, facing, arrivalTimeout, safeReturn, asRelocation)
      pending[actor.id] = scriptID
    }
    if asRelocation {
      let r = activity.relocationRange
      nextRelocation[actor.id] = time + rng.range(r.lowerBound, r.upperBound)
      relocationSources[actor.id] = "folder"
    }
    return true
  }
  /// Recover only the affected actor after a Body/command failure.
  public func resetFailedActor(_ actor: String, at time: Double) {
    if socialReserved.contains(actor) {
      _ = socialRun?.interrupt(reason: "actor error \(actor)", at: time)
      socialReserved.remove(actor)
    }
    active.removeValue(forKey: actor)
    pending.removeValue(forKey: actor)
    pendingObject.removeValue(forKey: actor)
    handling.remove(actor)
    handlingCleanup.removeValue(forKey: actor)
    afterHandlingCleanup.removeValue(forKey: actor)
    parkourRecovery.remove(actor)
    petting.remove(actor)
  }
  /// Remove the pending/active script for a toy that has disappeared.
  public func cancelToy(named name: String, at time: Double) {
    let id = "toy_" + name
    for actor in Array(pending.keys) where pending[actor] == id {
      pending.removeValue(forKey: actor)
    }
    for (actor, run) in active {
      if run.pendingReaction == id { run.pendingReaction = nil }
      if run.script.id == id && run.script.kind == .toy {
        run.cancel(reaction: nil, preserveSleep: false)
        log(time, actor, id, "toy removed: \(name)")
      }
    }
  }
  public func cancelObject(actor: String, scriptID: String, at time: Double, reason: String) {
    pendingObject.removeValue(forKey: actor)
    if pending[actor] == scriptID { pending.removeValue(forKey: actor) }
    guard let run = active[actor] else { return }
    if run.pendingReaction == scriptID { run.pendingReaction = nil }
    if run.script.id == scriptID && run.script.kind == .object {
      run.cancel(reaction: nil, preserveSleep: false)
      log(time, actor, scriptID, "object invalidated: \(reason)")
    }
  }
  func matches(
    _ script: ScriptDefinition, _ actor: MindActor, _ now: Double, ignoreCooldown: Bool = false
  ) -> Bool {
    guard script.cast.count == 1, let (slot, cast) = script.cast.first,
      Set(cast.needs).isSubset(of: actor.capabilities), Set(cast.tags).isSubset(of: actor.tags),
      script.when.matches(actor: actor)
    else { return false }
    func needsFood(_ steps: [ScriptStep]) -> Bool {
      steps.contains {
        $0.kind == .consume || ($0.kind == .goto && $0.value == "treat")
          || needsFood($0.steps ?? [])
      }
    }
    if needsFood(script.steps) && actor.claimedFood == nil { return false }
    if !script.when.all.allSatisfy({ actor.states.contains($0) })
      || !(script.when.actors?[slot] ?? []).allSatisfy({ actor.states.contains($0) })
      || (script.when.notActors?[slot] ?? []).contains(where: { actor.states.contains($0) })
    {
      return false
    }
    if !ignoreCooldown, let t = lastStarted[key(actor.id, script.id)],
      now - t < script.score.cooldownMin * 60
    {
      return false
    }
    if script.id == "relocate", now < nextRelocation[actor.id, default: Double.infinity] {
      return false
    }
    if script.id == "groom", now < nextGroom[actor.id, default: -.infinity] {
      return false
    }
    if actor.needs != nil, ["sleep", "folder_nap"].contains(script.id),
      actor.state != "sleep",
      ((actor.needs?.energy ?? 1) > 0.4 || now < nextSleep[actor.id, default: -.infinity])
    { return false }
    if actor.needs == nil, script.id == "sleep",
      nextRelocation[actor.id, default: now + 1000] - now < 130
    { return false }
    return true
  }
  func start(
    _ script: ScriptDefinition, _ actor: MindActor, _ now: Double, sleepPet: Bool = false
  ) {
    let target = script.kind == .object ? pendingObject.removeValue(forKey: actor.id) : nil
    var executable = script
    func range(_ values: [Double]?, fallback: ClosedRange<Double>) -> ClosedRange<Double> {
      guard let v = values, v.count == 2, v.allSatisfy({ $0.isFinite && $0 > 0 }), v[0] <= v[1]
      else { return fallback }
      return v[0]...v[1]
    }
    if actor.needs != nil, script.id == "groom",
      let i = executable.steps.firstIndex(where: { $0.kind == .play && $0.value == "selfcare" })
    {
      let r = range(rhythmParameters[actor.id]?.groom?.durationSec, fallback: 15...40)
      executable.steps[i].durationSec = rng.range(r.lowerBound, r.upperBound)
      executable.steps[i].durationMin = nil
      executable.steps[i].durationMax = nil
      executable.steps[i].count = nil
      executable.steps[i].timeoutSec = max(executable.steps[i].timeoutSec, r.upperBound + 30)
    }
    if actor.needs != nil, ["sleep", "folder_nap"].contains(script.id),
      let i = executable.steps.firstIndex(where: { $0.kind == .play && $0.value == "sleep" })
    {
      let r = range(rhythmParameters[actor.id]?.sleep?.durationMin, fallback: 10...25)
      executable.steps[i].durationMin = r.lowerBound * 60
      executable.steps[i].durationMax = r.upperBound * 60
      executable.steps[i].timeoutSec = r.upperBound * 60 + 30
    }
    if let timeout = target?.timeout,
      let i = executable.steps.firstIndex(where: { $0.kind == .goto && $0.value == "object" })
    {
      executable.steps[i].timeoutSec = timeout
    }
    if target?.relocation == true {
      // The folder is the rest destination, not a separate short activity.
      executable.onCancel = [.init(kind: .pose, value: "rest", timeoutSec: 30)]
      for i in executable.steps.indices where executable.steps[i].kind == .wait && executable.steps[i].value == "timer" {
        executable.steps[i].timeoutSec = max(3600, executable.steps[i].timeoutSec)
      }
      if script.id == "folder_nap" {
        // A finished 10–25 minute nap returns to sitting while this remains
        // the cat's rest location; it must not sleep until the next move.
        executable.steps.append(.init(kind: .pose, value: "rest", timeoutSec: 60))
        executable.steps.append(.init(kind: .wait, value: "timer", timeoutSec: 3600, durationSec: 0))
      }
    }
    if let safe = target?.safeReturn {
      let retreat = ScriptStep(kind: .goto, point: safe, timeoutSec: 180)
      if target?.relocation != true { executable.steps.append(retreat) }
      executable.onCancel = (executable.onCancel ?? []) + [retreat]
    }
    let run = Run(executable, actor.id, objectTarget: target?.point, objectFacing: target?.facing,
      folderRestUntilRelocation: target?.relocation == true)
    if sleepPet {
      run.nodes = [
        Node(ScriptStep(kind: .effect, value: "hearts")),
        Node(ScriptStep(kind: .wait, value: "petEnd", timeoutSec: 600)),
      ]
    }
    active[actor.id] = run
    lastStarted[key(actor.id, script.id)] = now
    if script.id == "relocate" {
      let r = activity.relocationRange
      nextRelocation[actor.id] = now + rng.range(r.lowerBound, max(r.lowerBound, r.upperBound - 30))
    }
    log(now, actor.id, script.id, "start")
  }
  func landing(_ mode: String, _ actor: MindActor, _ actors: [MindActor], now: Double = 0) -> WorldPoint? {
    let worldSnapshot = actorWorldSnapshots[actor.id] ?? self.worldSnapshot
    let actors =
      actorVisibleIDs[actor.id].map { ids in actors.filter { ids.contains($0.id) } } ?? actors
    var best: WorldPoint?
    var bestScore = -Double.infinity
    var candidates: [WorldPoint] = []
    let bounds = actor.movementBounds ?? self.bounds
    if mode == "relocate", actor.needs != nil {
      let snapshot = worldSnapshot ?? WorldSnapshot(
        available: bounds, frontWindow: nil, folders: [], foldersAuthorized: false)
      // Folder destinations are considered by ObjectCoordinator at this same
      // relocation deadline, with real pose footprints and a reservation. Do
      // not select an unreserved generic folder point as an ordinary landing.
      let ordinarySnapshot = WorldSnapshot(
        available: snapshot.available, frontWindow: snapshot.frontWindow, folders: [],
        foldersAuthorized: snapshot.foldersAuthorized, windows: snapshot.windows)
      let footprint = actor.footprint ?? WorldRect(
        minX: -actor.bodyLength / 2, minY: 0, maxX: actor.bodyLength / 2, maxY: actor.bodyLength)
      let usable = WorldRect(
        minX: max(bounds.minX, snapshot.available.minX - footprint.minX),
        minY: max(bounds.minY, snapshot.available.minY - footprint.minY),
        maxX: min(bounds.maxX, snapshot.available.maxX - footprint.maxX),
        maxY: min(bounds.maxY, snapshot.available.maxY - footprint.maxY))
      guard usable.minX <= usable.maxX, usable.minY <= usable.maxY else {
        let diagnostic = RestDestinationPicker.evaluate(
          actor: actor, actors: actors, snapshot: snapshot, windowSamples: [])
        let generated = diagnostic.generated
        log(now, actor.id, "relocate", "landing cancelled reason=area_too_small folder=\(generated["folder", default: 0]) companion=\(generated["companion", default: 0]) frontWindow=\(generated["frontWindow", default: 0]) excluded=\(diagnostic.excluded) folderAuthorized=\(snapshot.foldersAuthorized) folderCount=\(snapshot.folders.count) social=\(actor.needs?.social ?? 0) frontWindow=\(snapshot.frontWindow == nil ? "absent" : "present") fallback=0 excludedFallback=area_too_small")
        return nil
      }
      let samples = (0..<32).map { _ in
        WorldPoint(x: rng.range(usable.minX, usable.maxX), y: rng.range(usable.minY, usable.maxY))
      }
      let diagnostic = RestDestinationPicker.evaluate(
        actor: actor, actors: actors, snapshot: ordinarySnapshot, windowSamples: samples)
      var options = diagnostic.options
      if options.isEmpty {
        // The scoring function penalizes overlap; the area fitting the cat is
        // the only condition allowed to prevent a fallback rest destination.
        options = samples.map { RestCandidate(point: $0, source: .fallback) }
      }
      let choice = options.max { a, b in
        RestDestinationPicker.score(a, actor: actor, actors: actors, snapshot: snapshot)
          < RestDestinationPicker.score(b, actor: actor, actors: actors, snapshot: snapshot)
      }
      if let choice { relocationSources[actor.id] = choice.source.rawValue }
      return choice?.point
    }
    for _ in 0..<32 {
      let x: Double
      let y: Double
      if mode == "nearby" {
        let angle = rng.range(0, Double.pi * 2)
        let distance = rng.range(2, 5) * actor.bodyLength
        x = actor.foot.x + cos(angle) * distance
        y = actor.foot.y + sin(angle) * distance
      } else {
        x = rng.range(bounds.minX, bounds.maxX)
        y = rng.range(bounds.minY, bounds.maxY)
      }
      let point = WorldPoint(x: x, y: y)
      guard bounds.contains(point) else { continue }
      candidates.append(point)
      let score = LandingPicker.score(
        point, bounds: bounds, bodyLength: actor.bodyLength,
        others: actors.filter { $0.id != actor.id },
        frontWindow: worldSnapshot?.frontWindow?.bounds, footprint: actor.footprint)
      if score > bestScore {
        best = point
        bestScore = score
      }
    }
    if let point = best, let callback = onLandingDecision {
      let window = worldSnapshot?.frontWindow
      let footprint =
        actor.footprint
        ?? WorldRect(
          minX: -actor.bodyLength / 2, minY: 0, maxX: actor.bodyLength / 2, maxY: actor.bodyLength)
      func ratio(_ point: WorldPoint, _ window: WorldRect) -> Double {
        let area = footprint.offsetBy(x: point.x, y: point.y)
        return area.area > 0 ? area.intersectionArea(window) / area.area : 0
      }
      var control = rng
      var samples: [Double] = []
      if let window {
        for _ in 0..<(mode == "relocate" ? max(0, landingControlSampleCount) : 0) {
          let p = WorldPoint(
            x: control.range(bounds.minX, bounds.maxX), y: control.range(bounds.minY, bounds.maxY))
          samples.append(ratio(p, window.bounds))
        }
      }
      callback(
        LandingDecision(
          actor: actor.id, mode: mode, point: point, candidates: candidates, window: window,
          overlap: window.map { ratio(point, $0.bounds) }, controlSamples: samples))
    }
    return best
  }
  func choose(_ actor: MindActor, _ now: Double) -> ScriptDefinition? {
    var best: ScriptDefinition?
    var bestScore = -Double.infinity
    for script in scripts where script.kind == .autonomous && matches(script, actor, now) {
      if script.id.hasPrefix("__find_companion_") { continue }
      if actor.needs != nil && script.id == "nearby" { continue }
      guard let need = NeedScoring.factor(script: script, needs: actor.needs) else { continue }
      let last = lastStarted[key(actor.id, script.id)]
      let freshness =
        last.map { 1 + max(0, now - $0) / 600 * script.score.novelty }
        ?? (10 * script.score.novelty)
      let score =
        script.score.weight * freshness * script.score.distance
        * (actor.personality[script.id] ?? 1) * need * rng.range(0.9, 1.1)
      if score > bestScore {
        best = script
        bestScore = score
      }
    }
    return best
  }
  enum Result {
    case running, done
    case failed(String)
  }
  func advance(
    _ n: Node, run: Run, actor: MindActor, actors: [MindActor], now: Double,
    commands: inout [MindCommand]
  ) -> Result {
    if n.done { return .done }
    let s = n.step
    if n.start == nil {
      n.start = now
      if rng.next() > s.probability {
        n.done = true
        return .done
      }
    }
    if !(run.script.kind == .toy && [.chase, .strike, .repeat].contains(s.kind)),
      !(run.script.id.hasPrefix("__food_") && s.kind == .chase),
      now - (n.start ?? now) > s.timeoutSec
    {
      return .failed("timeout \(s.kind.rawValue)")
    }
    switch s.kind {
    case .joint, .route, .flee: return .failed("not implemented: \(s.kind.rawValue)")
    case .attend:
      if n.children == nil {
        let destination: WorldPoint?
        if s.value == "cursor" {
          destination = actor.cursor
        } else {
          destination = actors.first(where: { $0.id == s.value })?.foot
        }
        let direction: String
        if let directionValue = s.value, ["left", "right"].contains(directionValue) {
          direction = directionValue
        } else if let destination {
          direction = destination.x < actor.foot.x ? "left" : "right"
        } else {
          return .failed("attention target unavailable")
        }
        var steps = [ScriptStep(kind: .face, value: direction)]
        if actor.capabilities.contains("attend") {
          steps.append(ScriptStep(kind: .play, value: "attend", count: 1))
        }
        n.children = steps.map(Node.init)
      }
      while n.index < (n.children?.count ?? 0) {
        switch advance(
          n.children![n.index], run: run, actor: actor, actors: actors, now: now,
          commands: &commands)
        {
        case .done: n.index += 1
        case .running: return .running
        case .failed(let reason): return .failed(reason)
        }
      }
      n.done = true
      return .done
    case .sync:
      // M4 has one actor; multi-actor barriers become applicable with M5's casting.
      guard (s.actors ?? []).allSatisfy({ run.script.cast[$0] != nil }) else {
        return .failed("unknown sync actor")
      }
      n.done = true
      return .done
    case .parallel:
      if n.children == nil { n.children = (s.steps ?? []).map(Node.init) }
      var all = true
      for child in n.children ?? [] {
        switch advance(child, run: run, actor: actor, actors: actors, now: now, commands: &commands)
        {
        case .done: break
        case .running: all = false
        case .failed(let reason): return .failed(reason)
        }
      }
      if all {
        n.done = true
        return .done
      }
      return .running
    case .repeat:
      if n.repeatStart == nil { n.repeatStart = now }
      if let duration = s.durationSec, now - (n.repeatStart ?? now) >= duration {
        n.done = true
        return .done
      }
      if let count = s.count, n.iteration >= count {
        n.done = true
        return .done
      }
      if n.children == nil {
        n.children = (s.steps ?? []).map(Node.init)
        n.index = 0
      }
      guard let children = n.children else { return .failed("empty repeat") }
      while n.index < children.count {
        switch advance(
          children[n.index], run: run, actor: actor, actors: actors, now: now, commands: &commands)
        {
        case .done: n.index += 1
        case .running: return .running
        case .failed(let reason): return .failed(reason)
        }
      }
      n.iteration += 1
      n.children = nil
      return .running
    case .wait:
      if s.value == "petEnd" {
        if petting.contains(actor.id) { return .running }
        n.done = true
        return .done
      }
      if ["idle", "sleep", "moving", "sitting"].contains(s.value ?? "") {
        if actor.states.contains(s.value ?? "") {
          n.done = true
          return .done
        }
        return .running
      }
      if n.sampledDuration == nil {
        if run.folderRestUntilRelocation, s.value == "timer" {
          n.sampledDuration = max(0, nextRelocation[actor.id, default: now] - now)
        } else if let lo = s.durationMin, let hi = s.durationMax {
          n.sampledDuration = rng.range(lo, hi)
        } else {
          n.sampledDuration = s.durationSec ?? 0
        }
      }
      let duration = n.sampledDuration ?? 0
      if now - (n.start ?? now) >= duration {
        n.done = true
        return .done
      }
      return .running
    default:
      if let token = n.token {
        if let result = feedback.removeValue(forKey: token) {
          n.done = true
          return result ? .done : .failed("command failed \(s.kind.rawValue)")
        }
        return .running
      }
      let action: MindAction
      switch s.kind {
      case .goto:
        let selected: WorldPoint? =
          s.value == "object"
          ? run.objectTarget
          : (s.value == "cursor"
            ? actor.cursor
            : (s.value == "treat"
              ? actor.claimedFood?.point
              : (s.point ?? landing(s.value ?? "", actor, actors, now: now))))
        guard let point = selected else { return .failed("no valid landing point") }
        action = s.gait.map { .goWithGait(point, $0) } ?? .go(point)
        let purpose: String
        switch s.value {
        case _ where run.script.id.hasPrefix("__food_"): purpose = "food"
        case _ where run.script.id.hasPrefix("__find_companion_"): purpose = "companion"
        case _ where run.script.id.hasPrefix("__attention_"): purpose = "attend"
        case _ where run.script.id.hasPrefix("__startle_"): purpose = "hide"
        case _ where run.script.id.hasPrefix("__parkour_"): purpose = "parkour"
        case _ where run.script.id.hasPrefix("__cursor_stalk_"): purpose = "stalk"
        case "relocate", "object": purpose = "rest"
        case "cursor": purpose = "attend"
        case "treat": purpose = "food"
        case "hideSpot": purpose = "hide"
        case "platform": purpose = "parkour"
        default: purpose = "user"
        }
        log(now, actor.id, run.script.id, "move purpose=" + purpose)
      case .pose: action = .pose(s.value ?? "")
      case .face:
        action = .face(
          s.value == "object" ? (run.objectFacing ?? .right).rawValue : (s.value ?? ""))
      case .play:
        let duration: Double?
        if s.value == "sleep", actor.needs != nil,
          let deadline = sleepDeadline[actor.id], deadline > now {
          duration = deadline - now
        } else if let lo = s.durationMin, let hi = s.durationMax {
          let available = s.value == "sleep" && actor.needs == nil
            ? max(lo, (nextRelocation[actor.id] ?? now + hi + 10) - now - 5) : hi
          duration = rng.range(lo, min(hi, available))
        } else {
          duration = s.durationSec
        }
        if ["groom", "sleep", "folder_nap"].contains(run.script.id), let duration {
          log(now, actor.id, run.script.id, "rhythm durationSec=\(duration)")
        }
        if s.value == "sleep", actor.needs != nil, let duration,
          sleepDeadline[actor.id] == nil {
          sleepDeadline[actor.id] = now + duration
          needsTracker.setSleepRecovery(actor.id, durationSeconds: duration)
        }
        action = .play(
          capability: s.value ?? "", count: s.count, duration: duration, until: s.until)
      case .effect: action = .effect(s.value ?? "")
      case .chase:
        action = .chase(s.value ?? "")
        if s.value?.hasPrefix("food:") == true {
          log(now, actor.id, run.script.id, "move purpose=food")
        }
      case .strike: action = .strike(s.value ?? "")
      case .consume:
        let id = s.value == "treat" ? actor.claimedFood?.id : s.value.flatMap(Int.init)
        let duration = s.durationSec ?? actor.claimedFood?.duration ?? 0
        guard let id, duration.isFinite, duration > 0 else {
          return .failed("invalid or unclaimed consume target or duration")
        }
        action = .consume(treat: id, duration: duration)
      default: return .failed("invalid step")
      }
      nextToken += 1
      n.token = nextToken
      commands.append(MindCommand(token: nextToken, actor: actor.id, action: action))
      return .running
    }
  }
  public func tick(at now: Double, actors: [MindActor]) -> [MindCommand] {
    var commands: [MindCommand] = []
    for actor in actors {
      if handling.contains(actor.id) || parkourRecovery.contains(actor.id) { continue }
      if nextRelocation[actor.id] == nil {
        let r = activity.relocationRange
        nextRelocation[actor.id] =
          now + rng.range(r.lowerBound, max(r.lowerBound, r.upperBound - 30))
      }
      if active[actor.id] == nil && !socialReserved.contains(actor.id) {
        if let name = pending.removeValue(forKey: actor.id),
          let s = scripts.first(where: { $0.id == name })
        {
          start(s, actor, now, sleepPet: name == "pet" && actor.state == "sleep")
        } else if automatic, let script = choose(actor, now) {
          start(script, actor, now)
        }
      }
      guard let run = active[actor.id] else { continue }
      // A due relocation takes the next available autonomous slot; reaction retains priority.
      if (run.script.kind == .autonomous && run.script.id != "relocate"
          || run.folderRestUntilRelocation)
        && !(run.script.id == "sleep" && actor.needs != nil)
        && !(run.folderRestUntilRelocation && run.script.id == "folder_nap" && sleepDeadline[actor.id].map { now < $0 } == true)
        && !run.cancelling,
        now >= nextRelocation[actor.id, default: Double.infinity]
      {
        run.cancel(reaction: "relocate", preserveSleep: false)
        log(now, actor.id, run.script.id, "relocation due")
      }
      if run.cancelling && !run.cancelSent {
        run.cancelSent = true
        nextToken += 1
        commands.append(MindCommand(token: nextToken, actor: actor.id,
          action: run.preserveSleep ? .cancelPreservingPose : .cancel))
      }
      var stalled = false
      while run.index < run.nodes.count {
        switch advance(
          run.nodes[run.index], run: run, actor: actor, actors: actors, now: now,
          commands: &commands)
        {
        case .done: run.index += 1
        case .running: stalled = true
        case .failed(let reason):
          log(now, actor.id, run.script.id, reason)
          if run.cancelling {
            run.index = run.nodes.count
          } else {
            run.cancel(reaction: nil, preserveSleep: false)
          }
          stalled = true
        }
        if stalled { break }
      }
      if run.index == run.nodes.count {
        if ["sleep", "folder_nap"].contains(run.script.id), !run.preserveSleep,
          sleepDeadline.removeValue(forKey: actor.id) != nil {
          nextSleep[actor.id] = now + 40 * 60
        }
        if run.script.id == "groom", actor.needs != nil {
          let values = rhythmParameters[actor.id]?.groom?.intervalMin ?? [8, 15]
          let lo = values.count == 2 && values[0].isFinite && values[0] > 0 ? values[0] : 8
          let hi = values.count == 2 && values[1].isFinite && values[1] >= lo ? values[1] : max(lo, 15)
          nextGroom[actor.id] = now + rng.range(lo, hi) * 60
          log(now, actor.id, "groom", "rhythm cooldownSec=\((nextGroom[actor.id] ?? now) - now)")
        }
        if !run.cancelling && run.script.kind == .toy {
          let category: String?
          if run.script.id.hasPrefix("__parkour_") {
            category = "parkour"
          } else if run.script.id.hasPrefix("__cursor_stalk_") {
            category = "stalk"
          } else if run.script.id.hasPrefix("__ambush_chase_") {
            category = nil
          } else {
            category = "toy"
          }
          if let category { needsTracker.apply(.finishedPlay(category), to: actor.id) }
        }
        log(now, actor.id, run.script.id, run.cancelling ? "cancelled" : "complete")
        active[actor.id] = nil
        if let reaction = run.pendingReaction {
          pending[actor.id] = reaction
        } else if run.script.id.hasPrefix("__handling_cleanup_"),
          let follow = afterHandlingCleanup.removeValue(forKey: actor.id)
        {
          pending[actor.id] = follow
        }
      }
    }
    if let plan = socialPending, plan.cast.values.allSatisfy({ active[$0] == nil }) {
      var script = plan.script
      var estimates = plan.estimates
      if let refresh = onSocialReady {
        guard let fresh = refresh(script),
          let prepared = SocialTiming.preparing(script, estimates: fresh)
        else {
          for id in socialReserved {
            log(now, id, script.id, "cancel reason: refreshed arrival estimate unavailable")
          }
          socialPending = nil
          socialReserved = []
          socialID = nil
          return commands
        }
        estimates = fresh
        script = prepared
      }
      if let run = SocialExecution(
        script: script, cast: plan.cast, seed: UInt64(rng.next() * Double(UInt32.max)) + 1,
        estimates: estimates, capabilities: plan.capabilities)
      {
        socialRun = run
        socialPending = nil
        for id in socialReserved { log(now, id, script.id, "start") }
      }
    }
    return commands
  }
}
