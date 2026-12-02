import Core
import Foundation

/// Simulation-only flight progress. The host starts this after the authored
/// takeoff and plays the authored landing after it reaches progress 1.
public struct JumpMotion: Sendable {
  public let arc: ParkourArc
  public let duration: Double
  private let startTime: Double
  public init?(
    from: WorldPoint, to: WorldPoint, maxRise: Double, duration: Double, startTime: Double
  ) {
    guard maxRise.isFinite, maxRise > 0, duration.isFinite, duration > 0, startTime.isFinite,
      from.x.isFinite, from.y.isFinite, to.x.isFinite, to.y.isFinite
    else { return nil }
    self.arc = ParkourArc(from: from, to: to, maxRise: maxRise)
    self.duration = duration
    self.startTime = startTime
  }
  public func sample(at time: Double) -> (foot: WorldPoint, complete: Bool) {
    let progress = time.isFinite ? min(1, max(0, (time - startTime) / duration)) : 0
    return (arc.point(at: progress), progress >= 1)
  }
}
