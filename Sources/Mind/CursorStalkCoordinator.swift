import Core
import Foundation

/// Tracks pointer stillness on the monotonic timeline; the host commits only
/// after the engine has reserved the character, so a busy actor loses no cooldown.
public struct CursorStalkCoordinator: Sendable {
  private var pointer: WorldPoint?
  private var stillSince: Double?
  private var lastCommitted: [String: Double] = [:]
  private var committedForStillness = false
  public init() {}

  public mutating func observe(pointer point: WorldPoint, at now: Double) {
    guard now.isFinite, point.x.isFinite, point.y.isFinite else { return }
    if pointer != point || (stillSince.map { now < $0 } ?? true) {
      if pointer != point { committedForStillness = false }
      pointer = point
      stillSince = now
    }
  }

  public func target(for actor: MindActor, at now: Double) -> WorldPoint? {
    guard !committedForStillness, let point = pointer, let start = stillSince, now.isFinite, now - start >= 3,
      now - lastCommitted[actor.id, default: -.infinity] >= 300,
      actor.state != "sleep",
      actor.states.isDisjoint(with: ["held", "startled", "hiding", "parkour", "joint"]),
      (actor.needs?.play ?? 0) >= 0.6, actor.bodyLength.isFinite, actor.bodyLength > 0,
      ["stalk.in", "move.stalk", "stalk.strike"].allSatisfy(actor.capabilities.contains),
      hypot(point.x - actor.foot.x, point.y - actor.foot.y) <= 5 * actor.bodyLength
    else { return nil }
    return point
  }
  public mutating func committed(actor: String, at now: Double) {
    guard now.isFinite else { return }
    lastCommitted[actor] = now
    committedForStillness = true
  }
}
