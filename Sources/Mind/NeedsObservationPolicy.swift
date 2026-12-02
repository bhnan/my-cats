import Core
import Foundation

/// Pure interpretation of the host's world observations.
public enum NeedsObservationPolicy {
  public static func make(
    actor: MindActor, others: [MindActor], toyPositions: [WorldPoint], cursor: WorldPoint,
    cursorRecentlyMoved: Bool, aloneDistanceBodies: Double, parkour: Bool,
    reservation: String?, activeClip: String
  ) -> NeedsTracker.Observation {
    func near(_ point: WorldPoint, bodies: Double) -> Bool {
      hypot(point.x - actor.foot.x, point.y - actor.foot.y) <= bodies * actor.bodyLength
    }
    let alone = !others.contains { near($0.foot, bodies: aloneDistanceBodies) }
    let visible =
      toyPositions.contains { near($0, bodies: 4) }
      || (cursorRecentlyMoved && near(cursor, bodies: 4))
    let activity: NeedsState.Activity
    if parkour {
      activity = .parkour
    } else if actor.state == "sleep" {
      activity = .sleeping
    } else if reservation?.hasPrefix("toy_") == true {
      activity = .play
    } else if actor.state == "moving" {
      activity = activeClip.contains("run") ? .run : .walk
    } else {
      activity = .idle
    }
    return .init(
      activity: activity, awake: actor.state != "sleep",
      toyOrCursorVisible: visible, alone: alone, held: actor.states.contains("held"))
  }
}
