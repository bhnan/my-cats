import Core
import Foundation
import PetPackKit
import Testing

@testable import Mind

@MainActor private struct FakeSocialCharacter: SocialCharacterView {
  var socialID: String
  var socialFoot: WorldPoint
  var socialFacing: Facing = .right
  var socialPose: String = "rest"
  var socialBounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 600)
  var socialScale: Double = 1
  var socialBodyLength: Double = 100
  func estimatedArrivalSeconds(to point: WorldPoint) throws -> Double {
    hypot(point.x - socialFoot.x, point.y - socialFoot.y) / 50
  }
}

@Test @MainActor func socialPlanUsesOnlyBodyViewForMeetingAndArrival() throws {
  let script = ScriptDefinition(
    id: "greeting", kind: .social, cast: ["a": ScriptCast(), "b": ScriptCast()],
    score: ScriptScore(weight: 1),
    steps: [
      ScriptStep(kind: .goto, value: "greeting:a", actor: "a", distanceBodies: 1),
      ScriptStep(kind: .goto, value: "greeting:b", actor: "b", distanceBodies: 1),
    ])
  let a = FakeSocialCharacter(socialID: "a", socialFoot: WorldPoint(x: 100, y: 100))
  let b = FakeSocialCharacter(socialID: "b", socialFoot: WorldPoint(x: 300, y: 100))
  let cats: [any SocialCharacterView] = [a, b]
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 600)
  let plan = try #require(
    SocialPlan.make(
      script: script, cast: ["a": "a", "b": "b"], cats: cats, pair: nil, bounds: bounds))
  #expect(plan.target("greeting", slot: "a", cats: cats) == WorldPoint(x: 150, y: 100))
  #expect(plan.target("greeting", slot: "b", cats: cats) == WorldPoint(x: 250, y: 100))
  #expect(plan.arrivalEstimates(script: script, cats: cats) == ["a": 1, "b": 1])
  #expect(plan.direction("actor", slot: "a", cats: cats) == .right)
}

@Test @MainActor func socialCoordinatorSelectsAndAtomicallyReservesTwoFakeActors() throws {
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 600)
  let actors = [
    MindActor(id: "a", capabilities: [], foot: WorldPoint(x: 100, y: 100), bodyLength: 100),
    MindActor(id: "b", capabilities: [], foot: WorldPoint(x: 300, y: 100), bodyLength: 100),
  ]
  let characters: [any SocialCharacterView] = [
    FakeSocialCharacter(socialID: "a", socialFoot: actors[0].foot),
    FakeSocialCharacter(socialID: "b", socialFoot: actors[1].foot),
  ]
  let script = ScriptDefinition(
    id: "greeting", kind: .social, cast: ["a": ScriptCast(), "b": ScriptCast()],
    score: ScriptScore(weight: 1),
    steps: [
      ScriptStep(kind: .goto, value: "greeting:a", actor: "a", distanceBodies: 1),
      ScriptStep(kind: .goto, value: "greeting:b", actor: "b", distanceBodies: 1),
    ])
  let engine = ScriptEngine(library: ScriptLibrary(scripts: [script], issues: []), bounds: bounds)
  let coordinator = SocialCoordinator(seed: 42)
  let result = try #require(
    coordinator.selectAndReserve(
      now: 1, engine: engine, scripts: [script], actors: actors, characters: characters,
      pair: nil, bounds: bounds, trigger: "greeting"))
  #expect(Set(result.selection.cast.values) == ["a", "b"])
  #expect(engine.reservations == ["a": "greeting", "b": "greeting"])
  #expect(result.estimates.count == 2)
  #expect(
    coordinator.selectAndReserve(
      now: 2, engine: engine, scripts: [script], actors: actors, characters: characters,
      pair: nil, bounds: bounds, trigger: "greeting") == nil)
}

@Test @MainActor func objectCoordinatorReservesAndInvalidatesMovedFolder() throws {
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 600)
  let folder = WorldFolder(id: "f", bounds: WorldRect(minX: 400, minY: 200, maxX: 464, maxY: 264))
  let snapshot = WorldSnapshot(
    available: bounds, frontWindow: nil, folders: [folder], foldersAuthorized: true)
  let gone = WorldSnapshot(
    available: bounds, frontWindow: nil, folders: [], foldersAuthorized: true)
  let actor = MindActor(
    id: "a", capabilities: [], foot: WorldPoint(x: 100, y: 100), bodyLength: 100,
    footprint: WorldRect(minX: -40, minY: 0, maxX: 40, maxY: 100))
  let character = FakeSocialCharacter(socialID: "a", socialFoot: actor.foot)
  let script = ScriptDefinition(
    id: "folder_perch", kind: .object, cast: ["cat": ScriptCast()], score: ScriptScore(weight: 1),
    steps: [ScriptStep(kind: .wait, value: "timer", durationSec: 10)])
  let engine = ScriptEngine(library: ScriptLibrary(scripts: [script], issues: []), bounds: bounds)
  let coordinator = ObjectCoordinator(interval: 1, seed: 42)
  let assignment = try #require(
    coordinator.selectAndReserve(
      now: 2, engine: engine, scripts: [script], actors: [actor], eligible: ["a"],
      characters: [character], snapshot: snapshot))
  #expect(assignment.claim.folder == folder)
  #expect(assignment.claim.place == .top)
  #expect(
    coordinator.selectAndReserve(
      now: 3, engine: engine, scripts: [script], actors: [actor], eligible: ["a"],
      characters: [character], snapshot: snapshot) == nil)
  #expect(coordinator.reconcile(snapshot: gone, engine: engine, now: 4) == [assignment.claim])
  #expect(coordinator.reconcile(snapshot: gone, engine: engine, now: 5).isEmpty)
}

@Test func topEdgeFolderFallsBackBelowLabelWithTheChosenPoseFootprint() throws {
  let screen = WorldRect(minX: 0, minY: 75, maxX: 1920, maxY: 1050)
  let folder = WorldFolder(id: "top", bounds: .init(minX: 146, minY: 1002, maxX: 210, maxY: 1066))
  let snapshot = WorldSnapshot(available: screen, frontWindow: nil, folders: [folder], foldersAuthorized: true)
  let sitting = WorldRect(minX: -75, minY: 0, maxX: 75, maxY: 160)
  let sleeping = WorldRect(minX: -100, minY: 0, maxX: 100, maxY: 80)
  let actor = MindActor(id: "a", tags: ["cat"], capabilities: ["move.walk", "sleep"],
    foot: .init(x: 500, y: 300), bodyLength: 150,
    movementBounds: .init(minX: 300, minY: 100, maxX: 1600, maxY: 700),
    footprint: .init(minX: -300, minY: -100, maxX: 300, maxY: 400),
    folderFootprints: ["rest.right": sitting, "rest.left": sitting,
                       "sleep.right": sleeping, "sleep.left": sleeping])
  for (scriptName, footprint) in [("folder_perch", sitting), ("folder_nap", sleeping)] {
    let script = ScriptDefinition(id: scriptName, kind: .object, cast: ["cat": .init()],
      score: .init(weight: 1), steps: [])
    var director = FolderDirector(interval: 1, seed: 42)
    var diagnostics: [String] = []
    let selected = director.select(now: 2, scripts: [script], actors: [actor],
      eligible: ["a"], snapshot: snapshot, reservations: .init(), onExcluded: { diagnostics.append($0) })
    let claim = try #require(selected)
    #expect(claim.place == .below)
    let extent = footprint.offsetBy(x: claim.foot.x, y: claim.foot.y)
    #expect(extent.maxY <= folder.bounds.minY - FolderGeometry.labelClearancePoints)
    #expect(abs((extent.minX + extent.maxX) / 2 - (folder.bounds.minX + folder.bounds.maxX) / 2) < 0.001)
    #expect(screen.contains(.init(x: extent.minX, y: extent.minY)))
    #expect(screen.contains(.init(x: extent.maxX, y: extent.maxY)))
    #expect(diagnostics.contains { $0.contains("place=top") && $0.contains("reason=") && $0.contains("foot=(") })
  }
}

@Test func folderOutsideNormalTransitReturnsToSafeBoundsBeforeOtherScripts() throws {
  let screen = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800)
  let normal = WorldRect(minX: 100, minY: 100, maxX: 900, maxY: 600)
  let script = ScriptDefinition(id: "folder_beside", kind: .object, cast: ["cat": .init()],
    score: .init(weight: 1), steps: [.init(kind: .goto, value: "object"), .init(kind: .wait, value: "timer", durationSec: 20)],
    onCancel: [.init(kind: .pose, value: "rest")])
  let engine = ScriptEngine(library: .init(scripts: [script], issues: []), bounds: screen, automatic: false)
  let actor = MindActor(id: "a", capabilities: [], foot: .init(x: 300, y: 300), bodyLength: 100, movementBounds: normal)
  #expect(engine.requestObject(scriptID: "folder_beside", actor: actor, point: .init(x: 500, y: 650), facing: .left, at: 0))
  _ = engine.tick(at: 0, actors: [actor])
  let run = try #require(engine.active["a"])
  #expect(run.script.steps.last?.kind == .goto && run.script.steps.last?.point == .init(x: 500, y: 600))
  #expect(run.script.onCancel?.last?.point == .init(x: 500, y: 600))
}

@Test func interruptedFolderCanRetreatBackToNormalBounds() {
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800)
  let engine = ScriptEngine(library: .init(scripts: [], issues: []), bounds: bounds, automatic: false)
  let actor = MindActor(id: "a", capabilities: [], foot: .init(x: 500, y: 650), bodyLength: 100)
  let safe = WorldPoint(x: 500, y: 600)
  #expect(engine.requestFolderSafetyRetreat(actor: actor, destination: safe, at: 1))
  #expect(engine.tick(at: 1, actors: [actor]).contains { $0.actor == "a" && $0.action == .go(safe) })
}

@Test @MainActor func socialCoordinatorJointTimelinePrewarmsPlaysChainAndAppliesExitOnce() throws {
  let json = """
    {"format":"mycats.pair/1","id":"ab","characters":["a","b"],"canvas":{"width":100,"height":100},"hubs":{},"masks":[],"clips":[
      {"id":"in","capabilities":["joint.cuddle.in"],"segments":[{"name":"once","file":"in.mov","frames":2}],"first":[{"character":"a","foot":{"x":25,"y":75},"pose":"sleep","facing":"right"},{"character":"b","foot":{"x":75,"y":75},"pose":"sleep","facing":"left"}],"entryCrossfadeFrames":1,"scales":[{"character":"a","pairToSingle":1},{"character":"b","pairToSingle":1}],"scaleGroup":"cuddle"},
      {"id":"loop","capabilities":["joint.cuddle.loop"],"segments":[{"name":"loop","file":"loop.mov","frames":2}],"scales":[{"character":"a","pairToSingle":1},{"character":"b","pairToSingle":1}],"scaleGroup":"cuddle"},
      {"id":"out","capabilities":["joint.cuddle.out"],"segments":[{"name":"once","file":"out.mov","frames":2}],"last":[{"character":"a","foot":{"x":25,"y":75},"pose":"sleep","facing":"right"},{"character":"b","foot":{"x":75,"y":75},"pose":"sleep","facing":"left"}],"exitCrossfadeFrames":1,"scales":[{"character":"a","pairToSingle":1},{"character":"b","pairToSingle":1}],"scaleGroup":"cuddle"}
    ]}
    """
  let package = try JSONDecoder().decode(PairPackage.self, from: Data(json.utf8))
  let script = ScriptDefinition(
    id: "cuddle", kind: .social, cast: ["a": ScriptCast(), "b": ScriptCast()],
    score: ScriptScore(weight: 1), steps: [ScriptStep(kind: .joint, value: "joint.cuddle")])
  let execution = try #require(SocialExecution(script: script, cast: ["a": "a", "b": "b"]))
  let command = try #require(execution.tick(at: 0).first)
  #expect(!execution.interrupt())
  let layout = try #require(
    PairLayout(
      canvas: package.canvas, scale: 1, midpoint: WorldPoint(x: 200, y: 200),
      bounds: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 600), mirrored: false))
  let coordinator = SocialCoordinator(seed: 42)
  try coordinator.beginJoint(
    command: command, package: package, capability: "joint.cuddle", layout: layout,
    actors: ["a", "b"], cuddleLoops: 3)
  #expect(throws: SocialCoordinatorError.jointAlreadyActive) {
    try coordinator.beginJoint(
      command: command, package: package, capability: "joint.cuddle",
      layout: layout, actors: ["a", "b"], cuddleLoops: 3)
  }
  if case .waiting = coordinator.advanceJoint(tick: 100, ready: false) {
  } else {
    Issue.record("must wait for prewarm")
  }
  if case .frame(let run, let elapsed, let frame, let applyExit, let started) =
    coordinator.advanceJoint(tick: 110, ready: true)
  {
    #expect(started)
    #expect(elapsed == 0)
    #expect(frame.reference.clip == "in")
    #expect(!applyExit)
    #expect(run.timeline.totalFrames == 10)
  } else {
    Issue.record("expected entry")
  }
  if case .frame(_, _, let frame, let applyExit, _) = coordinator.advanceJoint(
    tick: 112, ready: false)
  {
    #expect(frame.reference.clip == "loop")
    #expect(!applyExit)
  } else {
    Issue.record("expected loop")
  }
  if case .frame(_, _, let frame, let applyExit, _) = coordinator.advanceJoint(
    tick: 119, ready: false)
  {
    #expect(frame.reference.clip == "out")
    #expect(applyExit)
  } else {
    Issue.record("expected exit")
  }
  if case .complete(_, let applyExit) = coordinator.advanceJoint(tick: 120, ready: false) {
    #expect(!applyExit)
  } else {
    Issue.record("expected completion")
  }
  coordinator.finishJoint(engine: nil)
  #expect(coordinator.joint == nil)
  execution.deliver([MindFeedback(token: command.token, success: true)])
  _ = execution.tick(at: 1)
  #expect(execution.status == .completed)

  // A press during the first cuddle loop skips only future loops; it must
  // still draw the authored closing clip and restore both exit placements.
  for releaseDuringClosing in [false, true] {
    let handoff = SocialCoordinator(seed: 42)
    try handoff.beginJoint(
      command: command, package: package, capability: "joint.cuddle",
      layout: layout, actors: ["a", "b"], cuddleLoops: 3)
    _ = handoff.advanceJoint(tick: 100, ready: true)
    _ = handoff.advanceJoint(tick: 102, ready: true)
    #expect(handoff.requestHandlingExit(tick: 102))
    var gesture = HandlingGesture()
    let pointer = WorldPoint(x: 100, y: 100)
    gesture.begin(actor: "a", point: pointer, time: 0, jointPlaying: true)
    #expect(
      gesture.update(
        point: pointer, time: 1, buttonDown: true, jointPlaying: true,
        supportsHold: true, finishingJointChain: true
      ).isEmpty)
    if case .frame(_, _, let closing, _, _) = handoff.advanceJoint(tick: 104, ready: true) {
      #expect(closing.reference.clip == "out")
    } else {
      Issue.record("must play the closing segment before restoring singles")
    }
    if releaseDuringClosing {
      #expect(
        gesture.update(
          point: pointer, time: 2, buttonDown: false, jointPlaying: true,
          supportsHold: true, finishingJointChain: true) == [.cancelled("a")])
    }
    if case .complete(_, let applyExit) = handoff.advanceJoint(tick: 105, ready: true) {
      #expect(applyExit)  // both cats are placed at the authored exit
    } else {
      Issue.record("accelerated closing segment must finish")
    }
    handoff.finishJoint(engine: nil)
    let after = gesture.update(
      point: pointer, time: 7, buttonDown: !releaseDuringClosing,
      jointPlaying: false, supportsHold: true, finishingJointChain: true)
    #expect(after == (releaseDuringClosing ? [] : [.began("a", .hold)]))
  }
}

@Test @MainActor func encounterTriggersAttentionThenReservesSocialScript() throws {
  let config = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .appendingPathComponent("Resources/config/needs-default.json")
  let values = try JSONDecoder().decode([String: PackJSON].self, from: Data(contentsOf: config))
  let params = try NeedsParameters.fromPersonality(values)
  var needs = NeedsState(parameters: params)
  needs.social = 0.8
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 600)
  let actors = [
    MindActor(
      id: "a", capabilities: ["attend"], stateFlags: ["sitting"], foot: .init(x: 100, y: 100),
      bodyLength: 100, needs: needs),
    MindActor(
      id: "b", capabilities: ["attend"], stateFlags: ["sitting"], foot: .init(x: 200, y: 100),
      bodyLength: 100, needs: needs),
  ]
  let characters: [any SocialCharacterView] = actors.map {
    FakeSocialCharacter(socialID: $0.id, socialFoot: $0.foot)
  }
  let script = ScriptDefinition(
    id: "greeting", kind: .social, cast: ["a": .init(), "b": .init()], score: .init(weight: 1),
    steps: [
      .init(kind: .goto, value: "greeting:a", actor: "a", distanceBodies: 1),
      .init(kind: .goto, value: "greeting:b", actor: "b", distanceBodies: 1),
    ])
  let engine = ScriptEngine(
    library: .init(scripts: [script], issues: []), bounds: bounds, automatic: false)
  let coordinator = SocialCoordinator(seed: 42)
  #expect(
    coordinator.selectAndReserve(
      now: 0, engine: engine, scripts: [script], actors: actors, characters: characters, pair: nil,
      bounds: bounds) == nil)
  let first = engine.tick(at: 0, actors: actors)
  #expect(first.count == 2)
  engine.deliver(first.map { .init(token: $0.token, success: true) })
  let second = engine.tick(at: 1, actors: actors)
  #expect(second.count == 2)
  engine.deliver(second.map { .init(token: $0.token, success: true) })
  _ = engine.tick(at: 2, actors: actors)
  let selection = try #require(
    coordinator.selectAndReserve(
      now: 3, engine: engine, scripts: [script], actors: actors, characters: characters, pair: nil,
      bounds: bounds))
  #expect(selection.selection.scriptID == "greeting")
  #expect(Set(selection.selection.cast.values) == ["a", "b"])
}

@Test @MainActor func sleepNextPreservesSleeperFacingAndAlignsAwakeCat() throws {
  let json = """
    {"format":"mycats.pair/1","id":"ab","characters":["a","b"],"canvas":{"width":200,"height":100},"hubs":{},"masks":[],"clips":[{"id":"in","capabilities":["joint.cuddle.in"],"segments":[{"name":"once","file":"in.mov","frames":2}],"first":[{"character":"a","foot":{"x":50,"y":75},"pose":"sleep","facing":"right"},{"character":"b","foot":{"x":150,"y":75},"pose":"sleep","facing":"right"}],"scales":[{"character":"a","pairToSingle":1},{"character":"b","pairToSingle":1}],"scaleGroup":"cuddle"}]}
    """
  let package = try JSONDecoder().decode(PairPackage.self, from: Data(json.utf8))
  let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(
    "Resources/scripts")
  let script = try #require(
    ScriptLibrary.load(directory: root).scripts.first { $0.id == "sleep_next" })
  let sleeper = FakeSocialCharacter(
    socialID: "a", socialFoot: .init(x: 500, y: 300), socialFacing: .left, socialPose: "sleep")
  let awake = FakeSocialCharacter(
    socialID: "b", socialFoot: .init(x: 700, y: 300), socialFacing: .right)
  let cats: [any SocialCharacterView] = [sleeper, awake]
  let plan = try #require(
    SocialPlan.make(
      script: script, cast: ["a": "a", "b": "b"], cats: cats, pair: package,
      bounds: .init(minX: 0, minY: 0, maxX: 1000, maxY: 600)))
  let layout = try #require(plan.pairLayout)
  #expect(layout.mirrored)
  #expect(layout.facing(of: try #require(plan.entryByActor["a"])) == .left)
  #expect(plan.direction("jointFacing", slot: "b", cats: cats) == .left)
  #expect(
    script.steps.contains { $0.kind == .face && $0.actor == "b" && $0.value == "jointFacing:b" })
}

@Test @MainActor func v2SocialCursorDestinationUsesSnapshot() throws {
  let script = ScriptDefinition(
    format: "mycats.scripts/2", id: "cursor-test", kind: .social,
    cast: ["a": .init(), "b": .init()], score: .init(weight: 1),
    steps: [.init(kind: .goto, value: "cursor", actor: "a", gait: "run")])
  let cats: [any SocialCharacterView] = [
    FakeSocialCharacter(socialID: "a", socialFoot: .init(x: 100, y: 100)),
    FakeSocialCharacter(socialID: "b", socialFoot: .init(x: 300, y: 100)),
  ]
  let point = WorldPoint(x: 400, y: 300)
  let plan = try #require(
    SocialPlan.make(
      script: script, cast: ["a": "a", "b": "b"], cats: cats, pair: nil,
      bounds: .init(minX: 0, minY: 0, maxX: 1000, maxY: 600), cursor: point))
  #expect(plan.target("cursor", slot: "a", cats: cats) == point)
  #expect(plan.arrivalEstimates(script: script, cats: cats)?["a"] != nil)
}

@Test @MainActor func encounterWaitsForHigherPriorityReactionInsteadOfDroppingIt() throws {
  let config = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .appendingPathComponent("Resources/config/needs-default.json")
  let params = try NeedsParameters.fromPersonality(
    JSONDecoder().decode([String: PackJSON].self, from: Data(contentsOf: config)))
  let needs = NeedsState(parameters: params)
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 600)
  let actors = [
    MindActor(
      id: "a", capabilities: ["react.tap"], stateFlags: ["sitting"], foot: .init(x: 100, y: 100),
      bodyLength: 100, needs: needs),
    MindActor(
      id: "b", capabilities: [], stateFlags: ["sitting"], foot: .init(x: 200, y: 100),
      bodyLength: 100, needs: needs),
  ]
  let cats: [any SocialCharacterView] = actors.map {
    FakeSocialCharacter(socialID: $0.id, socialFoot: $0.foot)
  }
  let greeting = ScriptDefinition(
    id: "greeting", kind: .social, cast: ["a": .init(), "b": .init()], score: .init(weight: 1),
    steps: [
      .init(kind: .goto, value: "greeting:a", actor: "a"),
      .init(kind: .goto, value: "greeting:b", actor: "b"),
    ])
  let tap = ScriptDefinition(
    id: "tap", kind: .reaction, cast: ["cat": .init(needs: ["react.tap"])], score: .init(weight: 1),
    steps: [.init(kind: .wait, value: "timer", timeoutSec: 20, durationSec: 10)])
  let engine = ScriptEngine(
    library: .init(scripts: [greeting, tap], issues: []), bounds: bounds, automatic: false)
  engine.react(.tap("a"), at: 0, actors: actors)
  _ = engine.tick(at: 0, actors: actors)
  let coordinator = SocialCoordinator(seed: 42)
  #expect(
    coordinator.selectAndReserve(
      now: 0, engine: engine, scripts: [greeting], actors: actors, characters: cats, pair: nil,
      bounds: bounds) == nil)
  let attention = engine.tick(at: 0.5, actors: actors)
  engine.deliver(attention.map { .init(token: $0.token, success: true) })
  _ = engine.tick(at: 1, actors: actors)
  #expect(
    coordinator.selectAndReserve(
      now: 3, engine: engine, scripts: [greeting], actors: actors, characters: cats, pair: nil,
      bounds: bounds) == nil)
  _ = engine.tick(at: 10.1, actors: actors)
  let selected = coordinator.selectAndReserve(
    now: 10.2, engine: engine, scripts: [greeting], actors: actors, characters: cats, pair: nil,
    bounds: bounds)
  #expect(selected?.selection.scriptID == "greeting")
}

@Test @MainActor func sleepNearEdgeFallsBackToSingleCatsWhenPairCanvasDoesNotFit() throws {
  let json = """
    {"format":"mycats.pair/1","id":"ab","characters":["a","b"],"canvas":{"width":200,"height":100},"hubs":{},"masks":[],"clips":[{"id":"in","capabilities":["joint.cuddle.in"],"segments":[{"name":"once","file":"in.mov","frames":2}],"first":[{"character":"a","foot":{"x":50,"y":75},"pose":"sleep","facing":"right"},{"character":"b","foot":{"x":150,"y":75},"pose":"sleep","facing":"right"}],"scales":[{"character":"a","pairToSingle":1},{"character":"b","pairToSingle":1}],"scaleGroup":"cuddle"}]}
    """
  let pair = try JSONDecoder().decode(PairPackage.self, from: Data(json.utf8))
  let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(
    "Resources/scripts")
  let script = try #require(
    ScriptLibrary.load(directory: root).scripts.first { $0.id == "sleep_next" })
  let sleeper = FakeSocialCharacter(
    socialID: "a", socialFoot: .init(x: 20, y: 100), socialFacing: .right, socialPose: "sleep")
  let awake = FakeSocialCharacter(
    socialID: "b", socialFoot: .init(x: 300, y: 100), socialFacing: .left)
  let cats: [any SocialCharacterView] = [sleeper, awake]
  let plan = try #require(
    SocialPlan.make(
      script: script, cast: ["a": "a", "b": "b"], cats: cats, pair: pair,
      bounds: .init(minX: 0, minY: 0, maxX: 1000, maxY: 600)))
  #expect(plan.pairLayout == nil)
  #expect(plan.target("sleepNext", slot: "b", cats: cats) == .init(x: 120, y: 100))
  #expect(plan.direction("jointFacing", slot: "b", cats: cats) == .left)
}

@Test @MainActor func importedCustomEncounterCompetesAndCanBeSelected() throws {
  let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: directory) }
  let json = """
    {"format":"mycats.scripts/2","id":"custom_meet","kind":"social",
     "cast":{"a":{},"b":{}},"when":{"trigger":"encounter"},
     "score":{"weight":10000},"steps":[{"actor":"a","wait":"timer","durationSec":1}]}
    """
  try Data(json.utf8).write(to: directory.appendingPathComponent("custom.scripts.json"))
  let imported = try ScriptLibrary.load(directory: directory)
  #expect(imported.issues.isEmpty)
  let greeting = ScriptDefinition(
    id: "greeting", kind: .social, cast: ["a": ScriptCast(), "b": ScriptCast()],
    score: ScriptScore(weight: 1),
    steps: [ScriptStep(kind: .wait, value: "timer", actor: "a", durationSec: 1)])
  let scripts = imported.scripts + [greeting]
  let defaults = try JSONDecoder().decode(
    [String: PackJSON].self,
    from: Data(contentsOf: URL(fileURLWithPath: "Resources/config/needs-default.json")))
  let p = try NeedsParameters.fromPersonality([:], defaults: defaults)
  var n1 = NeedsState(parameters: p)
  var n2 = NeedsState(parameters: p)
  // Passive encounters do not use the autonomous 0.15 gate.
  n1.social = 0.05
  n2.social = 0.15
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 600)
  let actors = [
    MindActor(id: "a", capabilities: [], foot: .init(x: 200, y: 200), bodyLength: 100, needs: n1),
    MindActor(id: "b", capabilities: [], foot: .init(x: 300, y: 200), bodyLength: 100, needs: n2),
  ]
  let cats: [any SocialCharacterView] = actors.map {
    FakeSocialCharacter(socialID: $0.id, socialFoot: $0.foot)
  }
  let engine = ScriptEngine(library: imported, bounds: bounds, automatic: false)
  let coordinator = SocialCoordinator(seed: 42)
  var draw: EncounterDraw?
  coordinator.onEncounterDraw = { draw = $0 }
  #expect(
    coordinator.selectAndReserve(
      now: 0, engine: engine, scripts: scripts, actors: actors, characters: cats, pair: nil,
      bounds: bounds) == nil)
  let choice = try #require(
    coordinator.selectAndReserve(
      now: 3, engine: engine, scripts: scripts, actors: actors, characters: cats, pair: nil,
      bounds: bounds))
  #expect(choice.selection.scriptID == "custom_meet")
  let weights = try #require(draw).candidates
  #expect(weights.contains { $0.action == .greeting })
  let custom = try #require(weights.first { $0.action == .custom && $0.initiator == "custom_meet" })
  #expect(abs(custom.base - 1000) < 1e-9)
  #expect(custom.freshness == 3)
  #expect(Set(engine.reservations.keys) == ["a", "b"])
}

@Test @MainActor func socialFoodCommandsResolveTheActorsOwnClaim() throws {
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 600)
  var a = MindActor(id: "a", capabilities: [], foot: .init(x: 100, y: 100), bodyLength: 100)
  a.claimedFood = .init(id: 7, point: .init(x: 400, y: 200), duration: 2)
  let b = MindActor(id: "b", capabilities: [], foot: .init(x: 300, y: 100), bodyLength: 100)
  let actors = [a, b]
  let characters: [any SocialCharacterView] = [
    FakeSocialCharacter(socialID: "a", socialFoot: a.foot),
    FakeSocialCharacter(socialID: "b", socialFoot: b.foot),
  ]
  let script = ScriptDefinition(
    format: "mycats.scripts/2", id: "share_food", kind: .social,
    cast: ["a": .init(), "b": .init()], score: .init(weight: 1),
    steps: [
      .init(kind: .goto, value: "treat", actor: "a"),
      .init(kind: .consume, value: "treat", actor: "a"),
    ])
  let engine = ScriptEngine(
    library: .init(scripts: [script], issues: []), bounds: bounds, automatic: false)
  let coordinator = SocialCoordinator(seed: 42)
  let selection = coordinator.selectAndReserve(
    now: 0, engine: engine, scripts: [script], actors: actors,
    characters: characters, pair: nil, bounds: bounds, trigger: "share_food")
  #expect(selection != nil)
  _ = engine.tick(at: 0, actors: actors)
  let expected: [MindAction] = [
    .go(.init(x: 400, y: 200)),
    .play(capability: "eat.in", count: 1, duration: nil, until: nil),
    .consume(treat: 7, duration: 2),
    .play(capability: "eat.out", count: 1, duration: nil, until: nil),
  ]
  for (i, action) in expected.enumerated() {
    let commands = engine.tickSocial(at: Double(i), actors: actors)
    let directives = coordinator.handle(
      commands, engine: engine, scripts: [script], characters: characters,
      pair: nil, foodClaims: ["a": a.claimedFood!], cuddleLoops: { 3 })
    let result = directives.compactMap { directive -> MindCommand? in
      if case .command(let command) = directive { return command }
      return nil
    }
    #expect(result.count == 1 && result[0].actor == "a" && result[0].action == action)
    if let command = result.first {
      engine.deliverSocial([.init(token: command.token, success: true)])
    }
  }
}

@Test @MainActor func relocationFolderDiagnosticsAreOneSummaryAndOnlyFailedSelectionsExposeCoordinates() throws {
  let screen = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800)
  let folder = WorldFolder(id: "f", bounds: .init(minX: 400, minY: 200, maxX: 464, maxY: 264))
  let actor = MindActor(id: "a", capabilities: [], foot: .init(x: 100, y: 100), bodyLength: 100,
    footprint: .init(minX: -40, minY: 0, maxX: 40, maxY: 100))
  let script = ScriptDefinition(id: "folder_beside", kind: .object, cast: ["cat": .init()],
    score: .init(weight: 1), steps: [.init(kind: .goto, value: "object")])
  let character = FakeSocialCharacter(socialID: "a", socialFoot: actor.foot)
  func attempt(_ available: WorldRect) -> [String] {
    let engine = ScriptEngine(library: .init(scripts: [script], issues: []), bounds: screen)
    engine.nextRelocation[actor.id] = 0
    let coordinator = ObjectCoordinator(interval: 90, seed: 42)
    var lines: [String] = []
    coordinator.onDiagnostic = { lines.append($0) }
    let snapshot = WorldSnapshot(available: available, frontWindow: nil, folders: [folder], foldersAuthorized: true)
    _ = coordinator.selectAndReserve(now: 1, engine: engine, scripts: [script], actors: [actor],
      eligible: ["a"], characters: [character], snapshot: snapshot, forRelocation: true)
    return lines
  }
  let successful = attempt(screen)
  #expect(successful.count == 1)
  #expect(successful[0].contains("summary"))
  #expect(!successful[0].contains("foot=("))
  let failed = attempt(.init(minX: 0, minY: 0, maxX: 10, maxY: 10))
  #expect(failed.count == 1)
  #expect(failed[0].contains("pose_outside_available"))
  #expect(failed[0].contains("foot=("))
}
