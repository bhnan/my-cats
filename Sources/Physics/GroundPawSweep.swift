import Core
import Foundation

/// Sweeps a ground-plane paw and a ball over the same physics step. The three
/// overlap intervals must intersect at one time; checking each axis over the
/// whole step separately would generate hits when the objects pass at different times.
public enum GroundPawSweep {
  public static func firstContact(
    pawStart: WorldPoint, pawEnd: WorldPoint, pawHeightStart: Double, pawHeightEnd: Double,
    ballStart: WorldPoint, ballEnd: WorldPoint, ballHeightStart: Double, ballHeightEnd: Double,
    horizontalRadius: Double, groundYTolerance: Double, heightTolerance: Double
  ) -> Double? {
    var low = 0.0
    var high = 1.0
    func restrict(_ start: Double, _ end: Double, _ tolerance: Double) -> Bool {
      guard tolerance >= 0, start.isFinite, end.isFinite, tolerance.isFinite else { return false }
      let speed = end - start
      if abs(speed) < 1e-12 { return abs(start) <= tolerance }
      let a = (-tolerance - start) / speed
      let b = (tolerance - start) / speed
      low = max(low, min(a, b))
      high = min(high, max(a, b))
      return low <= high
    }
    guard restrict(pawStart.x - ballStart.x, pawEnd.x - ballEnd.x, horizontalRadius),
      restrict(pawStart.y - ballStart.y, pawEnd.y - ballEnd.y, groundYTolerance),
      restrict(pawHeightStart - ballHeightStart, pawHeightEnd - ballHeightEnd, heightTolerance)
    else { return nil }
    return low
  }
}
