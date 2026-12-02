import Core
import Foundation

/// Estimates release velocity in points/s using at most the last 100 ms.
/// Interpolates the window boundary rather than extending old samples.
public struct DragVelocity: Sendable {
  private struct Sample: Sendable { var time: Double, point: WorldPoint }
  private var samples: [Sample] = []
  public init() {}
  public mutating func record(time: Double, point: WorldPoint) {
    guard time.isFinite, point.x.isFinite, point.y.isFinite else { return }
    if let last = samples.last, time <= last.time { return }
    samples.append(Sample(time: time, point: point))
    while samples.count > 2 && samples[1].time < time - 0.1 { samples.removeFirst() }
  }
  public func velocity() -> WorldPoint {
    guard let last = samples.last, samples.count >= 2 else { return WorldPoint(x: 0, y: 0) }
    let cutoff = last.time - 0.1
    var first = samples[0]
    if samples.count > 1 && first.time < cutoff {
      let second = samples[1]
      let span = second.time - first.time
      if span > 0 {
        let fraction = min(1, max(0, (cutoff - first.time) / span))
        first = Sample(
          time: cutoff,
          point: WorldPoint(
            x: first.point.x + (second.point.x - first.point.x) * fraction,
            y: first.point.y + (second.point.y - first.point.y) * fraction))
      }
    }
    let dt = last.time - first.time
    guard dt > 0 else { return WorldPoint(x: 0, y: 0) }
    return WorldPoint(
      x: (last.point.x - first.point.x) / dt, y: (last.point.y - first.point.y) / dt)
  }
}
