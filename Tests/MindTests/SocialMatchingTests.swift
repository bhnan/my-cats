import Core
import Foundation
import Testing

@testable import Mind

private func socialFixture() -> ScriptDefinition {
  ScriptDefinition(
    id: "groom", kind: .social,
    cast: [
      "a": ScriptCast(needs: ["joint.groom"], tags: ["cat"]),
      "b": ScriptCast(needs: ["joint.groom"], tags: ["cat"], pairWith: "a"),
    ], when: ScriptConditions(all: ["idle"], maxDistanceBodies: 5, actors: ["a": ["sleep"]]),
    score: ScriptScore(weight: 1), steps: [ScriptStep(kind: .joint, value: "joint.groom")])
}
private func socialActors() -> [MindActor] {
  [
    MindActor(
      id: "x", tags: ["cat"], capabilities: ["sleep"], state: "sleep",
      foot: WorldPoint(x: 100, y: 100), bodyLength: 60),
    MindActor(
      id: "y", tags: ["cat"], capabilities: ["idle"], foot: WorldPoint(x: 200, y: 100),
      bodyLength: 40),
  ]
}
@Test func socialMatchingUsesSlotsConditionsEligibilityAndPairCapabilities() {
  let pair = SocialPair(actors: ["x", "y"], capabilities: ["joint.groom"])
  let actors = socialActors()
  let script = socialFixture()
  #expect(
    SocialMatching.assignments(script: script, actors: actors, pairs: [pair], eligible: ["x", "y"])
      == [["a": "x", "b": "y"]])
  #expect(
    SocialMatching.assignments(script: script, actors: actors, pairs: [], eligible: ["x", "y"])
      .isEmpty)
  #expect(
    SocialMatching.assignments(script: script, actors: actors, pairs: [pair], eligible: ["x"])
      .isEmpty)
  var distant = actors
  distant[1].foot.x = 351
  #expect(
    SocialMatching.assignments(
      script: script, actors: distant, pairs: [pair], eligible: ["x", "y"]
    ).isEmpty)
  let missing = SocialPair(actors: ["x", "y"], capabilities: [])
  #expect(
    SocialMatching.assignments(
      script: script, actors: actors, pairs: [missing], eligible: ["x", "y"]
    ).isEmpty)
}

@Test func directorChecksTwoToFourMinutesAndCoversFiveInteractions() {
  var director = SocialDirector(seed: 123)
  let a = socialActors()
  let pair = SocialPair(actors: ["x", "y"], capabilities: ["joint.groom"])
  let names = ["greet", "sleep_next", "cuddle", "groom", "fight"]
  let scripts = names.map { id -> ScriptDefinition in
    var s = socialFixture()
    s.id = id
    s.score.cooldownMin = 2
    return s
  }
  var seen = Set<String>()
  var now = 0.0
  var previous = 0.0
  while now < 1800 {
    let next = director.nextCheck
    #expect((120...240).contains(next - previous))
    now = next
    previous = now
    if let choice = director.select(
      now: now, scripts: scripts, actors: a, pairs: [pair], eligible: ["x", "y"])
    {
      seen.insert(choice.scriptID)
      director.committed(choice, at: now)
    }
  }
  #expect(seen == Set(names))
}
@Test func failedReservationDoesNotConsumeDirectorCooldown() {
  var director = SocialDirector(seed: 5)
  let actors = socialActors()
  let pair = SocialPair(actors: ["x", "y"], capabilities: ["joint.groom"])
  let script = socialFixture()
  let candidate = director.select(
    now: 0, scripts: [script], actors: actors, pairs: [pair], eligible: ["x", "y"], trigger: "groom"
  )
  #expect(candidate != nil)
  #expect(
    director.select(
      now: 1, scripts: [script], actors: actors, pairs: [pair], eligible: ["x"], trigger: "groom")
      == nil)
  #expect(
    director.select(
      now: 2, scripts: [script], actors: actors, pairs: [pair], eligible: ["x", "y"],
      trigger: "groom") != nil)
}

@Test func forbiddenActorStateAndPairEntranceAreBothEnforced() {
  var script = socialFixture()
  script.when.notActors = ["b": ["sleep"]]
  script.when.pairEntry = "joint.groom"
  let actors = socialActors()
  let unready = SocialPair(actors: ["x", "y"], capabilities: ["joint.groom"])
  let ready = SocialPair(
    actors: ["x", "y"], capabilities: ["joint.groom"], positioned: ["joint.groom"])
  #expect(
    SocialMatching.assignments(
      script: script, actors: actors, pairs: [unready], eligible: ["x", "y"]
    ).isEmpty)
  #expect(
    SocialMatching.assignments(
      script: script, actors: actors, pairs: [ready], eligible: ["x", "y"]
    ).count == 1)
  var bothSleep = actors
  bothSleep[1].state = "sleep"
  #expect(
    SocialMatching.assignments(
      script: script, actors: bothSleep, pairs: [ready], eligible: ["x", "y"]
    ).isEmpty)
}

@Test func directorAccountsForPreparationTimeWithoutStarvingNovelty() {
  let actors = socialActors()
  let pair = SocialPair(actors: ["x", "y"], capabilities: ["joint.groom"])
  var short = socialFixture()
  var long = socialFixture()
  short.id = "short"
  long.id = "long"
  for seed: UInt64 in 1...40 {
    var director = SocialDirector(seed: seed)
    let pick = director.select(
      now: 300, scripts: [short, long], actors: actors, pairs: [pair], eligible: ["x", "y"],
      prepareSeconds: { script, _ in script.id == "short" ? 0 : 90 })
    #expect(pick?.scriptID == "short")
  }
  // The bounded preparation penalty still leaves a never-played interaction
  // ahead of a freshly completed one at equal base weights.
  var director = SocialDirector(seed: 12)
  if let seen = director.select(
    now: 0, scripts: [short], actors: actors, pairs: [pair], eligible: ["x", "y"], trigger: "short")
  {
    director.committed(seen, at: 0)
  }
  let pick = director.select(
    now: 300, scripts: [short, long], actors: actors, pairs: [pair], eligible: ["x", "y"],
    prepareSeconds: { script, _ in script.id == "short" ? 0 : 90 })
  #expect(pick?.scriptID == "long")
}

@Test func customThirdCharacterCanSocializeWithoutPairPackage() throws {
  let script = ScriptDefinition(
    id: "face_sit", kind: .social,
    cast: [
      "a": ScriptCast(needs: ["move.walk", "idle"], tags: ["cat"]),
      "b": ScriptCast(needs: ["move.walk", "idle"], tags: ["cat"]),
    ], score: ScriptScore(weight: 3),
    steps: [ScriptStep(kind: .wait, value: "timer", durationSec: 1)])
  let actors = ["one", "two", "third"].map {
    MindActor(
      id: $0, tags: ["cat"], capabilities: ["move.walk", "idle"], foot: WorldPoint(x: 100, y: 100),
      bodyLength: 100)
  }
  let casts = SocialMatching.assignments(
    script: script, actors: actors, pairs: [], eligible: Set(actors.map(\.id)))
  #expect(casts.count == 6)
  #expect(casts.contains { Set($0.values) == Set(["one", "third"]) })
  let picked = try #require(casts.first { Set($0.values) == Set(["one", "third"]) })
  let execution = try #require(SocialExecution(script: script, cast: picked))
  _ = execution.tick(at: 0)
  _ = execution.tick(at: 1.1)
  #expect(execution.status == .completed)
}
