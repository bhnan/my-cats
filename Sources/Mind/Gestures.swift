import Core
import Foundation

public enum GestureEvent: Equatable, Sendable {
  case tap(String)
  case petStart(String)
  case petEnd(String)
}
/// Call with monotonic seconds and screen points. Button state does not affect petting.
public struct GestureRecognizer {
  private struct Sample {
    var time: Double
    var point: WorldPoint
  }
  private struct Press {
    var id: String
    var time: Double
    var point: WorldPoint
    var maxDistance: Double
  }
  private var down: Press?
  private var samples: [Sample] = []
  private var current: String?
  private var petting = false
  private var lastMovement: Double?
  public init() {}
  /// A physical press terminates no-button petting immediately, rather than
  /// leaving a stale pet state during a hand gesture.
  public mutating func stopPetting() -> [GestureEvent] {
    let events: [GestureEvent] = petting && current != nil ? [.petEnd(current!)] : []
    samples = []
    current = nil
    petting = false
    lastMovement = nil
    return events
  }
  public mutating func press(id: String, point: WorldPoint, time: Double) {
    down = Press(id: id, time: time, point: point, maxDistance: 0)
  }
  public mutating func release(id: String?, point: WorldPoint, time: Double) -> [GestureEvent] {
    defer { down = nil }
    guard let down, id == down.id, time >= down.time, time - down.time <= 0.3,
      max(down.maxDistance, hypot(point.x - down.point.x, point.y - down.point.y)) <= 5
    else { return [] }
    return [.tap(down.id)]
  }
  public mutating func sample(id: String?, point: WorldPoint, time: Double, bodyLength: Double)
    -> [GestureEvent]
  {
    var events: [GestureEvent] = []
    if var pressed = down {
      pressed.maxDistance = max(
        pressed.maxDistance, hypot(point.x - pressed.point.x, point.y - pressed.point.y))
      down = pressed
    }
    if id == nil, petting, let current, let lastMovement {
      if time - lastMovement >= 1 {
        events.append(.petEnd(current))
        self.current = nil
        samples = []
        petting = false
        self.lastMovement = nil
      }
      return events
    }
    if current != id {
      if petting, let current { events.append(.petEnd(current)) }
      current = id
      samples = []
      petting = false
      lastMovement = nil
    }
    guard let id, bodyLength > 0 else { return events }
    if let last = samples.last, hypot(point.x - last.point.x, point.y - last.point.y) > 0.5 {
      lastMovement = time
    }
    samples.append(Sample(time: time, point: point))
    samples.removeAll { $0.time < time - 1.5 }
    if !petting && samples.count >= 4 {
      var distance = 0.0
      var reversals = 0
      var previous: (Double, Double)?
      for (a, b) in zip(samples, samples.dropFirst()) {
        let dx = b.point.x - a.point.x
        let dy = b.point.y - a.point.y
        let d = hypot(dx, dy)
        if d <= 0.5 { continue }
        distance += d
        if let p = previous, p.0 * dx + p.1 * dy < 0 { reversals += 1 }
        previous = (dx, dy)
      }
      if reversals >= 2 && distance > bodyLength * 0.5 {
        petting = true
        lastMovement = time
        events.append(.petStart(id))
      }
    }
    if petting, let lastMovement, time - lastMovement >= 1 {
      petting = false
      samples = []
      self.lastMovement = nil
      events.append(.petEnd(id))
    }
    return events
  }
}
