import Core
import Foundation

/// Observations of the actual Body output, rather than planned animation time.
public struct MovementTrace: Sendable {
  public let start: WorldPoint
  public private(set) var goal: WorldPoint?
  public let purpose: String
  public private(set) var clips: [String] = []
  public private(set) var pauses: [Double] = []
  /// Monotonic offsets in the engine timeline, kept for correlating a pause
  /// with an actual frame, route transition, or preemption in the host log.
  public private(set) var pauseWindows: [ClosedRange<Double>] = []
  private var lastFoot: WorldPoint
  private var hasMoved = false
  private var pauseStart: Double?
  public init(start: WorldPoint, goal: WorldPoint?, purpose: String) {
    self.start = start; self.goal = goal; self.purpose = purpose; self.lastFoot = start
  }
  public mutating func observe(foot: WorldPoint, goal: WorldPoint?, clip: String?, now: Double,
                               moving: Bool, turning: Bool) {
    if let goal { self.goal = goal }
    if let clip, clips.last != clip { clips.append(clip) }
    let changed = hypot(foot.x - lastFoot.x, foot.y - lastFoot.y) > 1e-6
    if changed { hasMoved = true }
    let beforeArrival = self.goal.map { hypot(foot.x - $0.x, foot.y - $0.y) > 1 } ?? true
    if moving && hasMoved && beforeArrival && !changed && !turning {
      if pauseStart == nil { pauseStart = now }
    } else if let start = pauseStart {
      let duration = max(0, now - start)
      if duration >= 1.0 / 24.0 - 1e-6 {
        pauses.append(duration)
        pauseWindows.append(start...now)
      }
      pauseStart = nil
    }
    lastFoot = foot
  }
}
