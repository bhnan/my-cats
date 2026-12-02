import Core
import Foundation
import Mind
import PetPackKit
import Testing

private func personality() throws -> NeedsParameters {
  let json = """
    {"drives":{"energy":{"initial":0.8,"riseSleepingPerMin":0.08,"fallPerMin":{"idle":0.005,"walk":0.02,"run":0.08,"play":0.08}},"play":{"initial":0.5,"risePerMin":0.04,"riseToyOrCursorVisiblePerMin":0.15,"fallAfter":{"toy":0.4}},"hunger":{"initial":0.3,"risePerMin":0.008,"fallPerTreat":0.5},"social":{"initial":0.3,"riseAlonePerMin":0.02,"fallAfterSocial":0.5},"fear":{"initial":0.0,"decayPerSec":0.06,"heldDecayPerSec":0.2}},"liftFear":0,"liftPlayBoost":0.2}
    """
  let p = try JSONDecoder().decode([String: PackJSON].self, from: Data(json.utf8))
  return try NeedsParameters.fromPersonality(p)
}
@Test func needsIntegrateRealTimeAndClampEvents() throws {
  let p = try personality()
  var s = NeedsState(parameters: p)
  s.advance(
    seconds: 60, parameters: p, activity: .walk, awake: true, toyOrCursorVisible: true, alone: true,
    held: false)
  #expect(abs(s.energy - 0.78) < 1e-9)
  #expect(abs(s.play - 0.65) < 1e-9)
  #expect(abs(s.hunger - 0.308) < 1e-9)
  #expect(abs(s.social - 0.32) < 1e-9)
  s.apply(.ateTreat, parameters: p)
  s.apply(.socialCompleted, parameters: p)
  s.apply(.startled(2), parameters: p)
  #expect(s.hunger == 0 && s.social == 0 && s.fear == 1)
  s.advance(
    seconds: 2, parameters: p, activity: .sleeping, awake: false, toyOrCursorVisible: true,
    alone: false, held: true)
  #expect(abs(s.fear - 0.6) < 1e-9)
}
@Test func needWeightsRejectSmallNeeds() throws {
  let p = try personality()
  var s = NeedsState(parameters: p)
  #expect(abs(s.coefficient(for: .toy) - 0.4) < 1e-9)
  #expect(!s.eligible(for: .hide))
  #expect(s.eligible(for: .neutral))
  s.apply(.finishedPlay("toy"), parameters: p)
  #expect(!s.eligible(for: .toy))
}

@Test func encounterAttentionSelectionCooldownAndReasons() throws {
  let p = try personality()
  var energetic = NeedsState(parameters: p)
  energetic.play = 0.8
  var timid = NeedsState(parameters: p)
  timid.play = 0.2
  let a = EncounterActor(
    id: "a", foot: .init(x: 0, y: 0), bodyLength: 100, states: [], needs: energetic, canStalk: true)
  let b = EncounterActor(
    id: "b", foot: .init(x: 100, y: 0), bodyLength: 100, states: [], needs: timid)
  var d = EncounterDirector()
  #expect(d.evaluate(now: 0, a, b, available: [.stalk]) == .attend(["a", "b"]))
  #expect(
    d.evaluate(now: 2, a, b, available: [.stalk])
      == .ignored(actors: ["a", "b"], reason: "attending"))
  #expect(
    d.evaluate(now: 3, a, b, available: [.stalk])
      == .interaction(.stalk, actors: ["a", "b"], initiator: "a"))
  d.committed(actors: ["a", "b"], at: 3)
  #expect(
    d.evaluate(now: 4, a, b, available: [.greeting])
      == .ignored(actors: ["a", "b"], reason: "cooldown"))
  let held = EncounterActor(id: "b", foot: b.foot, bodyLength: 100, states: ["held"], needs: timid)
  #expect(
    d.evaluate(now: 5, a, held, available: [.greeting])
      == .ignored(actors: ["a", "b"], reason: "held"))
}

@Test func needsStayBoundedDuringTwoHourFakeClock() throws {
  let p = try personality()
  var s = NeedsState(parameters: p)
  for minute in 0..<120 {
    let sleeping = minute % 20 >= 10
    s.advance(
      seconds: 60, parameters: p, activity: sleeping ? .sleeping : .walk, awake: !sleeping,
      toyOrCursorVisible: !sleeping, alone: true, held: false)
    if minute % 15 == 0 { s.apply(.finishedPlay("toy"), parameters: p) }
    if minute % 20 == 0 { s.apply(.socialCompleted, parameters: p) }
    for v in [s.energy, s.play, s.hunger, s.social, s.fear] { #expect((0...1).contains(v)) }
  }
}
@Test func encountersPreferSleepAndFallBackWhenPairCapabilityUnavailable() throws {
  let p = try personality()
  var tired = NeedsState(parameters: p)
  tired.energy = 0.3
  tired.play = 0.3
  var active = NeedsState(parameters: p)
  active.play = 0.8
  let a = EncounterActor(
    id: "a", foot: .init(x: 0, y: 0), bodyLength: 100, states: ["sleep"], needs: active)
  let b = EncounterActor(
    id: "b", foot: .init(x: 100, y: 0), bodyLength: 100, states: [], needs: tired)
  var director = EncounterDirector()
  _ = director.evaluate(now: 0, a, b, available: [.sleepNext, .playFight, .greeting])
  #expect(
    director.evaluate(now: 3, a, b, available: [.sleepNext, .playFight, .greeting])
      == .interaction(.sleepNext, actors: ["a", "b"], initiator: nil))
  let far = EncounterActor(
    id: "b", foot: .init(x: 500, y: 0), bodyLength: 100, states: [], needs: tired)
  _ = director.evaluate(now: 4, a, far, available: [.greeting])
  _ = director.evaluate(now: 5, a, b, available: [.greeting])
  #expect(
    director.evaluate(now: 8, a, b, available: [.greeting])
      == .ignored(actors: ["a", "b"], reason: "no matching capability"))
}

@Test func needScoringSupportsV1AndThreshold() throws {
  let p = try personality()
  var s = NeedsState(parameters: p)
  let script = ScriptDefinition(
    id: "sleep", kind: .autonomous, cast: ["cat": .init()], score: .init(weight: 1),
    steps: [.init(kind: .wait, value: "timer")])
  #expect(NeedScoring.factor(script: script, needs: nil) == 1)
  s.energy = 0.9
  #expect(NeedScoring.factor(script: script, needs: s) == nil)
  s.energy = 0.6
  #expect(abs((NeedScoring.factor(script: script, needs: s) ?? 0) - 0.4) < 1e-9)
}

@Test func needsTrackerUsesElapsedTimeAndDoesNotResetOnDuplicateRegistration() throws {
  let p = try personality()
  var tracker = NeedsTracker()
  tracker.register("a", parameters: p, at: 5)
  let obs = NeedsTracker.Observation(
    activity: .walk, awake: true, toyOrCursorVisible: false, alone: true, held: false)
  tracker.observe("a", at: 65, observation: obs)
  tracker.register("a", parameters: p, at: 65)
  tracker.observe("a", at: 64, observation: obs)  // stale clock must not reverse history
  #expect(abs((tracker.state(for: "a")?.energy ?? 0) - 0.78) < 1e-9)
  tracker.apply(.ateTreat, to: "a")
  #expect(tracker.state(for: "a")?.hunger == 0)
  tracker.remove("a")
  #expect(tracker.state(for: "a") == nil)
}

@Test func scriptEngineExposesConfiguredNeeds() throws {
  let p = try personality()
  let engine = ScriptEngine(
    library: ScriptLibrary(scripts: [], issues: []),
    bounds: .init(minX: 0, minY: 0, maxX: 1000, maxY: 800))
  engine.registerNeeds(actor: "a", parameters: p, at: 0)
  let obs = NeedsTracker.Observation(
    activity: .walk, awake: true, toyOrCursorVisible: false, alone: true, held: false)
  engine.observeNeeds(actor: "a", at: 60, observation: obs)
  #expect(abs((engine.needsState(actor: "a")?.energy ?? 0) - 0.78) < 1e-9)
  engine.recordNeedsEvent(actor: "a", event: .lifted)
  #expect(abs((engine.needsState(actor: "a")?.play ?? 0) - 0.74) < 1e-9)
}

@Test func restCandidatesRequireFolderCompanionOrAvoidableFrontWindow() throws {
  let p = try personality()
  var needs = NeedsState(parameters: p)
  needs.social = 0.2
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 600)
  let actor = MindActor(
    id: "a", capabilities: [], foot: .init(x: 100, y: 100), bodyLength: 80, needs: needs)
  let other = MindActor(id: "b", capabilities: [], foot: .init(x: 500, y: 100), bodyLength: 80)
  let empty = WorldSnapshot(
    available: bounds, frontWindow: nil, folders: [], foldersAuthorized: true)
  #expect(
    RestDestinationPicker.candidates(
      actor: actor, actors: [actor, other], snapshot: empty, windowSamples: [.init(x: 300, y: 100)]
    ).contains { $0.source == .frontWindow && $0.point.x == 300 })
  let folder = WorldFolder(id: "folder", bounds: .init(minX: 300, minY: 100, maxX: 340, maxY: 140))
  let snapshot = WorldSnapshot(
    available: bounds,
    frontWindow: .init(
      ownerPID: 1, number: 1, bounds: .init(minX: 0, minY: 0, maxX: 400, maxY: 400)),
    folders: [folder], foldersAuthorized: true)
  let options = RestDestinationPicker.candidates(
    actor: actor, actors: [actor, other], snapshot: snapshot,
    windowSamples: [.init(x: 200, y: 100), .init(x: 700, y: 100)])
  #expect(options.contains { $0.source == .folder })
  #expect(options.contains { $0.source == .frontWindow && $0.point.x == 700 })
  #expect(!options.contains { $0.source == .frontWindow && $0.point.x == 200 })
  needs.social = 0.7
  var sociable = actor
  sociable.needs = needs
  #expect(
    RestDestinationPicker.candidates(
      actor: sociable, actors: [sociable, other], snapshot: empty, windowSamples: []
    ).contains { $0.source == .companion })
}

@Test func attentionUsesRangeAwakeRestAndEightSecondCooldown() {
  let actor = MindActor(
    id: "a", capabilities: ["attend"], stateFlags: ["sitting"], foot: .init(x: 100, y: 100),
    bodyLength: 50)
  let sleeping = MindActor(
    id: "b", capabilities: [], state: "sleep", stateFlags: ["sitting"], foot: .init(x: 100, y: 100),
    bodyLength: 50)
  let event = AttentionEvent(source: .cursor, point: .init(x: 150, y: 100))
  var coordinator = AttentionCoordinator()
  #expect(
    coordinator.candidates(now: 0, actors: [actor, sleeping], events: [event], critical: []).map(
      \.actor) == ["a"])
  coordinator.committed(actor: "a", at: 0, source: .cursor)
  #expect(coordinator.candidates(now: 7.9, actors: [actor], events: [event], critical: []).isEmpty)
  #expect(coordinator.candidates(now: 8, actors: [actor], events: [event], critical: []).isEmpty)
  #expect(
    coordinator.candidates(now: 30, actors: [actor], events: [event], critical: []).count == 1)
  #expect(coordinator.candidates(now: 8, actors: [actor], events: [event], critical: ["a"]).isEmpty)
}
@Test func attentionRequestFacesThenPlaysCapability() throws {
  let actor = MindActor(
    id: "a", capabilities: ["attend"], stateFlags: ["sitting"], foot: .init(x: 100, y: 100),
    bodyLength: 50)
  let engine = ScriptEngine(
    library: .init(scripts: [], issues: []), bounds: .init(minX: 0, minY: 0, maxX: 500, maxY: 500),
    automatic: false)
  #expect(
    engine.requestAttention(actor: actor, target: .init(x: 0, y: 100), source: "cursor", at: 0))
  let first = try #require(engine.tick(at: 0, actors: [actor]).first)
  #expect(first.action == .face("left"))
  engine.deliver([.init(token: first.token, success: true)])
  let second = try #require(engine.tick(at: 1, actors: [actor]).first)
  #expect(second.action == .play(capability: "attend", count: 1, duration: nil, until: nil))
}

@Test func v17GroomIsAvailableWhenAwakeRegardlessOfSittingAndPlay() throws {
  let p = try personality()
  var needs = NeedsState(parameters: p)
  needs.play = 0.3
  needs.social = 0.35
  let a = EncounterActor(
    id: "a", foot: .init(x: 0, y: 0), bodyLength: 100, states: ["moving"], needs: needs)
  let b = EncounterActor(
    id: "b", foot: .init(x: 100, y: 0), bodyLength: 100, states: [], needs: needs)
  let d = EncounterDirector()
  let initial = d.baseCandidates(a, b, available: [.groomEachOther, .greeting])
  let groom = try #require(initial.first { $0.0 == .groomEachOther })
  #expect(abs(groom.2 - 0.5525) < 1e-9)
  var playful = needs
  playful.play = 0.6
  let excited = EncounterActor(id: "b", foot: b.foot, bodyLength: 100, states: [], needs: playful)
  let after = d.baseCandidates(a, excited, available: [.groomEachOther, .greeting])
  #expect(after.contains { $0.0 == .groomEachOther })
}
@Test func encounterWeightsAreSeededAndFreshnessUsesTwentyMinuteScale() throws {
  let p = try personality()
  var n = NeedsState(parameters: p)
  n.play = 0.6
  n.social = 0.4
  let a = EncounterActor(id: "a", foot: .init(x: 0, y: 0), bodyLength: 100, states: [], needs: n)
  let b = EncounterActor(id: "b", foot: .init(x: 100, y: 0), bodyLength: 100, states: [], needs: n)
  var x = EncounterDirector(seed: 123)
  var y = EncounterDirector(seed: 123)
  let firstValue = x.draw(now: 0, a, b, available: [.greeting, .playFight, .groomEachOther])
  let first = try #require(firstValue)
  let second = y.draw(now: 0, a, b, available: [.greeting, .playFight, .groomEachOther])
  #expect(first == second)
  #expect(
    first.candidates.allSatisfy { $0.freshness == 3 && (0.9...1.1).contains($0.perturbation) })
  #expect(abs((first.candidates.first { $0.action == .playFight }?.base ?? 0) - 0.432) < 1e-9)
  x.committed(actors: ["a", "b"], at: 0)
  x.performed(actors: ["a", "b"], action: .playFight, at: 0)
  let laterValue = x.draw(now: 1200, a, b, available: [.greeting, .playFight])
  let later = try #require(laterValue)
  #expect(later.candidates.first { $0.action == .playFight }?.freshness == 2)
  #expect(later.candidates.first { $0.action == .greeting }?.freshness == 3)
}
@Test func partialPersonalityUsesRecursiveDefaults() throws {
  let url = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(
    "Resources/config/needs-default.json")
  let defaults = try JSONDecoder().decode([String: PackJSON].self, from: Data(contentsOf: url))
  let parameters = try NeedsParameters.fromPersonality(
    ["drives": .object(["energy": .object(["initial": .number(0.2)])])], defaults: defaults)
  #expect(parameters.drives.energy.initial == 0.2)
  #expect(parameters.drives.energy.riseSleepingPerMin == 0.05)
  #expect(parameters.drives.play.initial == 0.4)
}

@Test func encounterRemainsPendingWhenCatsCrossAndMoveApart() throws {
  let p = try personality()
  let needs = NeedsState(parameters: p)
  let a = EncounterActor(
    id: "a", foot: .init(x: 0, y: 0), bodyLength: 100, states: [], needs: needs)
  let close = EncounterActor(
    id: "b", foot: .init(x: 100, y: 0), bodyLength: 100, states: [], needs: needs)
  let far = EncounterActor(
    id: "b", foot: .init(x: 300, y: 0), bodyLength: 100, states: [], needs: needs)
  var d = EncounterDirector()
  #expect(d.evaluate(now: 0, a, close, available: [.greeting]) == .attend(["a", "b"]))
  #expect(
    d.evaluate(now: 1, a, far, available: [.greeting])
      == .ignored(actors: ["a", "b"], reason: "attending"))
  #expect(
    d.evaluate(now: 3, a, far, available: [.greeting])
      == .interaction(.greeting, actors: ["a", "b"], initiator: nil))
}

@Test func weightedEncounterPrerequisitesAndRatios() throws {
  let p = try personality()
  var aNeeds = NeedsState(parameters: p)
  var bNeeds = NeedsState(parameters: p)
  aNeeds.energy = 0.8
  aNeeds.play = 0.5
  aNeeds.social = 0.4
  bNeeds.energy = 0.4
  bNeeds.play = 0.2
  bNeeds.social = 0.6
  let a = EncounterActor(
    id: "a", foot: .init(x: 0, y: 0), bodyLength: 100, states: ["sleep"], needs: aNeeds)
  let b = EncounterActor(
    id: "b", foot: .init(x: 100, y: 0), bodyLength: 100, states: [], needs: bNeeds)
  let d = EncounterDirector(seed: 99)
  let asleep = d.baseCandidates(
    a, b, available: [.sleepNext, .greeting, .playFight, .groomEachOther])
  #expect(asleep.count == 1 && asleep.first?.0 == .sleepNext)
  #expect(abs((asleep.first?.2 ?? 0) - 0.72) < 1e-9)
  let awakeA = EncounterActor(
    id: "a", foot: a.foot, bodyLength: 100, states: [], needs: aNeeds, canStalk: true)
  let awake = d.baseCandidates(
    awakeA, b, available: [.sleepNext, .greeting, .playFight, .groomEachOther, .stalk])
  #expect(!awake.contains { $0.0 == .sleepNext })
  #expect(abs((awake.first { $0.0 == .playFight }?.2 ?? 0) - 0.12) < 1e-9)
  #expect(abs((awake.first { $0.0 == .stalk }?.2 ?? 0) - 0.4) < 1e-9)
  #expect(abs((awake.first { $0.0 == .groomEachOther }?.2 ?? 0) - 0.66) < 1e-9)
  #expect(awake.first { $0.0 == .greeting }?.2 == 0.5)
}

@Test func attentionDetectorObservesMovementCrossingAndWindowChanges() {
  let a = MindActor(
    id: "a", capabilities: [], stateFlags: ["sitting"], foot: .init(x: 100, y: 100), bodyLength: 50)
  var b = MindActor(
    id: "b", capabilities: [], state: "moving", foot: .init(x: 400, y: 100), bodyLength: 50)
  var detector = AttentionCoordinator()
  #expect(
    detector.detect(
      actors: [a, b], cursor: .init(x: 100, y: 100), rollingBall: nil, frontWindow: nil
    ).isEmpty)
  b.foot.x = 240
  let window = WorldWindow(
    ownerPID: 1, number: 3, bounds: .init(minX: 120, minY: 50, maxX: 300, maxY: 200))
  let events = detector.detect(
    actors: [a, b], cursor: .init(x: 110, y: 100), rollingBall: .init(x: 150, y: 100),
    frontWindow: window, now: 0.25)
  #expect(!events.contains { $0.source == .cursor })
  #expect(events.contains { $0.source == .ball })
  #expect(events.contains { $0.source == .companion && $0.onlyActor == "a" })
  #expect(events.contains { $0.source == .window && $0.onlyActor == "a" })
  let stationary = detector.detect(
    actors: [a, b], cursor: .init(x: 110, y: 100), rollingBall: nil, frontWindow: window, now: 0.5)
  #expect(stationary.isEmpty)
  let settled = detector.detect(
    actors: [a, b], cursor: .init(x: 110, y: 100), rollingBall: nil, frontWindow: window, now: 1.0)
  #expect(settled.contains { $0.source == .cursor && $0.onlyActor == "a" })
  #expect(
    detector.detect(actors: [a, b], cursor: nil, rollingBall: nil, frontWindow: nil).contains {
      $0.source == .window
    })
}
@Test func cancelledEncounterDoesNotResetFreshness() throws {
  let p = try personality()
  let needs = NeedsState(parameters: p)
  let a = EncounterActor(
    id: "a", foot: .init(x: 0, y: 0), bodyLength: 100, states: [], needs: needs)
  let b = EncounterActor(
    id: "b", foot: .init(x: 100, y: 0), bodyLength: 100, states: [], needs: needs)
  var director = EncounterDirector(seed: 99)
  director.committed(actors: ["a", "b"], at: 0)  // cancelled before performance
  let maybe = director.draw(now: 1200, a, b, available: [.greeting])
  #expect(try #require(maybe).selected.freshness == 3)
}

@Test func socialRemainsConstantWhenCompanionNearbyAndNoInteraction() throws {
  let p = try personality()
  var state = NeedsState(parameters: p)
  let before = state.social
  state.advance(
    seconds: 600, parameters: p, activity: .idle, awake: true, toyOrCursorVisible: false,
    alone: false, held: false)
  #expect(state.social == before)
  let config = Data("{\"aloneDistanceBodies\":4}".utf8)
  #expect(
    try JSONDecoder().decode(NeedsEnvironmentConfig.self, from: config).aloneDistanceBodies == 4)
  #expect(throws: DecodingError.self) {
    try JSONDecoder().decode(
      NeedsEnvironmentConfig.self, from: Data("{\"aloneDistanceBodies\":0}".utf8))
  }
}

@Test func stationaryCursorAttentionIsNotRearmedByCatMovement() {
  var actor = MindActor(id: "a", capabilities: [], stateFlags: ["sitting"],
    foot: .init(x: 100, y: 100), bodyLength: 100)
  let pointer = WorldPoint(x: 100, y: 100)
  var c = AttentionCoordinator()
  _ = c.detect(actors: [actor], cursor: pointer, rollingBall: nil, frontWindow: nil, now: 0)
  _ = c.detect(actors: [actor], cursor: pointer, rollingBall: nil, frontWindow: nil, now: 1)
  let first = c.detect(actors: [actor], cursor: pointer, rollingBall: nil, frontWindow: nil, now: 2)
  #expect(first.contains { $0.source == .cursor })
  c.committed(actor: "a", at: 2, source: .cursor)
  actor.foot.x = 500
  _ = c.detect(actors: [actor], cursor: pointer, rollingBall: nil, frontWindow: nil, now: 100)
  actor.foot.x = 100
  _ = c.detect(actors: [actor], cursor: pointer, rollingBall: nil, frontWindow: nil, now: 101)
  #expect(!c.detect(actors: [actor], cursor: pointer, rollingBall: nil, frontWindow: nil, now: 102).contains { $0.source == .cursor })
  let moved = WorldPoint(x: 101, y: 100)
  _ = c.detect(actors: [actor], cursor: moved, rollingBall: nil, frontWindow: nil, now: 103)
  #expect(c.detect(actors: [actor], cursor: moved, rollingBall: nil, frontWindow: nil, now: 104).contains { $0.source == .cursor })
}

@Test func customEncounterFreshnessIsPerScript() throws {
  let p = try personality()
  let n = NeedsState(parameters: p)
  let a = EncounterActor(id: "a", foot: .init(x: 0, y: 0), bodyLength: 100, states: [], needs: n)
  let b = EncounterActor(id: "b", foot: .init(x: 100, y: 0), bodyLength: 100, states: [], needs: n)
  var director = EncounterDirector(seed: 42)
  director.performed(actors: ["a", "b"], action: .custom, scriptID: "one", at: 1200)
  let result = director.draw(
    now: 1200, a, b, available: [.greeting],
    custom: [
      .init(scriptID: "one", base: 0.4), .init(scriptID: "two", base: 0.4),
    ])
  let draw = try #require(result)
  #expect(draw.candidates.first { $0.initiator == "one" }?.freshness == 1)
  #expect(draw.candidates.first { $0.initiator == "two" }?.freshness == 3)
  #expect(draw.candidates.first { $0.action == .greeting }?.freshness == 3)
}

@Test func encounterReportsBothAsleepInsteadOfMissingCapability() throws {
  let state = NeedsState(parameters: try personality())
  let a = EncounterActor(
    id: "a", foot: .init(x: 0, y: 0), bodyLength: 100,
    states: ["sleep"], needs: state)
  let b = EncounterActor(
    id: "b", foot: .init(x: 100, y: 0), bodyLength: 100,
    states: ["sleep"], needs: state)
  var director = EncounterDirector()
  #expect(director.evaluate(now: 0, a, b, available: [.greeting]) == .attend(["a", "b"]))
  #expect(
    director.evaluate(now: 3, a, b, available: [.greeting])
      == .ignored(actors: ["a", "b"], reason: "both asleep"))
}

@Test func needsObservationPolicyClassifiesActivityAndProximity() {
  let a = MindActor(
    id: "a", capabilities: [], state: "moving", foot: .init(x: 0, y: 0), bodyLength: 100)
  let b = MindActor(id: "b", capabilities: [], foot: .init(x: 300, y: 0), bodyLength: 100)
  let observation = NeedsObservationPolicy.make(
    actor: a, others: [b], toyPositions: [],
    cursor: .init(x: 300, y: 0), cursorRecentlyMoved: true, aloneDistanceBodies: 4,
    parkour: false, reservation: nil, activeClip: "run")
  #expect(observation.activity == .run)
  #expect(!observation.alone && observation.toyOrCursorVisible)
  let asleep = MindActor(
    id: "a", capabilities: [], state: "sleep", foot: .init(x: 0, y: 0), bodyLength: 100)
  let sleeping = NeedsObservationPolicy.make(
    actor: asleep, others: [], toyPositions: [],
    cursor: .init(x: 300, y: 0), cursorRecentlyMoved: false, aloneDistanceBodies: 4,
    parkour: false, reservation: nil, activeClip: "")
  #expect(sleeping.activity == .sleeping && sleeping.alone && !sleeping.awake)
}

@Test func awakeBaselineDrainsWhileSittingAndMovementAddsExtraWithoutBreakingOldPacks() throws {
  var p = try personality()
  p.drives.energy.awakeFallPerMin = 0.0135
  var sitting = NeedsState(parameters: p)
  sitting.energy = 1
  sitting.advance(seconds: 44.444444 * 60, parameters: p, activity: .idle, awake: true,
    toyOrCursorVisible: false, alone: false, held: false)
  #expect(abs(sitting.energy - 0.4) < 0.00001)
  var walking = NeedsState(parameters: p)
  walking.energy = 1
  walking.advance(seconds: 60, parameters: p, activity: .walk, awake: true,
    toyOrCursorVisible: false, alone: false, held: false)
  #expect(abs(walking.energy - (1 - 0.0135 - (0.02 - 0.005))) < 0.000001)
  var asleep = NeedsState(parameters: p)
  asleep.energy = 0.4
  asleep.advance(seconds: 60, parameters: p, activity: .sleeping, awake: false,
    toyOrCursorVisible: false, alone: false, held: false)
  #expect(abs(asleep.energy - 0.48) < 0.000001)
}
