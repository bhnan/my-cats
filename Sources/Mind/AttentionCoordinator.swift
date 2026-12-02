import Core
import Foundation

public struct AttentionEvent: Equatable, Sendable {
  public enum Source: String, Sendable { case cursor, companion, ball, treat, window }
  public let source: Source
  public let point: WorldPoint
  public let onlyActor: String?
  public init(source: Source, point: WorldPoint, onlyActor: String? = nil) {
    self.source = source
    self.point = point
    self.onlyActor = onlyActor
  }
}
public struct AttentionIntent: Equatable, Sendable {
  public let actor: String
  public let event: AttentionEvent
}
/// Event-driven attention with per-actor monotonic cooldown. The caller records
/// only accepted requests; a rejected script never consumes cooldown.
public struct AttentionCoordinator: Sendable {
  private var lastAccepted: [String: Double] = [:]
  private var lastMouse: WorldPoint?
  private var lastMouseTime: Double?
  private var stillSince: [String: Double] = [:]
  private var cursorEmitted: Set<String> = []
  private var lastObservedMouse: WorldPoint?
  public private(set) var cursorConsumedForStillness = false
  private var lastCursorAccepted: [String: Double] = [:]
  private var lastWindow: WorldWindow?
  private var lastNear: Set<String> = []
  public init() {}
  public mutating func observePointer(_ cursor: WorldPoint) {
    if let previous = lastObservedMouse, cursor != previous {
      cursorConsumedForStillness = false
      cursorEmitted.removeAll()
      stillSince.removeAll()
    }
    lastObservedMouse = cursor
  }
  /// Detect input edges from successive snapshots; never read UI directly.
  public mutating func detect(
    actors: [MindActor], cursor: WorldPoint?, rollingBall: WorldPoint?, frontWindow: WorldWindow?,
    now: Double = 0
  ) -> [AttentionEvent] {
    var events: [AttentionEvent] = []
    if let cursor { observePointer(cursor) }
    let speed: Double
    if let cursor, let old = lastMouse, let t = lastMouseTime, now > t {
      speed = hypot(cursor.x - old.x, cursor.y - old.y) / (now - t)
    } else {
      speed = .infinity
    }
    for actor in actors {
      guard let cursor,
        hypot(cursor.x - actor.foot.x, cursor.y - actor.foot.y) <= 2 * actor.bodyLength,
        speed < 100
      else {
        stillSince.removeValue(forKey: actor.id)
        cursorEmitted.remove(actor.id)
        continue
      }
      if stillSince[actor.id] == nil { stillSince[actor.id] = now }
      if now - (stillSince[actor.id] ?? now) >= 0.5 && !cursorConsumedForStillness
        && !cursorEmitted.contains(actor.id) {
        events.append(.init(source: .cursor, point: cursor, onlyActor: actor.id))
        cursorEmitted.insert(actor.id)
      }
    }
    lastMouse = cursor
    lastMouseTime = now
    if let rollingBall { events.append(.init(source: .ball, point: rollingBall)) }
    var near: Set<String> = []
    for actor in actors {
      for other in actors where other.id != actor.id {
        let key = actor.id + "\u{1f}" + other.id
        if hypot(other.foot.x - actor.foot.x, other.foot.y - actor.foot.y) <= 3 * actor.bodyLength {
          near.insert(key)
          if !lastNear.contains(key) && other.state == "moving" {
            events.append(.init(source: .companion, point: other.foot, onlyActor: actor.id))
          }
        }
      }
      if lastWindow != frontWindow, let bounds = (frontWindow ?? lastWindow)?.bounds {
        let point = WorldPoint(
          x: min(bounds.maxX, max(bounds.minX, actor.foot.x)),
          y: min(bounds.maxY, max(bounds.minY, actor.foot.y)))
        events.append(.init(source: .window, point: point, onlyActor: actor.id))
      }
    }
    lastNear = near
    lastWindow = frontWindow
    return events
  }
  public func candidates(
    now: Double, actors: [MindActor], events: [AttentionEvent], critical: Set<String>
  ) -> [AttentionIntent] {
    var result: [AttentionIntent] = []
    for actor in actors {
      guard actor.state != "sleep", actor.states.contains("sitting"), !critical.contains(actor.id),
        now - lastAccepted[actor.id, default: -.infinity] >= 8
      else { continue }
      if let event = events.first(where: {
        ($0.onlyActor == nil || $0.onlyActor == actor.id)
          && ($0.source != .cursor || now - lastCursorAccepted[actor.id, default: -.infinity] >= 30)
          && hypot($0.point.x - actor.foot.x, $0.point.y - actor.foot.y)
            <= ($0.source == .cursor ? 2 : 4) * actor.bodyLength
      }) {
        result.append(.init(actor: actor.id, event: event))
      }
    }
    return result
  }
  public mutating func committed(
    actor: String, at now: Double, source: AttentionEvent.Source? = nil
  ) {
    lastAccepted[actor] = now
    if source == .cursor {
      lastCursorAccepted[actor] = now
      cursorConsumedForStillness = true
    }
  }
}
