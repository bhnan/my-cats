import Body
import Core
import Foundation
import PetPackKit
import Testing

@testable import Mind

private func toyConfig() throws -> ToyInteractionConfig {
  let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("Resources/config/toy-interaction.json")
  return try ToyInteractionConfig.load(from: file)
}

@Test func groundPredictionMeasuresBallCenterAboveContactPoint() {
  let point = WorldPoint(x: 100, y: 100)
  let paw = [TimedPawPoint(time: 0, position: WorldPoint(x: 100, y: 132))]
  func predicts(offset: Double) -> Bool {
    ToyInteraction.predictsGroundContact(
      paw: paw, foot: point, ground: point, velocity: .init(x: 0, y: 0),
      height: 0, verticalVelocity: 0, gravity: -980, horizontalRadius: 1,
      groundYTolerance: 1, heightTolerance: 1, centerHeightOffset: offset)
  }
  #expect(!predicts(offset: 0))
  #expect(predicts(offset: 32))
}
@Test func toyChoiceUsesAuthoredHeightsAndNearestIdealFoot() throws {
  let c = try toyConfig()
  let foot = WorldPoint(x: 100, y: 100)
  let reaches = [
    StrikeReach(clipID: "bat", kind: .forward, minHeight: 10, maxHeight: 35, offsetX: 40),
    StrikeReach(clipID: "pounce", kind: .ground, minHeight: 5, maxHeight: 30, offsetX: 100),
    StrikeReach(clipID: "swat", kind: .up, minHeight: 60, maxHeight: 120, offsetX: -10),
    StrikeReach(clipID: "catch", kind: .catch, minHeight: 150, maxHeight: 210, offsetX: -5),
  ]
  func plan(_ x: Double, _ y: Double) -> ToyPlan {
    ToyInteraction.plan(
      toy: WorldPoint(x: x, y: y), foot: foot, facing: .right, bodyLength: 100, sittingHeight: 100,
      sleeping: false, directContact: false, config: c, reaches: reaches)
  }
  #expect(plan(140, 120).choice == .strike(.forward))
  #expect(plan(200, 120).choice == .strike(.ground))
  #expect(plan(140, 190).choice == .chase)
  #expect(plan(90, 190).choice == .strike(.up))
  #expect(plan(95, 280).choice == .strike(.catch))
  #expect(plan(100, 400).choice == .wait)
  #expect(plan(60, 110).choice == .turn)
  #expect(plan(500, 300).choice == .ignore)
}
@Test func sleepingCatIgnoresToyUnlessDirectlyContacted() throws {
  let c = try toyConfig()
  let p = WorldPoint(x: 0, y: 0)
  let toy = WorldPoint(x: 10, y: 10)
  let reaches = [
    StrikeReach(clipID: "bat", kind: .forward, minHeight: 0, maxHeight: 20, offsetX: 10)
  ]
  #expect(
    ToyInteraction.plan(
      toy: toy, foot: p, facing: .right, bodyLength: 100, sittingHeight: 100, sleeping: true,
      directContact: false, config: c, reaches: reaches
    ).choice == .ignore)
  #expect(
    ToyInteraction.plan(
      toy: toy, foot: p, facing: .right, bodyLength: 100, sittingHeight: 100, sleeping: true,
      directContact: true, config: c, reaches: reaches
    ).choice == .strike(.forward))
}
@Test func raisedPawAcrossBodyDoesNotCauseTurnOscillation() throws {
  let c = try toyConfig()
  let toy = WorldPoint(x: 100, y: 100)
  let foot = WorldPoint(x: 160, y: 0)
  let reaches = [
    StrikeReach(clipID: "swat", kind: .up, minHeight: 80, maxHeight: 120, offsetX: -60)
  ]
  let plan = ToyInteraction.plan(
    toy: toy, foot: foot, facing: .right, bodyLength: 180, sittingHeight: 160, sleeping: false,
    directContact: false, config: c, reaches: reaches)
  #expect(plan.choice == .strike(.up))
  #expect(plan.idealFootX == 160)
}
@Test func predictivePawContactRequiresCorrectTimeAndDistance() {
  let paw = [TimedPawPoint(time: 0.5, position: WorldPoint(x: 50, y: 0))]
  #expect(
    ToyInteraction.predictsContact(
      paw: paw, toy: WorldPoint(x: 0, y: 0), velocity: WorldPoint(x: 100, y: 0), gravity: 0,
      combinedRadius: 5))
  #expect(
    !ToyInteraction.predictsContact(
      paw: paw, toy: WorldPoint(x: 0, y: 0), velocity: WorldPoint(x: 30, y: 0), gravity: 0,
      combinedRadius: 5))
}
@Test func impactDirectionAndOncePerAttack() throws {
  let c = try toyConfig()
  let right = try #require(ToyInteraction.velocityChange(for: .forward, facing: .right, config: c))
  let left = try #require(ToyInteraction.velocityChange(for: .forward, facing: .left, config: c))
  #expect(abs(hypot(right.x, right.y) - 4) < 1e-9)
  #expect(abs(right.x + left.x) < 1e-9)
  #expect(right.y > 0)
  var gate = StrikeImpactGate()
  let first = gate.acceptContact(token: "attack1")
  let duplicate = gate.acceptContact(token: "attack1")
  let other = gate.acceptContact(token: "attack2")
  gate.finish(token: "attack1")
  let reused = gate.acceptContact(token: "attack1")
  #expect(first)
  #expect(!duplicate)
  #expect(other)
  #expect(reused)
}
@Test func toyScriptReservesAndEmitsChaseThenStrike() throws {
  let script = ScriptDefinition(
    id: "playball", kind: .toy, cast: ["cat": ScriptCast()], score: ScriptScore(weight: 1),
    steps: [ScriptStep(kind: .chase, value: "ball"), ScriptStep(kind: .strike, value: "ball")])
  let engine = ScriptEngine(
    library: ScriptLibrary(scripts: [script], issues: []),
    bounds: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 1000), automatic: false)
  let actor = MindActor(id: "cat", capabilities: [], foot: WorldPoint(x: 0, y: 0), bodyLength: 100)
  #expect(engine.requestToy(scriptID: "playball", actor: actor, at: 0))
  let first = engine.tick(at: 0, actors: [actor])
  #expect(first.first?.action == .chase("ball"))
  engine.deliver(first.map { MindFeedback(token: $0.token, success: true) })
  let next = engine.tick(at: 1, actors: [actor])
  #expect(next.first?.action == .strike("ball"))
  #expect(engine.reservations["cat"] == "playball")
}
@Test func strikeIdealFootUsesAuthoredActivePawAndMirrorAxis() throws {
  let root = URL(fileURLWithPath: FileManager.default.homeDirectoryForCurrentUser.path)
    .appendingPathComponent("Projects/my-cats-assets/packs/xiashu.character/character.json")
  guard FileManager.default.fileExists(atPath: root.path) else { return }
  let package = try JSONDecoder().decode(CharacterPackage.self, from: Data(contentsOf: root))
  let clip = try #require(package.clips.first { $0.id == "swat" })
  let pose = try #require(package.poses.first { $0.name == clip.fromPose })
  let right = try #require(
    StrikePlacement.reach(clip: clip, pose: pose, facing: .right, scale: 0.5))
  let left = try #require(StrikePlacement.reach(clip: clip, pose: pose, facing: .left, scale: 0.5))
  #expect(right.offsetX != left.offsetX)
  let p = try #require(
    clip.strike?.pawPoints.max(by: {
      hypot($0.point.x - pose.foot.x, $0.point.y - pose.foot.y)
        < hypot($1.point.x - pose.foot.x, $1.point.y - pose.foot.y)
    }))
  #expect(abs(right.offsetX - (p.point.x - pose.foot.x) * 0.5) < 1e-8)
}

@Test func ballBelowCatFirstDescendsThenReevaluates() throws {
  let c = try toyConfig()
  let toy = WorldPoint(x: 150, y: 32)
  let reaches = [
    StrikeReach(clipID: "bat", kind: .forward, minHeight: 10, maxHeight: 35, offsetX: 40),
    StrikeReach(clipID: "pounce", kind: .ground, minHeight: 5, maxHeight: 30, offsetX: 100),
  ]
  func plan(_ foot: WorldPoint) -> ToyPlan {
    ToyInteraction.plan(
      toy: toy, toyRadius: 32, foot: foot, facing: .right, bodyLength: 180, sittingHeight: 160,
      sleeping: false, directContact: false, config: c, reaches: reaches)
  }
  let descent = plan(WorldPoint(x: 100, y: 450))
  #expect(descent.choice == .chase)
  #expect(descent.targetFootY == 0)
  #expect(descent.idealFootX == 100)
  let start = WorldPoint(x: 100, y: 450)
  let destination = WorldPoint(x: 100, y: 10)
  let route = try #require(
    WalkRoute.plan(
      from: start, to: destination, within: WorldRect(minX: 0, minY: 10, maxX: 1000, maxY: 700)))
  var previous = start
  for point in route {
    #expect(abs(point.y - previous.y) <= abs(point.x - previous.x) * 0.5)
    previous = point
  }
  #expect(previous == destination)
  let afterDescent = plan(previous)
  #expect(afterDescent.clipID == "bat" || afterDescent.clipID == "pounce")
  #expect(
    afterDescent.choice == .chase || afterDescent.choice == .strike(.forward)
      || afterDescent.choice == .strike(.ground))
}

@Test func toySeatsUseBothSidesAndPreventOverlap() throws {
  let c = try toyConfig()
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800)
  let r = [StrikeReach(clipID: "bat", kind: .forward, minHeight: 0, maxHeight: 50, offsetX: 90)]
  let l = [StrikeReach(clipID: "bat", kind: .forward, minHeight: 0, maxHeight: 50, offsetX: -90)]
  func choose(_ foot: Double, _ other: Double, _ reserved: Double?) -> ToyPlan {
    ToyInteraction.planWithSeats(
      toy: WorldPoint(x: 500, y: 100), toyRadius: 20, foot: WorldPoint(x: foot, y: 100),
      facing: .right, bodyLength: 100, sittingHeight: 100, config: c, right: r, left: l,
      occupied: [.init(footX: other, bodyLength: 100, reservedX: reserved)], bounds: bounds)
  }
  let rightSide = choose(600, 410, 410)
  #expect(rightSide.idealFootX == 590)
  #expect(rightSide.desiredFacing == .left)
  let bothTaken = choose(700, 410, 590)
  #expect(bothTaken.choice == .wait)
  #expect(bothTaken.idealFootX == nil)
}
@Test func frontPawSeatsUseActualAsymmetricMirrorOffsets() throws {
  let c = try toyConfig()
  let r = [StrikeReach(clipID: "swat", kind: .up, minHeight: 20, maxHeight: 120, offsetX: -40)]
  let l = [StrikeReach(clipID: "swat", kind: .up, minHeight: 20, maxHeight: 120, offsetX: 35)]
  let p = ToyInteraction.planWithSeats(
    toy: WorldPoint(x: 500, y: 200), toyRadius: 20, foot: WorldPoint(x: 470, y: 100),
    facing: .right, bodyLength: 100, sittingHeight: 100, config: c, right: r, left: l, occupied: [],
    bounds: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800))
  #expect(p.idealFootX == 465)
  #expect(p.desiredFacing == .left)
}

@Test func descendingToyDoesNotReserveAnOccupiedEndpoint() throws {
  let c = try toyConfig()
  let reach = [StrikeReach(clipID: "bat", kind: .forward, minHeight: 0, maxHeight: 30, offsetX: 40)]
  let p = ToyInteraction.planWithSeats(
    toy: WorldPoint(x: 300, y: 32), toyRadius: 32, foot: WorldPoint(x: 300, y: 350), facing: .right,
    bodyLength: 100, sittingHeight: 100, config: c, right: reach, left: reach,
    occupied: [.init(footX: 700, bodyLength: 100, reservedX: 300)],
    bounds: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800))
  #expect(p.choice == .wait)
  #expect(p.idealFootX != 300)
}

@Test func toyPursuitUsesMonotonicAbandonmentWindows() throws {
  let c = try toyConfig()
  var p = ToyPursuitState()
  let a = p.observe(now: 0, distanceBodies: 1, config: c)
  let b = p.observe(now: 19.99, distanceBodies: 1, config: c)
  let d = p.observe(now: 20, distanceBodies: 1, config: c)
  #expect(a == nil)
  #expect(b == nil)
  #expect(d == "no_near_20s")
  var q = ToyPursuitState()
  _ = q.observe(now: 0, distanceBodies: 1, config: c)
  _ = q.observe(now: 19, distanceBodies: 0.5, config: c)
  let near = q.observe(now: 38.9, distanceBodies: 1, config: c)
  let expired = q.observe(now: 39, distanceBodies: 1, config: c)
  #expect(near == nil)
  #expect(expired == "no_near_20s")
  var lost = ToyPursuitState()
  _ = lost.observe(now: 0, distanceBodies: 4, config: c)
  let boundary = lost.observe(now: 3, distanceBodies: 4, config: c)
  let beyond = lost.observe(now: 3.01, distanceBodies: 4, config: c)
  #expect(boundary == nil)
  #expect(beyond == nil)
}
@Test func toyOpportunityPrioritizesPredictionAndUsesRateAndCooldown() throws {
  let c = try toyConfig()
  var p = ToyPursuitState()
  let r0 = p.shouldReplan(now: 0, config: c)
  let r1 = p.shouldReplan(now: 0.24, config: c)
  let r2 = p.shouldReplan(now: 0.25, config: c)
  #expect(r0)
  #expect(!r1)
  #expect(r2)
  var drift = ToyPursuitState()
  let d0 = drift.shouldReplan(now: 0, config: c)
  let d1 = drift.shouldReplan(now: 0.27, config: c)
  let d2 = drift.shouldReplan(now: 0.51, config: c)
  #expect(d0)
  #expect(d1)
  #expect(d2)
  let a = p.shouldStrike(
    now: 1, predicted: false, eligibleDistanceBodies: 0.3, random: 0.49, config: c)
  let b = p.shouldStrike(
    now: 1.49, predicted: false, eligibleDistanceBodies: 0.1, random: 0, config: c)
  let d = p.shouldStrike(
    now: 1.5, predicted: false, eligibleDistanceBodies: 0.1, random: 0.5, config: c)
  let e = p.shouldStrike(
    now: 1.51, predicted: true, eligibleDistanceBodies: nil, random: 0.99, config: c)
  #expect(a == "opportunity")
  #expect(b == nil)
  #expect(d == nil)
  #expect(e == "prediction")
  p.strikeFinished(now: 2, config: c)
  p.resetChase()
  let f = p.shouldStrike(
    now: 2.99, predicted: true, eligibleDistanceBodies: 0, random: 0, config: c)
  let g = p.shouldStrike(now: 3, predicted: true, eligibleDistanceBodies: 0, random: 0, config: c)
  #expect(f == nil)
  #expect(g == "prediction")
}

@Test func toyChaseIsNotAbandonedByGenericScriptTimeouts() throws {
  let child = ScriptStep(kind: .chase, value: "lure", timeoutSec: 0.1)
  let script = ScriptDefinition(
    id: "long-toy", kind: .toy, cast: ["cat": ScriptCast()], score: ScriptScore(weight: 1),
    steps: [ScriptStep(kind: .repeat, steps: [child], timeoutSec: 0.1, count: 2)])
  let engine = ScriptEngine(
    library: ScriptLibrary(scripts: [script], issues: []),
    bounds: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 1000), automatic: false)
  let actor = MindActor(
    id: "cat", capabilities: [], foot: WorldPoint(x: 100, y: 100), bodyLength: 100)
  #expect(engine.requestToy(scriptID: "long-toy", actor: actor, at: 0))
  let commands = engine.tick(at: 0, actors: [actor])
  #expect(commands.first?.action == .chase("lure"))
  _ = engine.tick(at: 100, actors: [actor])
  #expect(engine.reservations["cat"] == "long-toy")
  #expect(!engine.history.contains { $0.event.contains("timeout") })
}

@Test func builtinBallScriptRequiresRunCapability() throws {
  let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(
    "Resources/scripts")
  let library = try ScriptLibrary.load(directory: root)
  let engine = ScriptEngine(
    library: library, bounds: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800), automatic: false)
  let noRun = MindActor(
    id: "custom", capabilities: ["move.walk"], foot: WorldPoint(x: 100, y: 100), bodyLength: 100)
  let hasRun = MindActor(
    id: "runner", capabilities: ["move.walk", "move.run"], foot: WorldPoint(x: 100, y: 100),
    bodyLength: 100)
  #expect(!engine.requestToy(scriptID: "toy_ball", actor: noRun, at: 0))
  #expect(engine.requestToy(scriptID: "toy_ball", actor: hasRun, at: 0))
}

@MainActor private final class FakeToySource: ToyObservationSource {
  var targets: [String: ToyTargetSnapshot] = [:]
  var contacts: Set<String> = []
  func observedToy(_ name: String) -> ToyTargetSnapshot? { targets[name] }
  func consumeToyContact(actor: String) -> Bool { contacts.remove(actor) != nil }
}

@Test @MainActor func toyCoordinatorUsesFakeWorldAndReservesOnlyEligibleActor() throws {
  let config = try toyConfig()
  let source = FakeToySource()
  source.targets["ball"] = ToyTargetSnapshot(
    position: WorldPoint(x: 110, y: 100), velocity: WorldPoint(x: 0, y: 0), radius: 20, gravity: 0)
  let script = ScriptDefinition(
    id: "toy_ball", kind: .toy, cast: ["cat": ScriptCast()], score: ScriptScore(weight: 1),
    steps: [ScriptStep(kind: .chase, value: "ball")])
  let engine = ScriptEngine(
    library: ScriptLibrary(scripts: [script], issues: []),
    bounds: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 600))
  let actors = [
    MindActor(id: "near", capabilities: [], foot: WorldPoint(x: 100, y: 100), bodyLength: 100),
    MindActor(id: "far", capabilities: [], foot: WorldPoint(x: 900, y: 100), bodyLength: 100),
  ]
  let policy = ToyCoordinator.InterestPolicy(movingThreshold: 12, activeSeconds: 3, idleSeconds: 25)
  let coordinator = ToyCoordinator()
  let choices = coordinator.consider(
    now: 0, engine: engine, actors: actors, source: source, config: config, policy: policy)
  #expect(choices.count == 1)
  #expect(choices.first?.actor == "near")
  #expect(choices.first?.toy == "ball")
  #expect(coordinator.nextInterest["near"] == 25)
  #expect(
    coordinator.consider(
      now: 1, engine: engine, actors: actors, source: source, config: config, policy: policy
    ).isEmpty)
}

@MainActor private final class FakeToyBody: CharacterBodyControl {
  let socialID = "cat"
  var socialFoot = WorldPoint(x: 100, y: 100)
  var socialFacing: Facing = .right
  let socialPose = "rest"
  let socialBounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 600)
  let socialScale = 1.0
  let socialBodyLength = 100.0
  var isMoving = false
  var moves: [WorldPoint] = []
  var plays: [String] = []
  func estimatedArrivalSeconds(to point: WorldPoint) throws -> Double { 1 }
  func strikePreparationSeconds(clipID: String) throws -> Double { 100 }
  func face(_ direction: Facing) throws { socialFacing = direction }
  func play(_ clipID: String) throws { plays.append(clipID) }
  func stopMotion() throws { isMoving = false }
  func move(to point: WorldPoint, retarget: Bool) throws {
    moves.append(point)
    isMoving = true
  }
}

private func fakeStrikePackage() throws -> CharacterPackage {
  let json = """
    {"format":"mycats.character/1","id":"cat","name":"cat","tags":[],"canvas":{"width":640,"height":640},
     "poses":[{"name":"rest","purpose":"rest","image":"p","foot":{"x":100,"y":100},"collision":{"kind":"polygon","points":[]}}],
     "clips":[{"id":"bat","type":"strike","fromPose":"rest","toPose":"rest","capabilities":["play.strike.forward"],
       "segments":[{"name":"once","file":"bat.mov","frames":4}],"transitions":[],"interruptible":false,
       "strike":{"activeRanges":[{"start":0,"end":3}],"pawPoints":[{"frame":1,"point":{"x":140,"y":90}}],"direction":"forward"}}],
     "masks":[],"body":{"length":100,"sittingHeight":100},"personality":{}}
    """
  return try JSONDecoder().decode(CharacterPackage.self, from: Data(json.utf8))
}

@Test @MainActor func toyCoordinatorChaseReplansOnTimelineAndGivesUpOutsideRange() throws {
  let coordinator = ToyCoordinator()
  let actor = FakeToyBody()
  let pkg = try fakeStrikePackage()
  let config = try toyConfig()
  func target(_ x: Double) -> ToyTargetSnapshot {
    ToyTargetSnapshot(
      position: WorldPoint(x: x, y: 110), velocity: WorldPoint(x: 0, y: 0), radius: 5, gravity: 0)
  }
  let first = try coordinator.chase(
    now: 0, name: "ball", target: target(350), actor: actor, package: pkg,
    others: [], config: config, previousPlan: nil, stoppingForStrike: false, random: 1)
  if case .waiting(let replanned) = first.0 {
    #expect(replanned)
  } else {
    Issue.record("expected chase")
  }
  #expect(actor.moves.count == 1)
  let early = try coordinator.chase(
    now: 0.1, name: "ball", target: target(400), actor: actor, package: pkg,
    others: [], config: config, previousPlan: first.1, stoppingForStrike: false, random: 1)
  if case .waiting(let replanned) = early.0 {
    #expect(!replanned)
  } else {
    Issue.record("expected waiting")
  }
  let next = try coordinator.chase(
    now: 0.25, name: "ball", target: target(400), actor: actor, package: pkg,
    others: [], config: config, previousPlan: early.1, stoppingForStrike: false, random: 1)
  if case .waiting(let replanned) = next.0 {
    #expect(replanned)
  } else {
    Issue.record("expected replan")
  }
  let far = target(900)
  _ = try coordinator.chase(
    now: 1, name: "ball", target: far, actor: actor, package: pkg,
    others: [], config: config, previousPlan: next.1, stoppingForStrike: false, random: 1)
  let result = try coordinator.chase(
    now: 4.1, name: "ball", target: far, actor: actor, package: pkg,
    others: [], config: config, previousPlan: next.1, stoppingForStrike: false, random: 1)
  if case .gaveUp(let reason, _) = result.0 { Issue.record("unexpected abandonment: \(reason)") }
}

@Test @MainActor func toyCoordinatorOpportunityShotRespectsCooldown() throws {
  let coordinator = ToyCoordinator()
  let actor = FakeToyBody()
  let pkg = try fakeStrikePackage()
  let config = try toyConfig()
  let target = ToyTargetSnapshot(
    position: WorldPoint(x: 140, y: 110), velocity: WorldPoint(x: 1000, y: 0), radius: 5, gravity: 0
  )
  let first = try coordinator.chase(
    now: 0, name: "ball", target: target, actor: actor, package: pkg,
    others: [], config: config, previousPlan: nil, stoppingForStrike: false, random: 0.1)
  if case .shotQueued(let shot, _, let ready, _) = first.0 {
    #expect(shot.reason == "opportunity")
    #expect(ready)
  } else {
    Issue.record("expected opportunity shot")
  }
  var pursuit = try #require(coordinator.pursuits[actor.socialID])
  pursuit.strikeFinished(now: 1, config: config)
  coordinator.pursuits[actor.socialID] = pursuit
  let before = try coordinator.chase(
    now: 1.5, name: "ball", target: target, actor: actor, package: pkg,
    others: [], config: config, previousPlan: nil, stoppingForStrike: false, random: 0.1)
  if case .shotQueued = before.0 { Issue.record("shot ignored cooldown") }
  let after = try coordinator.chase(
    now: 2, name: "ball", target: target, actor: actor, package: pkg,
    others: [], config: config, previousPlan: before.1, stoppingForStrike: false, random: 0.1)
  if case .shotQueued = after.0 {} else { Issue.record("shot did not resume after cooldown") }
}

@MainActor private final class FakeToySink: ToyAttackSink {
  var started: [String] = []
  var ended: [String] = []
  func beginToyAttack(actor: String, clipID: String, direction: String, token: Int) {
    started.append("\(actor):\(clipID):\(direction):\(token)")
  }
  func endToyAttack(actor: String) { ended.append(actor) }
}

@Test @MainActor func toyCoordinatorStartsAttackAndRetreatsForWaitingActor() throws {
  let coordinator = ToyCoordinator()
  let actor = FakeToyBody()
  let sink = FakeToySink()
  let config = try toyConfig()
  coordinator.queuedShots["cat"] = ToyCoordinator.Shot(
    clipID: "bat", kind: .forward, facing: .right, reason: "opportunity")
  if case .started(let shot) = try coordinator.beginStrike(actor: actor, token: 7, sink: sink) {
    #expect(shot.clipID == "bat")
  } else {
    Issue.record("expected strike start")
  }
  #expect(actor.plays == ["bat"])
  #expect(sink.started == ["cat:bat:forward:7"])
  #expect(coordinator.queuedShots["cat"] == nil)
  coordinator.waitingActors.insert("other")
  let target = ToyTargetSnapshot(
    position: WorldPoint(x: 300, y: 100), velocity: WorldPoint(x: 0, y: 0), radius: 5, gravity: 0)
  let retreating = try coordinator.finishStrike(
    now: 1, actor: actor, others: [], target: target, config: config, sink: sink)
  #expect(retreating)
  #expect(actor.moves == [WorldPoint(x: 175, y: 100)])
  #expect(coordinator.seatReservations["cat"] == 175)
  #expect(sink.ended == ["cat"])
}

@MainActor private struct FakeSeatActor: SocialCharacterView {
  let socialID: String
  let socialFoot: WorldPoint
  var socialFacing: Facing = .left
  var socialPose: String = "rest"
  var socialBounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 600)
  var socialScale = 1.0
  var socialBodyLength = 100.0
  func estimatedArrivalSeconds(to point: WorldPoint) throws -> Double { 1 }
}

@Test @MainActor func toyCoordinatorRespectsOccupiedSidesAndReservesWaitingPoint() throws {
  let coordinator = ToyCoordinator()
  let actor = FakeToyBody()
  let pkg = try fakeStrikePackage()
  let config = try toyConfig()
  let target = ToyTargetSnapshot(
    position: WorldPoint(x: 140, y: 110), velocity: WorldPoint(x: 0, y: 0), radius: 5, gravity: 0)
  let occupiedRight = FakeSeatActor(socialID: "other", socialFoot: WorldPoint(x: 180, y: 100))
  let first = coordinator.plan(
    actorID: actor.socialID, actor: actor, package: pkg, isMoving: false,
    others: [occupiedRight], target: target, config: config)
  #expect(first.idealFootX == 100)
  #expect(first.desiredFacing == .right)
  #expect(coordinator.seatReservations["cat"] == 100)
  let occupyingBoth = FakeSeatActor(socialID: "other", socialFoot: WorldPoint(x: 140, y: 100))
  let wait = coordinator.plan(
    actorID: actor.socialID, actor: actor, package: pkg, isMoving: false,
    others: [occupyingBoth], target: target, config: config)
  #expect(wait.choice == .wait)
  #expect(coordinator.waitingActors.contains("cat"))
  let reserved = try #require(wait.idealFootX)
  #expect(abs(reserved - 140) >= config.minimumSeparationBodies * 100)
  #expect(coordinator.seatReservations["cat"] == reserved)
}
@Test func groundBallPredictionRequiresMatchingGroundAndHeightAtTheSamePawTime() {
  let foot = WorldPoint(x: 100, y: 100)
  let paw = [TimedPawPoint(time: 0.5, position: WorldPoint(x: 150, y: 125))]
  func predicts(_ groundY: Double, _ height: Double) -> Bool {
    ToyInteraction.predictsGroundContact(
      paw: paw, foot: foot, ground: WorldPoint(x: 100, y: groundY),
      velocity: WorldPoint(x: 100, y: 0), height: height, verticalVelocity: 0, gravity: 0,
      horizontalRadius: 5, groundYTolerance: 15, heightTolerance: 5)
  }
  #expect(predicts(100, 25))
  #expect(!predicts(130, 25))
  #expect(!predicts(100, 60))
}
@Test @MainActor func groundBallPlanningUsesGroundYAndSeparateHeight() throws {
  let coordinator = ToyCoordinator()
  let actor = FakeToyBody()
  let package = try fakeStrikePackage()
  let config = try toyConfig()
  let ball = ToyTargetSnapshot(
    position: WorldPoint(x: 140, y: 210), velocity: WorldPoint(x: 0, y: 0),
    radius: 5, gravity: -980, groundPosition: WorldPoint(x: 140, y: 200), height: 10)
  let plan = coordinator.plan(
    actorID: actor.socialID, actor: actor, package: package,
    isMoving: false, others: [], target: ball, config: config)
  #expect(plan.choice == .chase)
  #expect(plan.targetFootY == 200)
  let high = ToyTargetSnapshot(
    position: WorldPoint(x: 140, y: 700), velocity: WorldPoint(x: 0, y: 0),
    radius: 5, gravity: -980, groundPosition: WorldPoint(x: 140, y: 200), height: 500)
  let unreachable = coordinator.plan(
    actorID: actor.socialID, actor: actor, package: package,
    isMoving: false, others: [], target: high, config: config)
  #expect(unreachable.choice == .wait)
}

@Test func suspendedFeatherUsesRadiusAndNearestHeightFallback() throws {
  let config = try toyConfig()
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 1000)
  let foot = WorldPoint(x: 400, y: 200)
  let near = StrikeReach(clipID: "low", kind: .forward, minHeight: 0, maxHeight: 50, offsetX: 40)
  let high = StrikeReach(clipID: "high", kind: .up, minHeight: 130, maxHeight: 150, offsetX: 0)
  func plan(_ height: Double, _ radius: Double, _ suspended: Bool) -> ToyPlan {
    ToyInteraction.planWithSeats(
      toy: .init(x: 440, y: foot.y + height), toyRadius: radius, foot: foot,
      facing: .right, bodyLength: 100, sittingHeight: 100, config: config,
      right: [near, high], left: [], occupied: [], bounds: bounds, suspended: suspended)
  }
  // low's unexpanded top is 65, high's bottom is 115: 80 is in the gap.
  #expect(plan(80, 20, true).clipID == "low")  // radius closes the gap
  #expect(plan(80, 0, true).clipID == "low")  // no intersection; nearest gap 15 <= 15
  #expect(plan(90, 0, true).choice == .wait)  // nearest gap 25 > fallback tolerance
  #expect(plan(80, 20, false).choice == .wait)  // ball rules do not expand by lure radius
}

@Test func suspendedFeatherNearClockIgnoresHeightButOutsideRangeStillUsesScreenDistance() throws {
  let config = try toyConfig()
  var pursuit = ToyPursuitState()
  #expect(
    pursuit.observe(now: 0, distanceBodies: 0.9, nearDistanceBodies: 0.1, config: config) == nil)
  #expect(
    pursuit.observe(now: 21, distanceBodies: 0.9, nearDistanceBodies: 0.1, config: config) == nil)
  #expect(
    pursuit.observe(now: 22, distanceBodies: 4.0, nearDistanceBodies: 0.1, config: config) == nil)
  #expect(
    pursuit.observe(now: 26, distanceBodies: 4.0, nearDistanceBodies: 0.1, config: config)
      == nil)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"] != nil))
func realFeatherGapSelectsReachablePounceByCollisionRadius() throws {
  let root = try #require(ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"])
  let url = URL(fileURLWithPath: root).appendingPathComponent("xiashu.character/character.json")
  let pkg = try PackCodec.readCharacter(Data(contentsOf: url)).value
  let scale = 160 / pkg.body.sittingHeight
  let config = try toyConfig()
  let plan = ToyInteraction.planWithSeats(
    toy: .init(x: 1368.6935, y: 613.9971), toyRadius: 25,
    foot: .init(x: 1208.3028, y: 519.6978), facing: .left,
    bodyLength: pkg.body.length * scale, sittingHeight: 160, config: config,
    right: StrikePlacement.reaches(package: pkg, facing: .right, scale: scale),
    left: StrikePlacement.reaches(package: pkg, facing: .left, scale: scale),
    occupied: [.init(footX: 693.92, bodyLength: 177, reservedX: nil)],
    bounds: .init(minX: 140, minY: 72, maxX: 1742, maxY: 978), suspended: true)
  #expect(plan.clipID == "pounce")
  #expect(plan.idealFootX != nil)
  #expect(abs((plan.idealFootX ?? 0) - 1208.3028) <= 0.3 * pkg.body.length * scale)
  print(
    "N1_REAL_GAP choice=\(plan.choice) clip=\(plan.clipID ?? "none") ideal=\(plan.idealFootX ?? 0)")
}

@Test func removingToyCancelsOnlyItsOwnScriptAndReleasesActors() throws {
  let ball = ScriptDefinition(
    id: "toy_ball", kind: .toy, cast: ["cat": ScriptCast()], score: ScriptScore(weight: 1),
    steps: [ScriptStep(kind: .chase, value: "ball")])
  let lure = ScriptDefinition(
    id: "toy_lure", kind: .toy, cast: ["cat": ScriptCast()], score: ScriptScore(weight: 1),
    steps: [ScriptStep(kind: .chase, value: "lure")])
  let engine = ScriptEngine(library: ScriptLibrary(scripts: [ball, lure], issues: []),
    bounds: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 1000), automatic: false)
  let a = MindActor(id: "a", capabilities: [], foot: WorldPoint(x: 0, y: 0), bodyLength: 100)
  let b = MindActor(id: "b", capabilities: [], foot: WorldPoint(x: 200, y: 0), bodyLength: 100)
  #expect(engine.requestToy(scriptID: "toy_ball", actor: a, at: 0))
  #expect(engine.requestToy(scriptID: "toy_lure", actor: b, at: 0))
  _ = engine.tick(at: 0, actors: [a, b])
  engine.cancelToy(named: "ball", at: 1)
  let commands = engine.tick(at: 1, actors: [a, b])
  #expect(commands.contains { $0.actor == "a" && $0.action == .cancel })
  engine.deliver(commands.filter { $0.actor == "a" && $0.action != .cancel }.map { MindFeedback(token: $0.token, success: true) })
  _ = engine.tick(at: 1.1, actors: [a, b])
  #expect(engine.reservations["a"] == nil)
  #expect(engine.reservations["b"] == "toy_lure")
  engine.cancelToy(named: "lure", at: 2)
  let more = engine.tick(at: 2, actors: [a, b])
  #expect(more.contains { $0.actor == "b" && $0.action == .cancel })
  engine.deliver(more.filter { $0.actor == "b" && $0.action != .cancel }.map { MindFeedback(token: $0.token, success: true) })
  _ = engine.tick(at: 2.1, actors: [a, b])
  #expect(engine.reservations["b"] == nil)
}

@Test func toyRemovalCancelsDuringStrikeAndWait() throws {
  for step in [ScriptStep(kind: .strike, value: "ball"), ScriptStep(kind: .wait, durationSec: 60)] {
    let script = ScriptDefinition(id: "toy_ball", kind: .toy, cast: ["cat": ScriptCast()],
      score: ScriptScore(weight: 1), steps: [step])
    let engine = ScriptEngine(library: ScriptLibrary(scripts: [script], issues: []),
      bounds: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 1000), automatic: false)
    let cat = MindActor(id: "cat", capabilities: [], foot: WorldPoint(x: 0, y: 0), bodyLength: 100)
    #expect(engine.requestToy(scriptID: "toy_ball", actor: cat, at: 0))
    _ = engine.tick(at: 0, actors: [cat])
    engine.cancelToy(named: "ball", at: 1)
    let commands = engine.tick(at: 1, actors: [cat])
    #expect(commands.contains { $0.actor == "cat" && $0.action == .cancel })
  }
}

@Test func pursuitBeyondFiveBodiesKeepsTrackingUntilTwentySecondsWithoutNear() throws {
  let config = try toyConfig()
  for _ in ["ball", "lure"] {
    var pursuit = ToyPursuitState()
    #expect(pursuit.observe(now: 0, distanceBodies: 5.1, config: config) == nil)
    #expect(pursuit.observe(now: 3.1, distanceBodies: 5.1, config: config) == nil)
    #expect(pursuit.observe(now: 19.9, distanceBodies: 5.1, config: config) == nil)
    #expect(pursuit.observe(now: 20, distanceBodies: 5.1, config: config) == "no_near_20s")
  }
}

@Test func heldBallPausesTheTwentySecondChaseClock() throws {
  let config = try toyConfig()
  var pursuit = ToyPursuitState()
  #expect(pursuit.observe(now: 0, distanceBodies: 5, config: config) == nil)
  pursuit.pause(now: 5)
  pursuit.resume(now: 35)
  #expect(pursuit.observe(now: 49.9, distanceBodies: 5, config: config) == nil)
  #expect(pursuit.observe(now: 50, distanceBodies: 5, config: config) == "no_near_20s")
}

@Test func reachableSidePoseStrikePreferredOverSeatedStrike() throws {
  let c = try toyConfig()
  let side = StrikeReach(clipID: "bat", kind: .forward, minHeight: 0, maxHeight: 100, offsetX: 80)
  let seated = StrikeReach(clipID: "swat", kind: .up, minHeight: 0, maxHeight: 150, offsetX: 20)
  func choose(_ height: Double) -> ToyPlan {
    ToyInteraction.planWithSeats(
      toy: .init(x: 200, y: height), toyRadius: 0, foot: .init(x: 180, y: 0),
      facing: .right, bodyLength: 100, sittingHeight: 100, config: c,
      right: [side, seated], left: [], occupied: [],
      bounds: .init(minX: 0, minY: 0, maxX: 500, maxY: 500))
  }
  #expect(choose(50).clipID == "bat")
  #expect(choose(140).clipID == "swat")
}
