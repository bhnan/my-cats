import Core
import Foundation

/// An actor finishes its current gait before pursuing a changed target.
/// Values are provided by the host's monotonic clock and current world snapshot.
public struct MovingTargetGate: Sendable {
  public enum Decision: Equatable, Sendable {
    case unchanged
    case stop
    case wait
    case replan
    case restart
  }
  private var sampledAt = -Double.infinity
  private var target: WorldPoint?
  private var stopping = false
  private var pending = false
  public var hasPendingChange: Bool { pending }
  public init() {}
  public mutating func requestStop() { stopping = true; pending = false }
  public mutating func update(
    now: Double, position: WorldPoint, held: Bool, moving: Bool,
    boundary: Bool = false, forceCheck: Bool = false
  ) -> Decision {
    if stopping {
      if moving || held { return .wait }
      stopping = false
      target = position
      sampledAt = now
      return .restart
    }
    if held {
      pending = false
      stopping = true
      return moving ? .stop : .wait
    }
    if pending {
      guard boundary || !moving else { return .wait }
      pending = false
      target = position
      sampledAt = now
      return moving ? .replan : .restart
    }
    guard forceCheck || now - sampledAt >= 0.25 else { return .unchanged }
    sampledAt = now
    guard let old = target else { target = position; return .unchanged }
    guard hypot(position.x - old.x, position.y - old.y) > 1 else { return .unchanged }
    if moving {
      if boundary { target = position; return .replan }
      pending = true
      return .wait
    }
    target = position
    return .restart
  }
}
