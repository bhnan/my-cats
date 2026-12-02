import Core
import Foundation
import PetPackKit
import Testing

@testable import Mind

@Test func cursorStalkNeedsStillnessDistanceCapabilityAndCooldown() throws {
  let defaults = try JSONDecoder().decode(
    [String: PackJSON].self,
    from: Data(contentsOf: URL(fileURLWithPath: "Resources/config/needs-default.json")))
  var needs = NeedsState(parameters: try NeedsParameters.fromPersonality(defaults))
  needs.play = 0.7
  var actor = MindActor(
    id: "a", capabilities: ["stalk.in", "move.stalk", "stalk.strike"],
    foot: .init(x: 100, y: 100), bodyLength: 100, needs: needs)
  var coordinator = CursorStalkCoordinator()
  coordinator.observe(pointer: .init(x: 500, y: 100), at: 0)
  #expect(coordinator.target(for: actor, at: 2.9) == nil)
  #expect(coordinator.target(for: actor, at: 3) != nil)
  actor.needs?.play = 0.59
  #expect(coordinator.target(for: actor, at: 3) == nil)
  actor.needs?.play = 0.7
  coordinator.committed(actor: "a", at: 3)
  #expect(coordinator.target(for: actor, at: 302.9) == nil)
  #expect(coordinator.target(for: actor, at: 303) == nil)
  coordinator.observe(pointer: .init(x: 501, y: 100), at: 303)
  #expect(coordinator.target(for: actor, at: 305) == nil)
  #expect(coordinator.target(for: actor, at: 306) != nil)
  actor.state = "sleep"
  #expect(coordinator.target(for: actor, at: 306) == nil)
}

@Test func cursorStalkSchedulesFaceSlowApproachAndStrike() throws {
  let defaults = try JSONDecoder().decode(
    [String: PackJSON].self,
    from: Data(contentsOf: URL(fileURLWithPath: "Resources/config/needs-default.json")))
  var needs = NeedsState(parameters: try NeedsParameters.fromPersonality(defaults))
  needs.play = 0.7
  let actor = MindActor(
    id: "a", capabilities: ["stalk.in", "move.stalk", "stalk.strike"],
    foot: .init(x: 100, y: 100), bodyLength: 100, needs: needs)
  let engine = ScriptEngine(
    library: .init(scripts: [], issues: []),
    bounds: .init(minX: 0, minY: 0, maxX: 1000, maxY: 600), automatic: false)
  #expect(engine.requestCursorStalk(actor: actor, target: .init(x: 500, y: 100), at: 0))
  let expected: [MindAction] = [
    .face("right"),
    .play(capability: "stalk.in", count: 1, duration: nil, until: nil),
    .goWithGait(.init(x: 390, y: 100), "stalk"),
    .face("right"),
    .play(capability: "stalk.strike", count: 1, duration: nil, until: nil),
  ]
  for (i, action) in expected.enumerated() {
    let commands = engine.tick(at: Double(i), actors: [actor])
    #expect(commands.count == 1 && commands[0].action == action)
    if let command = commands.first { engine.deliver([.init(token: command.token, success: true)]) }
  }
}

@Test func socialStalkFacesCompanionBeforeCrouchAndBeforeStrike() throws {
  let library = try ScriptLibrary.load(directory: URL(fileURLWithPath: "Resources/scripts"))
  let script = try #require(library.scripts.first { $0.id == "stalk_social" })
  #expect(script.steps.map(\.kind) == [.face, .play, .goto, .face, .play])
  #expect(script.steps[0].value == "actor:b" && script.steps[1].value == "stalk.in")
  #expect(script.steps[2].gait == "stalk")
  #expect(script.steps[3].value == "actor:b" && script.steps[4].value == "stalk.strike")
}
