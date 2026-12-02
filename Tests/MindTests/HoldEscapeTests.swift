import Core
import PetPackKit
import Testing

@testable import Mind

@Test func holdEscapeUsesSampledPersonalityRangeAndCanBeCancelled() {
  let active = HoldEscape(
    personality: ["holdToleranceSec": .array([.number(4), .number(8)])],
    startedAt: 10, randomUnit: 0.5, hasEscapeClip: true)
  #expect(active.deadline == 16)
  #expect(!active.shouldEscape(at: 15.99, stillHeld: true))
  #expect(active.shouldEscape(at: 16, stillHeld: true))
  #expect(!active.shouldEscape(at: 16, stillHeld: false))
  let disabled = HoldEscape(
    personality: ["holdToleranceSec": .number(0)],
    startedAt: 10, randomUnit: 0.5, hasEscapeClip: true)
  #expect(disabled.deadline == nil)
  let noClip = HoldEscape(
    personality: ["holdToleranceSec": .number(4)],
    startedAt: 10, randomUnit: 0.5, hasEscapeClip: false)
  #expect(noClip.deadline == nil)
}

@Test func escapedCatSchedulesRunAwayFromPointer() {
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 600)
  let engine = ScriptEngine(
    library: .init(scripts: [], issues: []), bounds: bounds, automatic: false)
  let actor = MindActor(
    id: "cat", capabilities: ["move.run"], foot: .init(x: 500, y: 200), bodyLength: 100)
  #expect(engine.requestEscapeRun(actor: actor, from: .init(x: 600, y: 200), at: 1))
  let commands = engine.tick(at: 1, actors: [actor])
  #expect(commands.count == 1 && commands[0].action == .goWithGait(.init(x: 200, y: 200), "run"))
}
