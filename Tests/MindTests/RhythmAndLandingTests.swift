import Core
import Foundation
import PetPackKit
import Testing
@testable import Mind

private func defaults() throws -> NeedsParameters {
  let data = try Data(contentsOf: URL(fileURLWithPath: "Resources/config/needs-default.json"))
  return try NeedsParameters.fromPersonality(JSONDecoder().decode([String: PackJSON].self, from: data))
}
private let area = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 600)

@Test func sleepingPreemptionDiscardsCommandButPreservesPose() throws {
  let script = ScriptDefinition(id: "sleep", kind: .autonomous, cast: ["cat": .init()],
    score: .init(weight: 1), steps: [.init(kind: .play, value: "sleep", durationSec: 900)])
  let engine = ScriptEngine(library: .init(scripts: [script], issues: []), bounds: area, automatic: false)
  let actor = MindActor(id: "a", capabilities: ["sleep"], state: "sleep", foot: .init(x: 200, y: 200), bodyLength: 100)
  engine.start(script, actor, 0)
  let first = engine.tick(at: 0, actors: [actor])
  #expect(first.contains { if case .play = $0.action { return true }; return false })
  try #require(engine.active["a"]).cancel(reaction: nil, preserveSleep: true)
  let cleanup = engine.tick(at: 1, actors: [actor])
  #expect(cleanup.contains { $0.action == .cancelPreservingPose })
  #expect(!cleanup.contains { $0.action == .cancel })
}

@Test func movementPreemptionSkipsOnlyImplicitRestCleanup() throws {
  let basic = ScriptDefinition(id: "relocate", kind: .autonomous, cast: ["cat": .init()],
    score: .init(weight: 1), steps: [.init(kind: .goto, point: .init(x: 600, y: 200))])
  let run = Run(basic, "a")
  run.cancel(reaction: "__cursor_stalk_a", preserveSleep: false, preserveMovementPose: true)
  #expect(run.cancelling && run.nodes.isEmpty && run.pendingReaction == "__cursor_stalk_a")
  let explicit = ScriptDefinition(id: "custom", kind: .autonomous, cast: ["cat": .init()],
    score: .init(weight: 1), steps: [], onCancel: [.init(kind: .effect, value: "hearts")])
  let authored = Run(explicit, "a")
  authored.cancel(reaction: nil, preserveSleep: false, preserveMovementPose: true)
  #expect(authored.nodes.count == 1)
}

@Test func sleepRecoveryFillsAtTheChosenDeadline() throws {
  var tracker = NeedsTracker()
  let p = try defaults()
  tracker.register("a", parameters: p, at: 0)
  let start = try #require(tracker.state(for: "a")?.energy)
  tracker.setSleepRecovery("a", durationSeconds: 1200)
  let sleep = NeedsTracker.Observation(activity: .sleeping, awake: false,
    toyOrCursorVisible: false, alone: true, held: false)
  tracker.observe("a", at: 600, observation: sleep)
  #expect(abs((tracker.state(for: "a")?.energy ?? 0) - (start + 1) / 2) < 0.0001)
  tracker.observe("a", at: 1200, observation: sleep)
  #expect(abs((tracker.state(for: "a")?.energy ?? 0) - 1) < 0.0001)
}

@Test func restingWithoutForegroundAndFallbackNeverFailWhenCatFits() throws {
  let p = try defaults(), needs = NeedsState(parameters: p)
  let actor = MindActor(id: "a", capabilities: [], foot: .init(x: 500, y: 300), bodyLength: 100,
    movementBounds: area, needs: needs)
  let engine = ScriptEngine(library: .init(scripts: [], issues: []), bounds: area)
  let empty = WorldSnapshot(available: area, frontWindow: nil, folders: [], foldersAuthorized: true)
  engine.updateWorldSnapshot(empty)
  for _ in 0..<100 { #expect(engine.landing("relocate", actor, [actor]) != nil) }
  let covering = WorldWindow(ownerPID: 1, number: 1, bounds: area)
  engine.updateWorldSnapshot(.init(available: area, frontWindow: covering, folders: [], foldersAuthorized: true))
  // The entire area is covered; the scored fallback is still valid.
  for _ in 0..<100 { #expect(engine.landing("relocate", actor, [actor]) != nil) }
  let tiny = WorldRect(minX: 0, minY: 0, maxX: 20, maxY: 20)
  engine.updateWorldSnapshot(.init(available: tiny, frontWindow: nil, folders: [], foldersAuthorized: true))
  #expect(engine.landing("relocate", actor, [actor], now: 10) == nil)
  let message = try #require(engine.history.last?.event)
  #expect(message.contains("area_too_small") && message.contains("folder=0"))
  #expect(message.contains("companion=0") && message.contains("frontWindow=0"))
}

@Test func groomDurationCooldownAndSleepArePersonalityDriven() throws {
  let library = try ScriptLibrary.load(directory: URL(fileURLWithPath: "Resources/scripts"))
  let engine = ScriptEngine(library: library, bounds: area, seed: 42, automatic: false)
  let parameters = try defaults()
  engine.registerNeeds(actor: "a", parameters: parameters, at: 0)
  let actor = MindActor(id: "a", tags: ["cat"], capabilities: ["selfcare", "sleep"],
    foot: .init(x: 500, y: 300), bodyLength: 100, needs: NeedsState(parameters: parameters))
  let groom = try #require(library.scripts.first { $0.id == "groom" })
  engine.start(groom, actor, 0)
  let play = try #require(engine.active["a"]?.script.steps.first)
  #expect((15...40).contains(try #require(play.durationSec)))
  #expect(play.count == nil && play.timeoutSec >= 40)
  let commands = engine.tick(at: 0, actors: [actor])
  engine.deliver(commands.map { .init(token: $0.token, success: true) })
  _ = engine.tick(at: 41, actors: [actor])
  let deadline = try #require(engine.nextGroom["a"])
  #expect((8 * 60...15 * 60).contains(deadline - 41))
  #expect(!engine.matches(groom, actor, deadline - 1, ignoreCooldown: true))
  #expect(engine.matches(groom, actor, deadline, ignoreCooldown: true))
  let sleep = try #require(library.scripts.first { $0.id == "sleep" })
  engine.nextRelocation["a"] = 100
  engine.start(sleep, actor, 50)
  let step = try #require(engine.active["a"]?.script.steps.first { $0.value == "sleep" && $0.kind == .play })
  #expect(step.durationMin == 600 && step.durationMax == 1500 && step.timeoutSec > 1500)
  _ = engine.tick(at: 101, actors: [actor])
  #expect(engine.active["a"]?.cancelling == false)
  var sleepy = NeedsState(parameters: parameters)
  sleepy.energy = 0.35
  sleepy.advance(seconds: 15 * 60, parameters: parameters, activity: .sleeping,
    awake: false, toyOrCursorVisible: false, alone: false, held: false)
  #expect(sleepy.energy >= 0.95)
}
