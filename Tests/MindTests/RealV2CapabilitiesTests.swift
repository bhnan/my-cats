import Body
import Core
import Foundation
import PetPackKit
import Testing

@testable import Mind

/// Uses the locally compiled N2-derived packs, including the later personality
/// update. Assets and compiled packs intentionally remain outside the repo.
@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"] != nil))
func realV2PackagesDriveCapabilitiesAndQuickButtons() throws {
  let root = URL(
    fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"]))
  func read(_ id: String) throws -> CharacterPackage {
    try PackCodec.readCharacter(
      Data(contentsOf: root.appendingPathComponent("\(id).character/character.json"))
    ).value
  }
  let xia = try read("xiashu")
  let small = try read("xiaodongxi")
  func caps(_ cat: CharacterPackage) -> Set<String> { Set(cat.clips.flatMap(\.capabilities)) }
  let shared: Set<String> = [
    "handle.lift.in", "handle.lift.loop", "handle.lift.out",
    "handle.hold.in", "handle.hold.loop", "handle.hold.out", "attend", "eat.in", "eat.loop",
    "eat.out",
  ]
  #expect(shared.isSubset(of: caps(xia)))
  #expect(shared.isSubset(of: caps(small)))
  #expect(
    Set([
      "handle.hold.escape", "zoom.in", "move.sprint", "move.skid", "move.jump", "zoom.out",
      "stalk.in", "move.stalk", "stalk.strike",
    ]).isSubset(of: caps(xia)))
  #expect(
    Set(["beg", "sniff.air", "fear.startle", "fear.cower.in", "fear.cower.loop", "fear.cower.out"])
      .isSubset(of: caps(small)))
  #expect(!caps(small).contains("handle.hold.escape"))
  #expect(HeldEffect.resolve(xia.personalityV2) == nil)
  #expect(HeldEffect.resolve(small.personalityV2) == .hearts)
  for cat in [xia, small] {
    for purpose in [CharacterPose.Purpose.rest, .move, .sleep] {
      let pose = try #require(cat.poses.first(where: { $0.purpose == purpose }))
      if case .animated = HandlingClipSelector.select(character: cat, pose: pose.name, mode: .lift)
      {
      } else {
        Issue.record("\(cat.id) \(pose.name) lift not recognized")
      }
      if case .animated = HandlingClipSelector.select(character: cat, pose: pose.name, mode: .hold)
      {
      } else {
        Issue.record("\(cat.id) \(pose.name) hold not recognized")
      }
    }
  }
  func buttons(_ cat: CharacterPackage) throws -> [String] {
    let rest = try #require(cat.poses.first(where: { $0.purpose == .rest }))
    let canHold: Bool
    if case .animated = HandlingClipSelector.select(character: cat, pose: rest.name, mode: .hold) {
      canHold = true
    } else {
      canHold = false
    }
    let available = caps(cat)
    let canParkour = ["zoom.in", "move.sprint", "zoom.out"].allSatisfy(available.contains)
    var bar = QuickActionBar()
    for time in [0.0, 0.6] {
      bar.update(
        now: time, pointer: .init(x: 50, y: 50), speed: 0, hitActor: cat.id,
        actorBounds: .init(minX: 0, minY: 0, maxX: 100, maxY: 100),
        symbols: cat.quickActions ?? [], enabled: true, suppressed: false, treatCount: 0,
        hasBall: true, hasWand: true, canHold: canHold, hasFood: true, canParkour: canParkour)
    }
    return bar.buttons.map(\.symbol)
  }
  #expect(try buttons(xia) == ["🍗", "🧶", "🪶", "🤗", "⚡"])
  #expect(try buttons(small) == ["🍗", "🧶", "🪶", "🤗"])
}
