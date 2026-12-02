import Core
import Foundation

public enum FolderPlace: String, CaseIterable, Sendable { case top, left, right, below }
public enum FolderGeometry {
  /// Finder labels can wrap onto a second line; keep the whole label visible.
  public static let labelClearancePoints = 44.0
  /// Local footprint uses the cat foot as origin and the y-up screen convention.
  public static func foot(folder: WorldRect, place: FolderPlace, footprint: WorldRect) -> WorldPoint
  {
    switch place {
    case .top:
      return WorldPoint(x: (folder.minX + folder.maxX) / 2, y: folder.maxY - footprint.minY)
    case .left: return WorldPoint(x: folder.minX - footprint.maxX, y: folder.minY)
    case .right: return WorldPoint(x: folder.maxX - footprint.minX, y: folder.minY)
    case .below:
      return WorldPoint(
        x: (folder.minX + folder.maxX - footprint.minX - footprint.maxX) / 2,
        y: folder.minY - labelClearancePoints - footprint.maxY)
    }
  }
}
public struct FolderClaim: Equatable, Sendable {
  public let actor: String, folder: WorldFolder, place: FolderPlace, script: String,
    foot: WorldPoint
  public init(
    actor: String, folder: WorldFolder, place: FolderPlace, script: String, foot: WorldPoint
  ) {
    self.actor = actor
    self.folder = folder
    self.place = place
    self.script = script
    self.foot = foot
  }
}
/// Main-thread-owned reservation state. The same physical top/left/right slot
/// is shared by perch, beside and nap scripts.
public struct FolderReservations: Sendable {
  public private(set) var claims: [String: FolderClaim] = [:]
  public init() {}
  public mutating func reserve(_ claim: FolderClaim) -> Bool {
    guard claims[claim.actor] == nil,
      !claims.values.contains(where: { $0.folder.id == claim.folder.id && $0.place == claim.place })
    else { return false }
    claims[claim.actor] = claim
    return true
  }
  @discardableResult public mutating func release(actor: String) -> FolderClaim? {
    claims.removeValue(forKey: actor)
  }
  /// A missing, obscured, deleted, moved, or resized folder invalidates a claim.
  public mutating func reconcile(_ snapshot: WorldSnapshot) -> [FolderClaim] {
    let invalid = claims.values.filter { c in
      !snapshot.folders.contains(where: { $0.id == c.folder.id && $0.bounds == c.folder.bounds })
    }
    for claim in invalid { claims.removeValue(forKey: claim.actor) }
    return invalid
  }
}

/// Weighted/freshness object picker; timing remains an explicit configuration.
public struct FolderDirector: Sendable {
  public let interval: Double
  private var nextCheck: Double, lastStarted: [String: Double] = [:], state: UInt64
  public init(interval: Double = 90, seed: UInt64 = 42, now: Double = 0) {
    self.interval = interval
    nextCheck = now + interval
    state = seed == 0 ? 1 : seed
  }
  private mutating func random() -> Double {
    state ^= state << 13
    state ^= state >> 7
    state ^= state << 17
    return Double(state >> 11) / Double(UInt64(1) << 53)
  }
  public mutating func select(
    now: Double, scripts: [ScriptDefinition], actors: [MindActor], eligible: Set<String>,
    snapshot: WorldSnapshot, reservations: FolderReservations,
    onExcluded: ((String) -> Void)? = nil, isReachable: ((FolderClaim) -> Bool)? = nil,
    bypassInterval: Bool = false
  ) -> FolderClaim? {
    guard (bypassInterval || now >= nextCheck), interval > 0, snapshot.foldersAuthorized else { return nil }
    nextCheck = now + interval
    var best: FolderClaim?
    var bestScore = -Double.infinity
    for script in scripts where script.kind == .object && !script.unavailableInN4 {
      let places: [FolderPlace]
      switch script.id {
      case "folder_perch": places = [.top]
      case "folder_beside": places = [.left, .right]
      case "folder_nap": places = [.top, .left, .right]
      default: continue
      }
      for actor in actors {
        func rejectAll(_ reason: String) {
          guard let onExcluded else { return }
          for folder in snapshot.folders {
            for place in places + [.below] {
              let facing: Facing = place == .left ? .right : (place == .right ? .left : actor.facing)
              let purpose = script.id == "folder_nap" ? "sleep" : "rest"
              let footprint = actor.folderFootprints["\(purpose).\(facing.rawValue)"]
                ?? actor.footprint ?? WorldRect(minX: -actor.bodyLength / 2, minY: 0,
                  maxX: actor.bodyLength / 2, maxY: actor.bodyLength)
              var point = FolderGeometry.foot(folder: folder.bounds, place: place, footprint: footprint)
              if place == .below, let transit = actor.movementBounds { point.y = min(point.y, transit.maxY) }
              onExcluded("folder excluded actor=\(actor.id) script=\(script.id) folder=\(folder.id) place=\(place.rawValue) foot=(\(point.x),\(point.y)) reason=\(reason)")
            }
          }
        }
        guard eligible.contains(actor.id) else { rejectAll("actor_busy"); continue }
        guard reservations.claims[actor.id] == nil else { rejectAll("actor_reserved"); continue }
        guard let cast = script.cast.values.first, Set(cast.needs).isSubset(of: actor.capabilities),
          Set(cast.tags).isSubset(of: actor.tags)
        else { rejectAll("missing_capability"); continue }
        guard let need = NeedScoring.factor(script: script, needs: actor.needs) else { rejectAll("need_below_threshold"); continue }
        let key = script.id + "/" + actor.id
        let last = lastStarted[key]
        if let last, now - last < script.score.cooldownMin * 60 { rejectAll("cooldown"); continue }
        let freshness =
          last.map { 1 + max(0, now - $0) / 600 * script.score.novelty } ?? 10
          * script.score.novelty
        for folder in snapshot.folders {
          var feasible: [(FolderPlace, WorldPoint, WorldRect)] = []
          var normalFits = false
          for place in [FolderPlace.top, .left, .right, .below] {
            let facing: Facing = place == .left ? .right : (place == .right ? .left : actor.facing)
            let purpose = script.id == "folder_nap" ? "sleep" : "rest"
            let footprint =
              actor.folderFootprints["\(purpose).\(facing.rawValue)"] ?? actor.footprint
              ?? WorldRect(
                minX: -actor.bodyLength / 2, minY: 0, maxX: actor.bodyLength / 2,
                maxY: actor.bodyLength)
            var point = FolderGeometry.foot(
              folder: folder.bounds, place: place, footprint: footprint)
            if place == .below, let transit = actor.movementBounds {
              // Lower the pose beneath the label if needed for a safe walk-in;
              // do not shift horizontally, so the body stays centered.
              point.y = min(point.y, transit.maxY)
            }
            let extent = footprint.offsetBy(x: point.x, y: point.y)
            let occupied = reservations.claims.values.contains(where: {
              $0.folder.id == folder.id && $0.place == place
            })
            let fits = !occupied && snapshot.available.contains(point)
              && snapshot.available.contains(WorldPoint(x: extent.minX, y: extent.minY))
              && snapshot.available.contains(WorldPoint(x: extent.maxX, y: extent.maxY))
            if !fits {
              onExcluded?("folder excluded actor=\(actor.id) script=\(script.id) folder=\(folder.id) place=\(place.rawValue) foot=(\(point.x),\(point.y)) reason=\(occupied ? "occupied" : "pose_outside_available")")
              continue
            }
            if place != .below { normalFits = true }
            feasible.append((place, point, footprint))
          }
          for (place, point, footprint) in feasible {
            guard places.contains(place) || (place == .below && !normalFits) else {
              if place == .below {
                onExcluded?("folder excluded actor=\(actor.id) script=\(script.id) folder=\(folder.id) place=below foot=(\(point.x),\(point.y)) reason=normal_place_available")
              }
              continue
            }
            let bounds = actor.movementBounds ?? snapshot.available
            let distance =
              hypot(point.x - actor.foot.x, point.y - actor.foot.y) / max(1, actor.bodyLength)
            let landing = LandingPicker.score(
              point, bounds: bounds, bodyLength: actor.bodyLength,
              others: actors.filter { $0.id != actor.id },
              frontWindow: snapshot.frontWindow?.bounds, footprint: footprint)
            let score =
              script.score.weight * freshness / (1 + distance * script.score.distance)
              * need * (0.9 + random() * 0.2) + landing
            if score > bestScore {
              let claim = FolderClaim(
                actor: actor.id, folder: folder, place: place, script: script.id, foot: point)
              if let isReachable, !isReachable(claim) { continue }
              bestScore = score
              best = claim
            } else {
              onExcluded?("folder excluded actor=\(actor.id) script=\(script.id) folder=\(folder.id) place=\(place.rawValue) foot=(\(point.x),\(point.y)) reason=lower_score score=\(score)")
            }
          }
        }
      }
    }
    return best
  }
  public mutating func committed(_ claim: FolderClaim, at now: Double) {
    lastStarted[claim.script + "/" + claim.actor] = now
  }
}
