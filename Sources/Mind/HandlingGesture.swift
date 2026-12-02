import Core
import Foundation

/// Pointer classification for 002 §6.1. Times are monotonic seconds and points
/// are screen points. The host determines the hit-tested actor at press time.
public struct HandlingGesture: Sendable {
  public enum Kind: String, Equatable, Sendable { case lift, hold }
  public enum Event: Equatable, Sendable {
    case tap(String)
    case began(String, Kind)
    case moved(String, Kind, WorldPoint)
    case ended(String, Kind, WorldPoint)
    case cancelled(String)
  }
  private struct Press: Sendable {
    var actor: String
    var start: WorldPoint
    var time: Double
    var maxDistance: Double = 0
    var active: Kind?
    var deferred: Kind?
    var waitingForJoint: Bool
    var rejected = false
  }
  private var press: Press?
  public init() {}
  public mutating func begin(actor: String, point: WorldPoint, time: Double, jointPlaying: Bool) {
    guard time.isFinite else { return }
    press = Press(actor: actor, start: point, time: time, waitingForJoint: jointPlaying)
  }
  /// Call even when the pointer is no longer over the cat. `buttonDown` is
  /// sampled from the real device so a missing mouse-up cannot strand a cat.
  public mutating func update(
    point: WorldPoint, time: Double, buttonDown: Bool, jointPlaying: Bool, supportsHold: Bool,
    finishingJointChain: Bool = false
  ) -> [Event] {
    guard var p = press, time.isFinite, time >= p.time else { return [] }
    let distance = hypot(point.x - p.start.x, point.y - p.start.y)
    p.maxDistance = max(p.maxDistance, distance)
    let elapsed = time - p.time
    if p.waitingForJoint {
      if !buttonDown || (elapsed > 5 && !finishingJointChain) {
        press = nil
        return [.cancelled(p.actor)]
      }
      if p.deferred == nil && !p.rejected {
        if elapsed <= 0.5 && p.maxDistance > 5 {
          p.deferred = .lift
        } else if elapsed >= 0.5 && p.maxDistance <= 5 {
          if supportsHold { p.deferred = .hold } else { p.rejected = true }
        }
      }
      if jointPlaying {
        press = p
        return []
      }
      // The same physical press takes over once the joint segment ends.
      p.waitingForJoint = false
      if let kind = p.deferred {
        p.active = kind
        press = p
        return [.began(p.actor, kind)]
      }
    }
    if !buttonDown {
      press = nil
      if let kind = p.active { return [.ended(p.actor, kind, point)] }
      if !p.rejected && elapsed <= 0.5 && p.maxDistance <= 5 { return [.tap(p.actor)] }
      return []
    }
    if let kind = p.active {
      press = p
      return [.moved(p.actor, kind, point)]
    }
    guard !p.rejected else {
      press = p
      return []
    }
    let kind: Kind?
    if elapsed <= 0.5 && p.maxDistance > 5 {
      kind = .lift
    } else if elapsed >= 0.5 && p.maxDistance <= 5 {
      if supportsHold {
        kind = .hold
      } else {
        p.rejected = true
        kind = nil
      }
    } else {
      kind = nil
    }
    if let kind {
      p.active = kind
      press = p
      return [.began(p.actor, kind)]
    }
    press = p
    return []
  }
  public mutating func pause(point: WorldPoint) -> [Event] {
    guard let p = press else { return [] }
    press = nil
    guard let kind = p.active else { return [.cancelled(p.actor)] }
    return [.ended(p.actor, kind, point)]
  }
}
