import Body
import Core
import Foundation
import Mind
import PetPackKit
import Stage

/// Stage-side adapter for the Mind-owned joint timeline and pair rendering.
@MainActor public final class JointRenderer {
  public struct Display {
    public let hidden: Set<String>
    public let transition: StagePairTransition?
    public let pair: StageSprite?
  }
  private struct VisualState {
    var lastSprite: StageSprite?, lastReference: FrameReference?
    var missedFrames = 0
  }
  private var visual = VisualState()
  public init() {}
  public func reset() { visual = VisualState() }
  public func advance(
    coordinator: SocialCoordinator, player: PairPlayer, tick: UInt64,
    cats: [CharacterPresentationAdapter], lastSprites: inout [String: StageSprite],
    engine: ScriptEngine?, log: (String) -> Void
  ) throws -> Display? {
    guard let run = coordinator.joint else {
      return nil
    }
    let ready =
      run.startTick != nil
      || (player.prewarm(run.timeline) && run.actors.allSatisfy { lastSprites[$0] != nil })
    let advance = coordinator.advanceJoint(tick: tick, ready: ready)
    let active: SocialCoordinator.JointSession
    let applyExit: Bool
    switch advance {
    case .waiting:
      return nil
    case .frame(let session, _, _, let apply, let started):
      active = session
      applyExit = apply
      if started { log("M5 joint start \(session.timeline.scaleGroup) tick=\(tick)") }
    case .complete(let session, let apply):
      active = session
      applyExit = apply
    }
    if applyExit {
      for placement in active.timeline.exit {
        guard let cat = cats.first(where: { $0.package.id == placement.character }),
          let sprite = lastSprites[placement.character]
        else { throw StageDecodeError.message("missing pair exit actor") }
        let position = active.layout.position(of: placement.foot)
        let face: Facing
        switch active.layout.facing(of: placement) {
        case .left: face = .left
        case .right: face = .right
        case .front: face = cat.mover.facing
        }
        lastSprites[placement.character] = try cat.restorePairExit(
          position, facing: face, sprite: sprite)
      }
    }
    let elapsed: Int
    let expected: PairTimeline.Frame
    switch advance {
    case .waiting: return nil
    case .complete:
      coordinator.finishJoint(engine: engine)
      log(
        "M5 joint complete \(active.timeline.scaleGroup) frames=\(active.timeline.totalFrames) cacheMisses=\(visual.missedFrames)"
      )
      visual = VisualState()
      return nil
    case .frame(_, let time, let frame, _, _):
      elapsed = time
      expected = frame
    }
    if let (sprite, _) = try player.sprite(
      timeline: active.timeline, elapsed: elapsed, layout: active.layout)
    {
      if visual.lastReference?.clip != sprite.reference?.clip
        || visual.lastReference?.segment != sprite.reference?.segment
        || (visual.lastReference?.frame ?? -1) > (sprite.reference?.frame ?? -1)
      {
        if let ref = sprite.reference {
          log("M5 pair frame \(ref.clip)/\(ref.segment)/\(ref.frame) tick=\(tick)")
        }
      }
      visual.lastReference = sprite.reference
      visual.lastSprite = sprite
    } else {
      visual.missedFrames += 1
    }
    guard let sprite = visual.lastSprite else { return nil }
    let singles = active.actors.sorted().compactMap { lastSprites[$0] }
    guard singles.count == 2 else {
      throw StageDecodeError.message("missing single sprites for pair")
    }
    if expected.pairAmount < 1 {
      return Display(
        hidden: active.actors,
        transition: StagePairTransition(
          first: singles[0], second: singles[1], pair: sprite, amount: expected.pairAmount),
        pair: nil)
    }
    return Display(hidden: active.actors, transition: nil, pair: sprite)
  }
}
