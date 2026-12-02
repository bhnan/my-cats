import Core
import Testing

@testable import Mind

private func socialScript(_ steps: [ScriptStep], onCancel: [ScriptStep]? = nil) -> ScriptDefinition
{
  ScriptDefinition(
    id: "social", kind: .social, cast: ["a": ScriptCast(), "b": ScriptCast()],
    score: ScriptScore(weight: 1), steps: steps, onCancel: onCancel)
}
@Test func socialBarrierWaitsForBothParallelActors() throws {
  let waitA = ScriptStep(kind: .wait, value: "timer", actor: "a", durationSec: 1)
  let waitB = ScriptStep(kind: .wait, value: "timer", actor: "b", durationSec: 3)
  func branch(_ actor: String, _ wait: ScriptStep) -> ScriptStep {
    ScriptStep(
      kind: .repeat, actor: actor,
      steps: [
        wait, ScriptStep(kind: .sync, actors: ["a", "b"]),
        ScriptStep(kind: .effect, value: "hearts"),
      ], count: 1)
  }
  let script = socialScript([
    ScriptStep(kind: .parallel, steps: [branch("a", waitA), branch("b", waitB)])
  ])
  let run = try #require(SocialExecution(script: script, cast: ["a": "x", "b": "y"]))
  #expect(run.tick(at: 0).isEmpty)
  #expect(run.tick(at: 1.5).isEmpty)
  let first = run.tick(at: 3.1)
  #expect(first.count == 1)
  #expect(first[0].actors == ["y"])
  let second = run.tick(at: 3.2)
  #expect(second.count == 1)
  #expect(second[0].actors == ["x"])
  run.deliver((first + second).map { MindFeedback(token: $0.token, success: true) })
  _ = run.tick(at: 3.5)
  _ = run.tick(at: 3.6)
  #expect(run.status == .completed)
}
@Test func socialInterruptCleansUpBothAndTimeoutCancels() throws {
  let script = socialScript([ScriptStep(kind: .play, value: "idle", actor: "a", timeoutSec: 1)])
  let run = try #require(SocialExecution(script: script, cast: ["a": "x", "b": "y"]))
  #expect(run.tick(at: 0).count == 1)
  _ = run.tick(at: 2)
  #expect(run.status == .cleaning)
  let commands = run.tick(at: 2.1)
  #expect(commands.filter { $0.action == .cancel }.count == 2)
  let cleanup = commands.filter { $0.action != .cancel }
  #expect(Set(cleanup.flatMap(\.actors)) == ["x", "y"])
  run.deliver(cleanup.map { MindFeedback(token: $0.token, success: true) })
  _ = run.tick(at: 2.5)
  _ = run.tick(at: 2.6)
  #expect(run.status == .cancelled)
  #expect(run.failure?.contains("timeout") == true)
}
@Test func socialJointDoesNotAcceptInterruptWhilePlaying() throws {
  let run = try #require(
    SocialExecution(
      script: socialScript([ScriptStep(kind: .joint, value: "joint.groom")]),
      cast: ["a": "x", "b": "y"]))
  let cmds = run.tick(at: 0)
  #expect(cmds.count == 1)
  #expect(cmds[0].actors == ["x", "y"])
  #expect(!run.interrupt())
  run.deliver([MindFeedback(token: cmds[0].token, success: true)])
  _ = run.tick(at: 1)
  #expect(run.status == .completed)
}

@Test func socialReservationIsAtomicAndSleepPreservationSkipsCleanup() throws {
  let autonomous = ScriptDefinition(
    id: "sleep", kind: .autonomous, cast: ["cat": ScriptCast()], score: ScriptScore(weight: 1),
    steps: [ScriptStep(kind: .play, value: "sleep", actor: "cat", timeoutSec: 300)])
  let social = ScriptDefinition(
    id: "cuddle", kind: .social, cast: ["a": ScriptCast(), "b": ScriptCast()],
    when: ScriptConditions(actors: ["a": ["sleep"]]), score: ScriptScore(weight: 1),
    steps: [ScriptStep(kind: .wait, value: "timer", durationSec: 2)])
  let engine = ScriptEngine(
    library: ScriptLibrary(scripts: [autonomous], issues: []),
    bounds: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800))
  let actors = [
    MindActor(
      id: "x", capabilities: ["sleep"], state: "sleep", foot: WorldPoint(x: 100, y: 100),
      bodyLength: 50),
    MindActor(id: "y", capabilities: ["sleep"], foot: WorldPoint(x: 200, y: 100), bodyLength: 50),
  ]
  _ = engine.tick(at: 0, actors: actors)
  let before = engine.reservations
  #expect(
    !engine.beginSocial(social, cast: ["a": "x", "b": "x"], at: 1, actors: actors, pairs: []))
  #expect(engine.reservations == before)
  #expect(engine.beginSocial(social, cast: ["a": "x", "b": "y"], at: 1, actors: actors, pairs: []))
  #expect(engine.reservations == ["x": "cuddle", "y": "cuddle"])
  let cleanup = engine.tick(at: 1.5, actors: actors)
  #expect(!cleanup.contains { $0.actor == "x" && $0.action == .cancel })
  #expect(cleanup.contains { $0.actor == "y" && $0.action == .cancel })
  let pose = cleanup.filter { $0.actor == "y" && $0.action != .cancel }
  engine.deliver(pose.map { MindFeedback(token: $0.token, success: true) })
  _ = engine.tick(at: 2, actors: actors)
  _ = engine.tickSocial(at: 2)
  _ = engine.tickSocial(at: 5)
  #expect(engine.reservations.isEmpty)
}

@Test func reactionPreemptsWholeSocialExceptJointPlayback() throws {
  let reaction = ScriptDefinition(
    id: "tap", kind: .reaction, cast: ["cat": ScriptCast(needs: ["react.tap"])],
    score: ScriptScore(weight: 1), steps: [ScriptStep(kind: .effect, value: "hearts")])
  let social = socialScript([
    ScriptStep(kind: .goto, point: WorldPoint(x: 100, y: 100), actor: "a", timeoutSec: 20)
  ])
  let engine = ScriptEngine(
    library: ScriptLibrary(scripts: [reaction], issues: []),
    bounds: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800), automatic: false)
  let actors = [
    MindActor(
      id: "x", capabilities: ["react.tap"], foot: WorldPoint(x: 100, y: 100), bodyLength: 50),
    MindActor(
      id: "y", capabilities: ["react.tap"], foot: WorldPoint(x: 200, y: 100), bodyLength: 50),
  ]
  #expect(engine.beginSocial(social, cast: ["a": "x", "b": "y"], at: 0, actors: actors, pairs: []))
  _ = engine.tick(at: 0, actors: actors)
  #expect(engine.tickSocial(at: 0.1).count == 1)
  engine.react(.tap("x"), at: 1, actors: actors)
  let cleanup = engine.tickSocial(at: 1.1)
  #expect(cleanup.filter { $0.action == .cancel }.count == 2)
  engine.deliverSocial(
    cleanup.filter { $0.action != .cancel }.map { MindFeedback(token: $0.token, success: true) })
  _ = engine.tickSocial(at: 1.5)
  _ = engine.tickSocial(at: 1.6)
  #expect(engine.reservations.isEmpty)
  let result = engine.tick(at: 2, actors: actors)
  #expect(result.contains { $0.actor == "x" && $0.action == .effect("hearts") })
}

@Test func socialCannotStealActorWithPendingReaction() {
  let reaction = ScriptDefinition(
    id: "tap", kind: .reaction, cast: ["cat": ScriptCast(needs: ["react.tap"])],
    score: ScriptScore(weight: 1), steps: [ScriptStep(kind: .effect, value: "hearts")])
  let social = socialScript([ScriptStep(kind: .wait, value: "timer", durationSec: 1)])
  let engine = ScriptEngine(
    library: ScriptLibrary(scripts: [reaction], issues: []),
    bounds: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800), automatic: false)
  let actors = [
    MindActor(
      id: "x", capabilities: ["react.tap"], foot: WorldPoint(x: 100, y: 100), bodyLength: 50),
    MindActor(
      id: "y", capabilities: ["react.tap"], foot: WorldPoint(x: 200, y: 100), bodyLength: 50),
  ]
  engine.react(.tap("x"), at: 0, actors: actors)
  #expect(
    !engine.beginSocial(social, cast: ["a": "x", "b": "y"], at: 0, actors: actors, pairs: []))
  #expect(engine.reservations.isEmpty)
  #expect(
    engine.tick(at: 0.1, actors: actors).contains {
      $0.actor == "x" && $0.action == .effect("hearts")
    })
}

@Test func socialEffectCanAddressBothCastSlots() throws {
  let step = ScriptStep(kind: .effect, value: "hearts", actors: ["a", "b"])
  let run = try #require(SocialExecution(script: socialScript([step]), cast: ["a": "x", "b": "y"]))
  let commands = run.tick(at: 0)
  #expect(commands.count == 1)
  #expect(commands[0].actors == ["x", "y"])
  run.deliver([MindFeedback(token: commands[0].token, success: true)])
  _ = run.tick(at: 0.5)
  #expect(run.status == .completed)
}

@Test func socialProbabilityAndRandomWaitRespectConfiguredRange() throws {
  let no = ScriptStep(kind: .joint, value: "joint.cuddle", probability: 0)
  let never = try #require(SocialExecution(script: socialScript([no]), cast: ["a": "x", "b": "y"]))
  #expect(never.tick(at: 0).isEmpty)
  #expect(never.status == .completed)
  let wait = ScriptStep(
    kind: .wait, value: "timer", timeoutSec: 20, durationMin: 5, durationMax: 10)
  for seed: UInt64 in 1...20 {
    let run = try #require(
      SocialExecution(
        script: socialScript([wait]), cast: ["a": "x", "b": "y"],
        seed: seed &* 0x9e37_79b9_7f4a_7c15))
    _ = run.tick(at: 0)
    _ = run.tick(at: 4.99)
    #expect(run.status == .running)
    _ = run.tick(at: 10.01)
    #expect(run.status == .completed)
  }
  var performed = 0
  for seed: UInt64 in 1...1000 {
    let maybe = ScriptStep(kind: .joint, value: "joint.cuddle", probability: 0.7)
    let run = try #require(
      SocialExecution(
        script: socialScript([maybe]), cast: ["a": "x", "b": "y"],
        seed: seed &* 0x9e37_79b9_7f4a_7c15))
    if !run.tick(at: 0).isEmpty { performed += 1 }
  }
  print("SOCIAL-PROBABILITY performed=\(performed)/1000")
  #expect((620...780).contains(performed))
}

@Test func socialTimeoutRecordsItsCancellationReason() throws {
  let script = socialScript([
    ScriptStep(kind: .goto, point: WorldPoint(x: 100, y: 100), actor: "a", timeoutSec: 1)
  ])
  let engine = ScriptEngine(
    library: ScriptLibrary(scripts: [], issues: []),
    bounds: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800), automatic: false)
  let actors = [
    MindActor(id: "x", capabilities: [], foot: WorldPoint(x: 100, y: 100), bodyLength: 50),
    MindActor(id: "y", capabilities: [], foot: WorldPoint(x: 200, y: 100), bodyLength: 50),
  ]
  #expect(engine.beginSocial(script, cast: ["a": "x", "b": "y"], at: 0, actors: actors, pairs: []))
  _ = engine.tick(at: 0, actors: actors)
  _ = engine.tickSocial(at: 0)
  _ = engine.tickSocial(at: 2)
  let cleanup = engine.tickSocial(at: 2.1)
  engine.deliverSocial(
    cleanup.filter { $0.action != .cancel }.map { MindFeedback(token: $0.token, success: true) })
  _ = engine.tickSocial(at: 2.5)
  _ = engine.tickSocial(at: 2.6)
  #expect(
    engine.history.contains {
      $0.event.contains("cancel reason: timeout goto") && $0.event.contains("actor=x")
        && $0.event.contains("actualSec=")
    })
}

@Test func adaptiveArrivalTimeoutUsesSlowestActorAndCapsAtNinety() throws {
  #expect(SocialTiming.arrivalTimeout(estimates: ["a": 10, "b": 20]) == 35)
  #expect(SocialTiming.arrivalTimeout(estimates: ["a": 100, "b": 1]) == 90)
  #expect(SocialTiming.arrivalTimeout(estimates: ["a": Double.nan]) == nil)
  let parallel = ScriptStep(
    kind: .parallel,
    steps: [
      ScriptStep(kind: .goto, point: WorldPoint(x: 100, y: 100), actor: "a", timeoutSec: 20),
      ScriptStep(kind: .goto, point: WorldPoint(x: 100, y: 100), actor: "b", timeoutSec: 20),
    ], timeoutSec: 20)
  let original = socialScript([
    parallel, ScriptStep(kind: .wait, value: "timer", timeoutSec: 60, durationSec: 1),
  ])
  let prepared = try #require(SocialTiming.preparing(original, estimates: ["a": 10, "b": 20]))
  #expect(prepared.steps[0].timeoutSec == 35)
  #expect(prepared.steps[0].steps?.map(\.timeoutSec) == [35, 35])
  #expect(prepared.steps[1].timeoutSec == 60)
  #expect(original.steps[0].timeoutSec == 20)
}

@Test func parallelArrivalTimeoutReportsOnlyStalledActorAndEstimate() throws {
  let step = ScriptStep(
    kind: .parallel,
    steps: [
      ScriptStep(kind: .goto, point: WorldPoint(x: 100, y: 100), actor: "a", timeoutSec: 2),
      ScriptStep(kind: .goto, point: WorldPoint(x: 100, y: 100), actor: "b", timeoutSec: 2),
    ], timeoutSec: 2)
  let run = try #require(
    SocialExecution(
      script: socialScript([step]), cast: ["a": "x", "b": "y"], estimates: ["x": 1, "y": 1.5]))
  let commands = run.tick(at: 0)
  let finished = try #require(commands.first(where: { $0.actors == ["x"] }))
  run.deliver([MindFeedback(token: finished.token, success: true)])
  _ = run.tick(at: 1)
  _ = run.tick(at: 2.1)
  let reason = try #require(run.failure)
  #expect(reason.contains("actor=y"))
  #expect(reason.contains("step=goto"))
  #expect(reason.contains("estimateSec=1.500"))
  #expect(reason.contains("actualSec=2.100"))
  #expect(!reason.contains("actor=x"))
}

@Test @MainActor func handPriorityAfterJointDefersOnlyHeldActorsCleanup() throws {
  let script = ScriptDefinition(
    id: "sleep_next", kind: .social, cast: ["a": .init(), "b": .init()], score: .init(weight: 1),
    steps: [
      .init(kind: .joint, value: "joint.cuddle"),
      .init(kind: .wait, value: "timer", durationSec: 30),
    ],
    onCancel: [.init(kind: .pose, value: "rest")])
  let actors = [
    MindActor(id: "a", capabilities: [], foot: .init(x: 100, y: 100), bodyLength: 100),
    MindActor(id: "b", capabilities: [], foot: .init(x: 200, y: 100), bodyLength: 100),
  ]
  let engine = ScriptEngine(
    library: .init(scripts: [script], issues: []),
    bounds: .init(minX: 0, minY: 0, maxX: 1000, maxY: 600), automatic: false)
  #expect(engine.beginSocial(script, cast: ["a": "a", "b": "b"], at: 0, actors: actors, pairs: []))
  _ = engine.tick(at: 0, actors: actors)
  let joint = try #require(engine.tickSocial(at: 0, actors: actors).first)
  #expect(!engine.beginHandling(actor: "a", at: 0.1))
  engine.deliverSocial([.init(token: joint.token, success: true)])
  _ = engine.tickSocial(at: 1, actors: actors)
  #expect(engine.beginHandling(actor: "a", at: 1.01))
  #expect(engine.isHandling(actor: "a"))
  let cleanup = engine.tickSocial(at: 1.1, actors: actors)
  #expect(!cleanup.contains { $0.actors.contains("a") })
  #expect(cleanup.contains { $0.actors.contains("b") })
  for command in cleanup { engine.deliverSocial([.init(token: command.token, success: true)]) }
  _ = engine.tickSocial(at: 1.2, actors: actors)
  engine.endHandling(actor: "a", lifted: false, at: 2)
  let afterRelease = engine.tick(at: 2, actors: actors)
  #expect(afterRelease.contains { $0.actor == "a" && $0.action == .pose("rest") })
}

@Test func socialFoodRequiresActorClaimAndRunsWholeSequence() throws {
  let script = ScriptDefinition(
    format: "mycats.scripts/2", id: "share", kind: .social,
    cast: ["a": .init(), "b": .init()], score: .init(weight: 1),
    steps: [
      .init(kind: .goto, value: "treat", actor: "a"),
      .init(kind: .consume, value: "treat", actor: "a"),
    ])
  var a = MindActor(id: "a", capabilities: [], foot: .init(x: 10, y: 10), bodyLength: 100)
  let b = MindActor(id: "b", capabilities: [], foot: .init(x: 20, y: 10), bodyLength: 100)
  #expect(
    SocialMatching.assignments(script: script, actors: [a, b], pairs: [], eligible: ["a", "b"])
      .isEmpty)
  a.claimedFood = .init(id: 7, point: .init(x: 50, y: 50), duration: 2)
  let choices = SocialMatching.assignments(
    script: script, actors: [a, b], pairs: [], eligible: ["a", "b"])
  #expect(choices == [["a": "a", "b": "b"]])
  let run = try #require(SocialExecution(script: script, cast: choices[0]))
  let expected: [(ScriptStep.Kind, String?)] = [
    (.goto, "treat"), (.play, "eat.in"),
    (.consume, "treat"), (.play, "eat.out"),
  ]
  for (index, item) in expected.enumerated() {
    let command = try #require(run.tick(at: Double(index)).first)
    #expect(command.actors == ["a"])
    if case .step(let step) = command.action {
      #expect(step.kind == item.0 && step.value == item.1)
    } else {
      Issue.record("expected social food step")
    }
    run.deliver([.init(token: command.token, success: true)])
  }
  _ = run.tick(at: 5)
  _ = run.tick(at: 6)
  #expect(run.status == .completed)
}

@Test func sleepingSocialActorWaitsForEarlierCancellationToFinish() {
  let idle = ScriptDefinition(
    id: "idle", kind: .autonomous, cast: ["cat": .init()], score: .init(weight: 1),
    steps: [.init(kind: .wait, value: "timer", durationSec: 100)],
    onCancel: [.init(kind: .pose, value: "rest")])
  let social = ScriptDefinition(
    id: "sleep_next_test", kind: .social, cast: ["a": .init(), "b": .init()],
    when: .init(actors: ["a": ["sleep"]]), score: .init(weight: 1),
    steps: [.init(kind: .wait, value: "timer", durationSec: 1)])
  let engine = ScriptEngine(
    library: .init(scripts: [idle], issues: []),
    bounds: .init(minX: 0, minY: 0, maxX: 1000, maxY: 600))
  var actors = [
    MindActor(
      id: "x", capabilities: [], stateFlags: ["sitting"], foot: .init(x: 100, y: 100),
      bodyLength: 50),
    MindActor(
      id: "y", capabilities: [], stateFlags: ["sitting"], foot: .init(x: 200, y: 100),
      bodyLength: 50),
  ]
  _ = engine.tick(at: 0, actors: actors)
  #expect(
    engine.requestAttention(
      actor: actors[0], target: .init(x: 200, y: 100), source: "cursor", at: 1))
  actors[0].state = "sleep"
  let before = engine.reservations
  #expect(
    !engine.beginSocial(social, cast: ["a": "x", "b": "y"], at: 1, actors: actors, pairs: []))
  #expect(engine.reservations == before)
}

@Test func socialReestimatesAfterCleanupBeforeStartingTimeout() throws {
  let script = socialScript([
    ScriptStep(kind: .goto, point: .init(x: 100, y: 100), actor: "a", timeoutSec: 1)
  ])
  let engine = ScriptEngine(
    library: .init(scripts: [], issues: []),
    bounds: .init(minX: 0, minY: 0, maxX: 1000, maxY: 600), automatic: false)
  let actors = [
    MindActor(id: "x", capabilities: [], foot: .init(x: 100, y: 100), bodyLength: 100),
    MindActor(id: "y", capabilities: [], foot: .init(x: 200, y: 100), bodyLength: 100),
  ]
  var called = 0
  engine.onSocialReady = { _ in
    called += 1
    return ["x": 20, "y": 1]
  }
  #expect(
    engine.beginSocial(
      script, cast: ["a": "x", "b": "y"], at: 0, actors: actors,
      pairs: [], estimates: ["x": 1, "y": 1]))
  _ = engine.tick(at: 0, actors: actors)
  #expect(called == 1)
  #expect(engine.tickSocial(at: 0).count == 1)
  _ = engine.tickSocial(at: 16)
  #expect(engine.reservations["x"] == "social")
  _ = engine.tickSocial(at: 36)
  let cleanup = engine.tickSocial(at: 36.1)
  engine.deliverSocial(
    cleanup.filter { $0.action != .cancel }.map {
      MindFeedback(token: $0.token, success: true)
    })
  _ = engine.tickSocial(at: 36.2)
  _ = engine.tickSocial(at: 36.3)
  #expect(engine.history.contains { $0.event.contains("estimateSec=20.000") })
}

@Test func socialRefreshFailureCancelsInsteadOfUsingStaleEstimate() {
  let script = socialScript([ScriptStep(kind: .goto, point: .init(x: 100, y: 100), actor: "a")])
  let engine = ScriptEngine(
    library: .init(scripts: [], issues: []),
    bounds: .init(minX: 0, minY: 0, maxX: 1000, maxY: 600), automatic: false)
  let actors = [
    MindActor(id: "x", capabilities: [], foot: .init(x: 100, y: 100), bodyLength: 100),
    MindActor(id: "y", capabilities: [], foot: .init(x: 200, y: 100), bodyLength: 100),
  ]
  engine.onSocialReady = { _ in nil }
  #expect(
    engine.beginSocial(
      script, cast: ["a": "x", "b": "y"], at: 0, actors: actors,
      pairs: [], estimates: ["x": 1, "y": 1]))
  _ = engine.tick(at: 0, actors: actors)
  #expect(engine.reservations.isEmpty)
  #expect(engine.history.contains { $0.event.contains("refreshed arrival estimate unavailable") })
}

@Test func socialRefreshWaitsForBothAutonomousCleanups() {
  let autonomous = ScriptDefinition(
    id: "idle", kind: .autonomous, cast: ["cat": ScriptCast()],
    score: .init(weight: 1), steps: [.init(kind: .wait, value: "timer", durationSec: 300)],
    onCancel: [.init(kind: .pose, value: "rest")])
  let social = socialScript([.init(kind: .goto, point: .init(x: 500, y: 100), actor: "a")])
  let engine = ScriptEngine(
    library: .init(scripts: [autonomous], issues: []),
    bounds: .init(minX: 0, minY: 0, maxX: 1000, maxY: 600))
  let actors = [
    MindActor(id: "x", capabilities: [], foot: .init(x: 100, y: 100), bodyLength: 100),
    MindActor(id: "y", capabilities: [], foot: .init(x: 200, y: 100), bodyLength: 100),
  ]
  _ = engine.tick(at: 0, actors: actors)
  var called = 0
  engine.onSocialReady = { _ in
    called += 1
    return ["x": 15.4, "y": 6.6]
  }
  #expect(
    engine.beginSocial(
      social, cast: ["a": "x", "b": "y"], at: 1, actors: actors,
      pairs: [], estimates: ["x": 5.6, "y": 6.6]))
  let commands = engine.tick(at: 1.1, actors: actors).filter { $0.action != .cancel }
  #expect(commands.count == 2)
  #expect(called == 0)
  if let first = commands.first { engine.deliver([.init(token: first.token, success: true)]) }
  _ = engine.tick(at: 1.2, actors: actors)
  #expect(called == 0)
  if let last = commands.last { engine.deliver([.init(token: last.token, success: true)]) }
  _ = engine.tick(at: 1.3, actors: actors)
  #expect(called == 1)
}
