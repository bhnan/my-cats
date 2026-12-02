import Foundation

/// One parabola is used by planning and execution, in world points. The apex
/// stays under maxRise above the higher endpoint; the ground endpoint stays fixed.
public struct ParkourArc: Equatable, Sendable {
  public let from: WorldPoint, to: WorldPoint, extraRise: Double
  public init(from: WorldPoint, to: WorldPoint, maxRise: Double) {
    self.from = from
    self.to = to
    self.extraRise = max(0, (maxRise - max(0, to.y - from.y)) / 2)
  }
  public func point(at progress: Double) -> WorldPoint {
    let t = min(1, max(0, progress))
    return .init(
      x: from.x + (to.x - from.x) * t,
      y: from.y + (to.y - from.y) * t + 4 * extraRise * t * (1 - t))
  }
}
