import Core
import Foundation

public enum WorldGeometry {
  public static func area(_ r: WorldRect) -> Double {
    max(0, r.maxX - r.minX) * max(0, r.maxY - r.minY)
  }
  public static func intersection(_ a: WorldRect, _ b: WorldRect) -> WorldRect? {
    let r = WorldRect(
      minX: max(a.minX, b.minX), minY: max(a.minY, b.minY), maxX: min(a.maxX, b.maxX),
      maxY: min(a.maxY, b.maxY))
    return area(r) > 0 ? r : nil
  }
  /// Exact union, not a sum: overlapping windows must never double-count area.
  public static func coveredFraction(of item: WorldRect, by windows: [WorldRect]) -> Double {
    let total = area(item)
    guard total > 0 else { return 1 }
    let clips = windows.compactMap { intersection(item, $0) }
    let xs = Array(Set(clips.flatMap { [$0.minX, $0.maxX] })).sorted()
    guard xs.count > 1 else { return 0 }
    var covered = 0.0
    for i in 0..<(xs.count - 1) {
      let x0 = xs[i]
      let x1 = xs[i + 1]
      let intervals = clips.filter { $0.minX < x1 && $0.maxX > x0 }.map { ($0.minY, $0.maxY) }
        .sorted { $0.0 < $1.0 }
      var y0: Double?
      var y1 = 0.0
      var length = 0.0
      for (a, b) in intervals {
        if let start = y0 {
          if a <= y1 {
            y1 = max(y1, b)
          } else {
            length += y1 - start
            y0 = a
            y1 = b
          }
        } else {
          y0 = a
          y1 = b
        }
      }
      if let y0 { length += y1 - y0 }
      covered += (x1 - x0) * length
    }
    return min(1, covered / total)
  }
}

/// One logging cadence per sensor, independent of how often snapshots change.
public struct ObjectsLogThrottle: Sendable {
  private var last = -Double.infinity
  public init() {}
  public mutating func due(at now: Double) -> Bool {
    guard now.isFinite, now >= last, now - last >= 60 else { return false }
    last = now
    return true
  }
}

/// Redacted diagnostics: folder ids are opaque, window identity is PID and number,
/// never a title or application name.
public struct FolderCandidateDiagnostic: Equatable, Sendable {
  public let id: String
  public let usable: Bool
  public let coveredFraction: Double
  public let outsideFraction: Double
  public let blockers: [WorldWindow]
}
public struct FolderDiagnostics: Equatable, Sendable {
  /// Count in the last successful Finder response, nil before the first one.
  public let finderCount: Int?
  /// Result retained for behavior; may expire even when finderCount is known.
  public let retainedCount: Int
  public let usableCount: Int
  public let authorized: Bool
  public let status: String
  public let candidates: [FolderCandidateDiagnostic]
}

/// Retains the last successful Finder result for up to ten seconds of errors.
/// A permission denial immediately disables the object feature.
public struct SnapshotAccumulator: Sendable {
  public enum FolderResult: Sendable {
    case success([WorldFolder])
    case failure, denied
  }
  public private(set) var available: WorldRect, frontWindow: WorldWindow?,
    folders: [WorldFolder] = [], foldersAuthorized = true
  private var lastGood: [WorldFolder] = [], failureSince: Double?
  private var occluders: [WorldRect] = []
  private var identifiedOccluders: [WorldWindow] = []
  private var finderStatus = "not_yet_queried"
  private var lastFinderCount: Int?
  public init(available: WorldRect) { self.available = available }
  public mutating func updateScreen(_ value: WorldRect) {
    available = value
    refreshVisible()
  }
  public mutating func updateWindows(front: WorldWindow?, occluders: [WorldRect]) {
    frontWindow = front
    self.occluders = occluders
    identifiedOccluders = []
    refreshVisible()
  }
  public mutating func updateWindows(front: WorldWindow?, occluderWindows: [WorldWindow]) {
    frontWindow = front
    identifiedOccluders = occluderWindows
    occluders = occluderWindows.map(\.bounds)
    refreshVisible()
  }
  public mutating func updateFolders(_ result: FolderResult, now: Double) {
    switch result {
    case .success(let value):
      finderStatus = "ok"
      lastFinderCount = value.count
      lastGood = value
      failureSince = nil
      foldersAuthorized = true
    case .denied:
      finderStatus = "denied"
      lastGood = []
      failureSince = nil
      foldersAuthorized = false
    case .failure:
      finderStatus = "failure_using_previous"
      if failureSince == nil { failureSince = now }
      if now - (failureSince ?? now) >= 10 {
        lastGood = []
        finderStatus = "failure_expired"
      }
    }
    refreshVisible()
  }
  private func outsideRects(for r: WorldRect) -> [WorldRect] {
    let a = available
    return [
      WorldRect(minX: r.minX, minY: r.minY, maxX: min(r.maxX, a.minX), maxY: r.maxY),
      WorldRect(minX: max(r.minX, a.maxX), minY: r.minY, maxX: r.maxX, maxY: r.maxY),
      WorldRect(minX: r.minX, minY: r.minY, maxX: r.maxX, maxY: min(r.maxY, a.minY)),
      WorldRect(minX: r.minX, minY: max(r.minY, a.maxY), maxX: r.maxX, maxY: r.maxY),
    ]
  }
  private func fractionCovered(_ folder: WorldFolder) -> Double {
    WorldGeometry.coveredFraction(
      of: folder.bounds, by: occluders + outsideRects(for: folder.bounds))
  }
  private mutating func refreshVisible() {
    folders = lastGood.filter { fractionCovered($0) <= 0.3 }
  }
  public var folderDiagnostics: FolderDiagnostics {
    let candidates = lastGood.map { folder in
      let coverage = fractionCovered(folder)
      return FolderCandidateDiagnostic(
        id: folder.id, usable: coverage <= 0.3, coveredFraction: coverage,
        outsideFraction: WorldGeometry.coveredFraction(
          of: folder.bounds, by: outsideRects(for: folder.bounds)),
        blockers: identifiedOccluders.filter {
          WorldGeometry.intersection(folder.bounds, $0.bounds) != nil
        })
    }
    return FolderDiagnostics(
      finderCount: lastFinderCount, retainedCount: lastGood.count,
      usableCount: candidates.filter(\.usable).count,
      authorized: foldersAuthorized, status: finderStatus, candidates: candidates)
  }
  public var snapshot: WorldSnapshot {
    WorldSnapshot(
      available: available, frontWindow: frontWindow, folders: folders,
      foldersAuthorized: foldersAuthorized, windows: identifiedOccluders)
  }

  /// Derive a display-local immutable snapshot from the same Finder result and
  /// window sample. Do not re-query Finder once per display.
  public func snapshot(available area: WorldRect) -> WorldSnapshot {
    var copy = self
    copy.updateScreen(area)
    return copy.snapshot
  }
}
