import Body
import Core
import Foundation
import Mind
import PetPackKit
import Testing

@testable import RuntimeAdapters

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"] != nil))
@MainActor func parkourIntroAtSideCompletesWithoutPlayingRestTransition() throws {
  let root = URL(
    fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"])
  )
  .appendingPathComponent("xiashu.character")
  let package = try PackCodec.readCharacter(
    Data(contentsOf: root.appendingPathComponent("character.json"))
  ).value
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1400, maxY: 800)
  let foot = WorldPoint(x: 500, y: 200)
  let cat = try CharacterPresentationAdapter(
    package: package, root: root, masks: [:], bounds: bounds,
    origin: foot, destination: foot, demo: false)
  cat.mover = CharacterMover(
    character: package, pose: "side", foot: foot, facing: .right,
    displayScale: cat.scale, bounds: bounds)
  let engine = ScriptEngine(
    library: .init(scripts: [], issues: []), bounds: bounds, automatic: false)
  let cmd = MindCommand(
    token: 42, actor: package.id,
    action: .play(capability: "zoom.in", count: 1, duration: nil, until: nil))
  var queue = [HostAction(command: cmd)]
  var hearts: [String: Double] = [:]
  var zzz: [String: Double] = [:]
  let changed = HostActionRunner.process(
    queue: &queue, engine: engine, now: 0, cats: [cat], toys: nil,
    food: nil, foodBounds: nil, foodSlideSeconds: 1, toyCoordinator: ToyCoordinator(), petting: [],
    hearts: &hearts, zzz: &zzz, trace: false, onRelocation: { _ in }, log: { _ in })
  #expect(changed)
  #expect(queue.isEmpty)
  #expect(cat.mover.scheduler.pose == "side")
  #expect(cat.mover.scheduler.activeClip == nil)
}
