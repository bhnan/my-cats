import Core
import Foundation
import PetPackKit
import Testing

@testable import Mind

@Test func startleTriggersRespectDistanceSpeedSensitivityAndCooldown() {
  let p = FearParameters(sensitivity: 1, petApproachMaxSpeed: 800)
  let foot = WorldPoint(x: 100, y: 100)
  #expect(
    !FearCoordinator.triggers(
      .mouseMotion(point: foot, speed: 800, enteredMask: true), foot: foot, bodyLength: 100,
      parameters: p))
  #expect(
    FearCoordinator.triggers(
      .mouseMotion(point: foot, speed: 801, enteredMask: true), foot: foot, bodyLength: 100,
      parameters: p))
  #expect(
    !FearCoordinator.triggers(
      .mouseMotion(point: .init(x: 250, y: 100), speed: 1501, enteredMask: false), foot: foot,
      bodyLength: 100, parameters: p))
  #expect(
    !FearCoordinator.triggers(
      .mouseMotion(point: .init(x: 251, y: 100), speed: 1501, enteredMask: false), foot: foot,
      bodyLength: 100, parameters: p))
  #expect(
    FearCoordinator.triggers(
      .ballPassing(point: foot, groundSpeed: 401), foot: foot, bodyLength: 100, parameters: p))
  #expect(
    !FearCoordinator.triggers(
      .ballPassing(point: foot, groundSpeed: 400), foot: foot, bodyLength: 100, parameters: p))
  #expect(
    FearCoordinator.triggers(
      .ballLanding(point: .init(x: 250, y: 100)), foot: foot, bodyLength: 100, parameters: p))
  #expect(
    FearCoordinator.triggers(
      .sprintingCat(point: .init(x: 300, y: 100)), foot: foot, bodyLength: 100, parameters: p))
  #expect(
    !FearCoordinator.triggers(
      .ambush(point: foot), foot: foot, bodyLength: 100,
      parameters: .init(sensitivity: 0, petApproachMaxSpeed: 800)))
  var fear = FearCoordinator()
  #expect(
    fear.observe(.ambush(point: foot), now: 0, foot: foot, bodyLength: 100, parameters: p) == 0.5)
  #expect(
    fear.observe(.lifted(point: foot), now: 19.99, foot: foot, bodyLength: 100, parameters: p)
      == nil)
  #expect(
    fear.observe(.lifted(point: foot), now: 20, foot: foot, bodyLength: 100, parameters: p) == 0.5)
}
@Test func threatToHideAndRecoveryChainAndGentlePetting() throws {
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 600)
  let folder = WorldFolder(id: "f", bounds: .init(minX: 450, minY: 100, maxX: 500, maxY: 150))
  let world = WorldSnapshot(
    available: bounds, frontWindow: nil, folders: [folder], foldersAuthorized: true)
  let foot = WorldPoint(x: 300, y: 100)
  let threat = WorldPoint(x: 100, y: 100)
  let place = try #require(
    FearCoordinator.hidePoint(
      foot: foot, threat: threat, bodyLength: 100,
      sittingHeight: 100, world: world, occupiedFolders: []))
  #expect(place == .init(x: 550, y: 100))
  let fallback = try #require(
    FearCoordinator.hidePoint(
      foot: foot, threat: threat, bodyLength: 100,
      sittingHeight: 100, world: world, occupiedFolders: ["f"]))
  #expect(fallback == .init(x: 700, y: 100))
  var f = FearCoordinator()
  let params = FearParameters(sensitivity: 1, petApproachMaxSpeed: 800)
  _ = f.observe(.ambush(point: threat), now: 0, foot: foot, bodyLength: 100, parameters: params)
  let fled = f.startFlee(to: place)
  let arrived = f.arrived(canCower: true)
  let still = f.updateFear(0.3)
  let recovered = f.updateFear(0.29)
  #expect(fled && arrived && !still && recovered)
  f.finishedRecovery()
  #expect(f.phase == .calm)
  #expect(FearCoordinator.mayPet(fear: 0.2, approachSpeed: 500, parameters: params))
  #expect(!FearCoordinator.mayPet(fear: 0.51, approachSpeed: 500, parameters: params))
  #expect(!FearCoordinator.mayPet(fear: 0.2, approachSpeed: 801, parameters: params))
}

@Test func threatStartsCompleteEscapeAndRecoveryScript() throws {
  let configURL = URL(fileURLWithPath: "Resources/config/needs-default.json")
  let defaults = try JSONDecoder().decode(
    [String: PackJSON].self, from: Data(contentsOf: configURL))
  let parameters = try NeedsParameters.fromPersonality(defaults)
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 600)
  let engine = ScriptEngine(
    library: .init(scripts: [], issues: []), bounds: bounds, automatic: false)
  engine.registerNeeds(actor: "b", parameters: parameters, at: 0)
  let actor = MindActor(
    id: "b",
    capabilities: [
      "fear.startle", "move.run", "fear.cower.in",
      "fear.cower.loop", "fear.cower.out",
    ], foot: .init(x: 300, y: 100), bodyLength: 100)
  #expect(
    engine.requestStartle(actor: actor, refuge: .init(x: 800, y: 100), fearIncrement: 0.5, at: 0))
  #expect((engine.needsState(actor: "b")?.fear ?? 0) >= 0.5)
  let expected: [MindAction] = [
    .play(capability: "fear.startle", count: 1, duration: nil, until: nil),
    .goWithGait(.init(x: 800, y: 100), "run"),
    .play(capability: "fear.cower.in", count: 1, duration: nil, until: nil),
    .play(capability: "fear.cower.loop", count: nil, duration: nil, until: "fearBelow"),
    .play(capability: "fear.cower.out", count: 1, duration: nil, until: nil),
  ]
  for (i, action) in expected.enumerated() {
    let commands = engine.tick(at: Double(i), actors: [actor])
    #expect(commands.count == 1 && commands[0].action == action)
    if let command = commands.first { engine.deliver([.init(token: command.token, success: true)]) }
  }
  _ = engine.tick(at: 6, actors: [actor])
  #expect(engine.history.contains { $0.script == "__startle_b" && $0.event == "complete" })
}

@Test func liftedCatQueuesStartleAfterInterruptedScriptCleanup() {
  let idle = ScriptDefinition(
    id: "idle_test", kind: .autonomous,
    cast: ["cat": .init()], score: .init(weight: 1),
    steps: [.init(kind: .wait, value: "timer", durationSec: 30)],
    onCancel: [.init(kind: .pose, value: "rest")])
  let engine = ScriptEngine(
    library: .init(scripts: [idle], issues: []),
    bounds: .init(minX: 0, minY: 0, maxX: 1000, maxY: 600), automatic: true)
  let actor = MindActor(
    id: "b", capabilities: ["fear.startle", "move.run"],
    foot: .init(x: 100, y: 100), bodyLength: 100)
  _ = engine.tick(at: 0, actors: [actor])
  #expect(engine.beginHandling(actor: "b", at: 1))
  engine.endHandling(actor: "b", lifted: true, at: 2)
  #expect(
    engine.requestStartle(actor: actor, refuge: .init(x: 500, y: 100), fearIncrement: 0.5, at: 2))
  for t in 2..<10 {
    let commands = engine.tick(at: Double(t), actors: [actor])
    for command in commands { engine.deliver([.init(token: command.token, success: true)]) }
  }
  #expect(
    engine.history.contains { $0.actor == "b" && $0.script == "__startle_b" && $0.event == "start" }
  )
}
