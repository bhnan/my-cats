import Core
import Foundation

/// Window order is front-to-back. A platform carries only redacted window
/// identity and geometry; neither titles nor window contents are inspected.
public struct ParkourPlatform: Equatable, Sendable {
  public enum Source: Equatable, Sendable {
    case window(Int32, UInt32)
    case folder(String)
  }
  public let source: Source
  public let minX: Double, maxX: Double, y: Double
  public let isFrontWindow: Bool
  public init(source: Source, minX: Double, maxX: Double, y: Double, isFrontWindow: Bool = false) {
    self.source = source
    self.minX = minX
    self.maxX = maxX
    self.y = y
    self.isFrontWindow = isFrontWindow
  }
  public var length: Double { max(0, maxX - minX) }
}

public enum ParkourPlatforms {
  /// Split window edges around occluders and head-clearance obstructions.
  /// Folder positions have already passed Sense's visibility filter.
  public static func candidates(
    snapshot: WorldSnapshot, bodyLength: Double, sittingHeight: Double,
    occupiedFolders: Set<String> = []
  ) -> [ParkourPlatform] {
    guard bodyLength.isFinite, sittingHeight.isFinite, bodyLength > 0, sittingHeight > 0 else {
      return []
    }
    let area = snapshot.available
    var result: [ParkourPlatform] = []
    for (index, window) in snapshot.windows.enumerated() {
      let y = window.bounds.maxY
      let left = max(area.minX, window.bounds.minX)
      let right = min(area.maxX, window.bounds.maxX)
      guard y >= area.minY, y + sittingHeight <= area.maxY, right > left else { continue }
      var segments = [(left, right)]
      for (otherIndex, other) in snapshot.windows.enumerated() where index != otherIndex {
        let r = other.bounds
        let blocksHead = r.maxY > y && r.minY < y + sittingHeight
        let coversEdge = otherIndex < index && r.minY <= y && r.maxY >= y
        guard blocksHead || coversEdge else { continue }
        segments = segments.flatMap { segment -> [(Double, Double)] in
          guard r.minX < segment.1, r.maxX > segment.0 else { return [segment] }
          return [(segment.0, min(segment.1, r.minX)), (max(segment.0, r.maxX), segment.1)]
            .filter { $0.1 > $0.0 }
        }
      }
      let front =
        snapshot.frontWindow.map {
          $0.ownerPID == window.ownerPID && $0.number == window.number
        } ?? false
      for (a, b) in segments where b - a >= 3 * bodyLength {
        result.append(
          .init(
            source: .window(window.ownerPID, window.number), minX: a, maxX: b,
            y: y, isFrontWindow: front))
      }
    }
    for folder in snapshot.folders where !occupiedFolders.contains(folder.id) {
      let r = folder.bounds
      let x = (r.minX + r.maxX) / 2
      guard x >= area.minX, x <= area.maxX, r.maxY >= area.minY,
        r.maxY + sittingHeight <= area.maxY
      else { continue }
      let blocked = snapshot.windows.contains {
        $0.bounds.minX < r.maxX && $0.bounds.maxX > r.minX && $0.bounds.maxY > r.maxY
          && $0.bounds.minY < r.maxY + sittingHeight
      }
      if !blocked { result.append(.init(source: .folder(folder.id), minX: x, maxX: x, y: r.maxY)) }
    }
    return result
  }
  /// Follow the same window when it moves, or identify a safe immediate drop.
  public static func updateOccupancy(
    current: ParkourPlatform, foot: WorldPoint, candidates: [ParkourPlatform],
    bodyLength: Double, ground: WorldRect
  ) -> (foot: WorldPoint, mustDrop: Bool) {
    let matches = candidates.filter { $0.source == current.source }
    guard
      let next = matches.min(by: {
        abs(($0.minX + $0.maxX) / 2 - foot.x) < abs(($1.minX + $1.maxX) / 2 - foot.x)
      }),
      {
        if case .window = current.source { return next.length >= 3 * bodyLength }
        return true
      }()
    else {
      return (
        .init(
          x: min(ground.maxX, max(ground.minX, foot.x)),
          y: min(ground.maxY, max(ground.minY, foot.y))), true
      )
    }
    let shiftX = (next.minX + next.maxX - current.minX - current.maxX) / 2
    return (.init(x: min(next.maxX, max(next.minX, foot.x + shiftX)), y: next.y), false)
  }
}
