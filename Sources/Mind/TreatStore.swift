import Core
import Foundation

/// Ground-plane treats; ownership is explicit and eating can be cancelled
/// without deleting the treat. Coordinates are screen points, y upwards.
public struct TreatStore: Sendable {
  public struct Treat: Equatable, Sendable {
    public let id: Int
    public var ground: WorldPoint
    public var owner: String?
    public fileprivate(set) var beingDragged: Bool = false
    public let bodyLength: Double?
    public fileprivate(set) var scale: Double = 1
  }
  public enum Event: Equatable, Sendable {
    case placed(Int, WorldPoint)
    case claimed(Int, String)
    case started(Int, String)
    case completed(Int, String)
    case released(Int, String)
  }
  private struct Eating: Sendable { let id: Int, actor: String, start: Double, duration: Double }
  private var eating: [Int: Eating] = [:]
  private var eatingIntros: Set<Int> = []
  public func isEating(actor: String) -> Bool { eating.values.contains { $0.actor == actor } }
  public func isBeingEaten(_ id: Int) -> Bool { eating[id] != nil || eatingIntros.contains(id) }
  public mutating func beginEatingIntro(actor: String) -> Bool {
    guard let treat = treats.first(where: { $0.owner == actor }) else { return false }
    eatingIntros.insert(treat.id)
    return true
  }
  /// Atomically take a placed treat; an active bite cannot be interrupted.
  public mutating func beginDrag(_ id: Int) -> (started: Bool, previousOwner: String?) {
    guard !isBeingEaten(id),
      let i = treats.firstIndex(where: { $0.id == id && !$0.beingDragged })
    else { return (false, nil) }
    let owner = treats[i].owner
    treats[i].owner = nil
    treats[i].beingDragged = true
    return (true, owner)
  }
  public private(set) var treats: [Treat] = []
  private var nextID = 0
  public let maximum = 3
  public init() {}
  @discardableResult public mutating func place(
    _ point: WorldPoint, bounds: WorldRect, bodyLength: Double? = nil, dragging: Bool = false
  ) -> Event? {
    guard treats.count < maximum, point.x.isFinite, point.y.isFinite,
      bodyLength.map({ $0.isFinite && $0 > 0 }) ?? true
    else { return nil }
    let clamped = WorldPoint(
      x: min(bounds.maxX, max(bounds.minX, point.x)), y: min(bounds.maxY, max(bounds.minY, point.y))
    )
    nextID += 1
    treats.append(
      Treat(id: nextID, ground: clamped, beingDragged: dragging, bodyLength: bodyLength))
    return .placed(nextID, clamped)
  }
  /// Pointer dragging is separate from claims: nobody can claim a treat until
  /// the user releases it, even while the pointer crosses a cat.
  public mutating func drag(_ id: Int, to point: WorldPoint, bounds: WorldRect) -> Bool {
    guard point.x.isFinite, point.y.isFinite,
      let i = treats.firstIndex(where: { $0.id == id && $0.beingDragged && $0.owner == nil })
    else { return false }
    treats[i].ground = WorldPoint(
      x: min(bounds.maxX, max(bounds.minX, point.x)),
      y: min(bounds.maxY, max(bounds.minY, point.y)))
    return true
  }
  public mutating func drop(_ id: Int) -> Bool {
    guard let i = treats.firstIndex(where: { $0.id == id && $0.beingDragged }) else { return false }
    treats[i].beingDragged = false
    return true
  }
  /// Rehome an existing item after its world area disappears.
  public mutating func rehome(_ id: Int, bounds: WorldRect) -> Bool {
    guard let i = treats.firstIndex(where: { $0.id == id }) else { return false }
    let p = treats[i].ground
    treats[i].ground = .init(
      x: min(bounds.maxX, max(bounds.minX, p.x)),
      y: min(bounds.maxY, max(bounds.minY, p.y)))
    return true
  }
  /// Move an owned treat along its scripted path; no Box2D body is involved.
  @discardableResult public mutating func move(
    _ id: Int, actor: String, to point: WorldPoint, bounds: WorldRect
  ) -> Bool {
    guard point.x.isFinite, point.y.isFinite,
      let i = treats.firstIndex(where: { $0.id == id && $0.owner == actor })
    else { return false }
    treats[i].ground = WorldPoint(
      x: min(bounds.maxX, max(bounds.minX, point.x)), y: min(bounds.maxY, max(bounds.minY, point.y))
    )
    return true
  }
  @discardableResult public mutating func claim(_ id: Int, actor: String) -> Event? {
    guard !actor.isEmpty, !treats.contains(where: { $0.owner == actor }),
      let i = treats.firstIndex(where: { $0.id == id && $0.owner == nil && !$0.beingDragged })
    else { return nil }
    treats[i].owner = actor
    return .claimed(id, actor)
  }
  @discardableResult public mutating func startEating(
    _ id: Int, actor: String, at now: Double, duration: Double
  ) -> Event? {
    guard now.isFinite, duration.isFinite, duration > 0,
      treats.contains(where: { $0.id == id && $0.owner == actor }), eating[id] == nil
    else { return nil }
    eating[id] = Eating(id: id, actor: actor, start: now, duration: duration)
    eatingIntros.remove(id)
    return .started(id, actor)
  }
  /// Returns completions exactly once; the caller applies hunger reduction.
  public mutating func advance(to now: Double) -> [Event] {
    guard now.isFinite else { return [] }
    var result: [Event] = []
    for e in eating.values.sorted(by: { $0.id < $1.id }) {
      guard let i = treats.firstIndex(where: { $0.id == e.id }) else {
        eating[e.id] = nil
        continue
      }
      let progress = min(1, max(0, (now - e.start) / e.duration))
      treats[i].scale = 1 - progress
      if progress >= 1 {
        treats.remove(at: i)
        eating[e.id] = nil
        result.append(.completed(e.id, e.actor))
      }
    }
    return result
  }
  @discardableResult public mutating func release(actor: String) -> Event? {
    guard let i = treats.firstIndex(where: { $0.owner == actor }) else { return nil }
    let id = treats[i].id
    treats[i].owner = nil
    treats[i].scale = 1
    eating[id] = nil
    eatingIntros.remove(id)
    return .released(id, actor)
  }
}
