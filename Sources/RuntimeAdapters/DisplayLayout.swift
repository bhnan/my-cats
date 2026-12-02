import Core
import Foundation

/// Geometry uses AppKit's global, bottom-left desktop coordinates in points.
public struct DisplayArea: Equatable, Sendable {
  public let id: UInt32
  public let frame: WorldRect
  public let available: WorldRect
  public let scale: Double

  public init(id: UInt32, frame: WorldRect, available: WorldRect, scale: Double) {
    self.id = id
    self.frame = frame
    self.available = available
    self.scale = scale
  }
}

/// Shared edge ownership is half-open, so dragging across a seam changes owner
/// at one unambiguous point. In a physical gap, keep the previous owner.
public struct DisplayLayout: Sendable {
  public let displays: [DisplayArea]
  public let mainID: UInt32

  public init(displays: [DisplayArea], mainID: UInt32) {
    self.displays = displays
    self.mainID = mainID
  }

  public func display(id: UInt32) -> DisplayArea? {
    displays.first { $0.id == id }
  }

  public func display(at point: WorldPoint, retaining previous: UInt32? = nil) -> DisplayArea? {
    let matches = displays.filter {
      point.x >= $0.frame.minX && point.x < $0.frame.maxX && point.y >= $0.frame.minY
        && point.y < $0.frame.maxY
    }
    if let previous, let same = matches.first(where: { $0.id == previous }) { return same }
    if let first = matches.first { return first }
    // A pointer in an arrangement gap must not migrate without entering a screen.
    if let previous, let same = display(id: previous) { return same }
    return display(id: mainID) ?? displays.first
  }

  public func clamped(_ point: WorldPoint, on displayID: UInt32) -> WorldPoint? {
    guard let area = display(id: displayID)?.available,
      area.minX <= area.maxX, area.minY <= area.maxY
    else { return nil }
    return WorldPoint(
      x: min(area.maxX, max(area.minX, point.x)),
      y: min(area.maxY, max(area.minY, point.y)))
  }
}

/// Entity membership is independent of its on-screen draw coordinates.
public struct DisplayMembership: Sendable {
  public private(set) var owners: [String: UInt32] = [:]
  public init() {}
  public mutating func assign(_ entity: String, to display: UInt32) { owners[entity] = display }
  public mutating func remove(_ entity: String) { owners.removeValue(forKey: entity) }
  public func sameDisplay(_ first: String, _ second: String) -> Bool {
    guard let a = owners[first], let b = owners[second] else { return false }
    return a == b
  }
  /// Returns the previous and new IDs only when the object really crosses screens.
  @discardableResult public mutating func drag(
    _ entity: String, pointer: WorldPoint, layout: DisplayLayout
  ) -> (from: UInt32, to: UInt32)? {
    guard let previous = owners[entity],
      let destination = layout.display(at: pointer, retaining: previous)?.id,
      previous != destination
    else { return nil }
    owners[entity] = destination
    return (previous, destination)
  }
  /// On unplug, held entities follow the pointer; the others return to main.
  public mutating func reconcile(
    layout: DisplayLayout, held: Set<String>, pointer: WorldPoint
  ) -> [(entity: String, from: UInt32, to: UInt32)] {
    guard let fallback = layout.display(id: layout.mainID) ?? layout.displays.first else {
      return []
    }
    var changes: [(entity: String, from: UInt32, to: UInt32)] = []
    for (entity, previous) in owners.sorted(by: { $0.key < $1.key }) {
      guard layout.display(id: previous) == nil else { continue }
      let dest =
        held.contains(entity) ? (layout.display(at: pointer)?.id ?? fallback.id) : fallback.id
      owners[entity] = dest
      changes.append((entity, previous, dest))
    }
    return changes
  }
}
