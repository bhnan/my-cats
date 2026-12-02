import Body
import Core
import Mind
import Testing

@MainActor @Test func fallbackTicksAdvanceScriptUntilDisplayIsRebound() throws {
  let script = ScriptDefinition(
    id: "clock-test", kind: .toy, cast: ["cat": ScriptCast()], score: ScriptScore(weight: 1),
    steps: [ScriptStep(kind: .chase, value: "ball"), ScriptStep(kind: .strike, value: "ball")])
  let engine = ScriptEngine(
    library: ScriptLibrary(scripts: [script], issues: []),
    bounds: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 1000), automatic: false)
  let actor = MindActor(id: "cat", capabilities: [], foot: WorldPoint(x: 0, y: 0), bodyLength: 100)
  #expect(engine.requestToy(scriptID: "clock-test", actor: actor, at: 0))
  var clock = SharedFrameClock()
  var heartbeat = DisplayHeartbeat(now: 0)
  _ = clock.advance(at: 0)
  let first = engine.tick(at: 0, actors: [actor])
  #expect(first.first?.action == .chase("ball"))
  engine.deliver(first.map { MindFeedback(token: $0.token, success: true) })
  // Simulate the display callback dying; the independent timer advances Mind.
  #expect(heartbeat.needsFallback(at: 0.6, paused: false))
  #expect(clock.advance(at: 0.6) > 0)
  let next = engine.tick(at: 0.6, actors: [actor])
  #expect(next.first?.action == .strike("ball"))
  heartbeat.bound(at: 0.6)
  heartbeat.callback(at: 0.7)
  #expect(!heartbeat.needsFallback(at: 0.8, paused: false))
  #expect(clock.advance(at: 0.8) > 0)
}
