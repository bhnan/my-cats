import Core
import Foundation

public enum WalkRoute {
  /// Each leg satisfies |dy| <= |dx|/2. Return nil if two in-bounds legs are impossible.
  public static func plan(
    from a: WorldPoint, to b: WorldPoint, within bounds: WorldRect,
    maxSlope: Double = 0.5
  ) -> [WorldPoint]? {
    guard bounds.contains(a), bounds.contains(b), maxSlope.isFinite, maxSlope > 0 else {
      return nil
    }
    let dx = b.x - a.x
    let dy = b.y - a.y
    if abs(dy) <= abs(dx) * maxSlope { return [b] }
    // Via a horizontal excursion. Splitting the vertical change in half minimizes its required width.
    for sign in [1.0, -1.0] {
      let excursion = abs(dy) / (2 * maxSlope)
      let m = WorldPoint(
        x: sign > 0 ? max(a.x, b.x) + excursion : min(a.x, b.x) - excursion, y: (a.y + b.y) / 2)
      if bounds.contains(m), abs(m.y - a.y) <= abs(m.x - a.x) * maxSlope,
        abs(b.y - m.y) <= abs(b.x - m.x) * maxSlope
      {
        return [m, b]
      }
    }
    // For non-vertical targets, one leg can take more vertical displacement than the other.
    for x in [bounds.minX, bounds.maxX] {
      let first = abs(x - a.x) * maxSlope
      let second = abs(b.x - x) * maxSlope
      let low = max(bounds.minY, max(a.y - first, b.y - second))
      let high = min(bounds.maxY, min(a.y + first, b.y + second))
      if low <= high {
        let y = min(high, max(low, (a.y + b.y) / 2))
        return [WorldPoint(x: x, y: y), b]
      }
    }
    return nil
  }
}
public enum WalkSpeed {
  /// Relative speed at the center of a displayed frame, with zero-speed endpoints.
  public static func factor(segment: String, frame: Int, count: Int) -> Double {
    guard count > 0, frame >= 0, frame < count else { return 0 }
    if count == 1 { return segment == "loop" ? 1 : 0 }
    let t = Double(frame) / Double(count - 1)
    switch segment {
    case "intro": return t
    case "loop": return 1
    case "outro": return 1 - t
    default: return 0
    }
  }
  public static func step(
    bodyLength: Double, gaitSpeed: Double, segment: String, frame: Int, count: Int
  ) -> Double {
    bodyLength * gaitSpeed / 24 * factor(segment: segment, frame: frame, count: count)
  }
}
public struct SharedFrameClock: Sendable {
  public private(set) var tick: UInt64 = 0
  private var origin: Double?
  public init() {}
  public mutating func shiftOrigin(by seconds: Double) {
    if let origin, seconds > 0 { self.origin = origin + seconds }
  }
  /// Legacy single-step API for deterministic logic tests.
  @discardableResult public mutating func advance() -> UInt64 {
    tick += 1
    return tick
  }
  /// Advance against a monotonic clock; returned steps include frames that may
  /// be simulated but omitted from rendering after a late callback.
  public mutating func advance(at now: Double) -> Int {
    guard now.isFinite else { return 0 }
    if origin == nil { origin = now }
    let elapsed = max(0, now - (origin ?? now))
    let target = UInt64((elapsed * 24).rounded(.down)) + 1
    guard target > tick else { return 0 }
    let steps = target - tick
    tick = target
    return Int(clamping: steps)
  }
}
public enum TurnRule {
  public static func canTurn(purpose: String) -> Bool { purpose == "rest" }
}
