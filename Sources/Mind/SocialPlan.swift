import Core
import Foundation
import PetPackKit

/// One snapshot of all placement decisions for a social run.
@MainActor public struct SocialPlan {
  public let cast: [String: String], start: [String: WorldPoint], meeting: [String: WorldPoint]
  public let pairLayout: PairLayout?, pairClip: PairClip?
  public let entryByActor: [String: PairPlacement]
  public let greetingDistance: Double
  public let cursor: WorldPoint?
  public let foodPoints: [String: WorldPoint]

  private static func allSteps(_ steps: [ScriptStep]) -> [ScriptStep] {
    steps.flatMap { [$0] + allSteps($0.steps ?? []) }
  }
  public static func capability(_ script: ScriptDefinition) -> String? {
    let all = allSteps(script.steps)
    if let joint = all.first(where: { $0.kind == .joint })?.value {
      return joint == "joint.cuddle" ? "joint.cuddle.in" : joint
    }
    if all.contains(where: { $0.kind == .goto && ($0.value ?? "").hasPrefix("sleepNext:") }) {
      return "joint.cuddle.in"
    }
    return nil
  }
  public static func make(
    script: ScriptDefinition, cast: [String: String], cats: [any SocialCharacterView],
    pair: PairPackage?,
    bounds: WorldRect, cursor: WorldPoint? = nil, foodPoints: [String: WorldPoint] = [:]
  ) -> SocialPlan? {
    let selected = cast.compactMapValues { id in cats.first(where: { $0.socialID == id }) }
    guard selected.count == 2 else { return nil }
    let start = selected.mapValues { $0.socialFoot }
    let ordered = cast.keys.sorted()
    let a = selected[ordered[0]]!
    let b = selected[ordered[1]]!
    let midpoint = WorldPoint(
      x: (a.socialFoot.x + b.socialFoot.x) / 2, y: (a.socialFoot.y + b.socialFoot.y) / 2)
    let all = allSteps(script.steps)
    let distances = all.filter { $0.kind == .goto && ($0.value ?? "").hasPrefix("greeting:") }
      .compactMap(\.distanceBodies)
    guard distances.isEmpty || (distances.count == 2 && abs(distances[0] - distances[1]) < 1e-9)
    else { return nil }
    let distance =
      (distances.first ?? 1)
      * (a.socialBodyLength * a.socialScale + b.socialBodyLength * b.socialScale)
      / 2
    let aLeft = a.socialFoot.x <= b.socialFoot.x
    let left = aLeft ? a : b
    let right = aLeft ? b : a
    let minCenter = max(
      left.socialBounds.minX + distance / 2, right.socialBounds.minX - distance / 2)
    let maxCenter = min(
      left.socialBounds.maxX + distance / 2, right.socialBounds.maxX - distance / 2)
    let minY = max(left.socialBounds.minY, right.socialBounds.minY)
    let maxY = min(left.socialBounds.maxY, right.socialBounds.maxY)
    guard minCenter <= maxCenter, minY <= maxY else { return nil }
    let x = min(max(midpoint.x, minCenter), maxCenter)
    let y = min(max(midpoint.y, minY), maxY)
    let positions = [
      left.socialID: WorldPoint(x: x - distance / 2, y: y),
      right.socialID: WorldPoint(x: x + distance / 2, y: y),
    ]
    let meeting = selected.mapValues { positions[$0.socialID]! }
    var layout: PairLayout?
    var pairClip: PairClip?
    var entries: [String: PairPlacement] = [:]
    if let capability = capability(script), let pair, Set(pair.characters) == Set(cast.values),
      let clip = pair.clips.first(where: { $0.capabilities.contains(capability) }),
      let placements = clip.first, placements.count == 2,
      let scale = PairLayout.sharedScale(
        clip.scales,
        displayScales: Dictionary(uniqueKeysWithValues: cats.map { ($0.socialID, $0.socialScale) }))
    {
      let byID = Dictionary(uniqueKeysWithValues: placements.map { ($0.character, $0) })
      guard let pa = byID[a.socialID], let pb = byID[b.socialID] else { return nil }
      var mirrored = (pa.foot.x < pb.foot.x) != (a.socialFoot.x < b.socialFoot.x)
      let preserveSleeper = all.contains {
        $0.kind == .goto && ($0.value ?? "").hasPrefix("sleepNext:")
      }
      if preserveSleeper,
        let slot = cast.first(where: { script.when.actors?[$0.key]?.contains("sleep") == true }),
        let sleeper = selected[slot.key], let placement = byID[sleeper.socialID]
      {
        switch placement.facing {
        case .left: mirrored = sleeper.socialFacing == .right
        case .right: mirrored = sleeper.socialFacing == .left
        case .front: break
        }
        layout = PairLayout(
          canvas: pair.canvas, scale: scale, anchoredAt: sleeper.socialFoot, anchor: placement.foot,
          bounds: bounds, mirrored: mirrored)
      } else {
        layout = PairLayout(
          canvas: pair.canvas, scale: scale, midpoint: midpoint, placements: placements,
          bounds: bounds, mirrored: mirrored)
      }
      if let computed = layout {
        let fits = [a, b].allSatisfy { cat in
          guard let placement = byID[cat.socialID] else { return false }
          return cat.socialBounds.contains(computed.position(of: placement.foot))
        }
        if fits {
          pairClip = clip
          entries = byID
        } else {
          layout = nil
        }
      }
      if layout == nil && !all.contains(where: { $0.kind == .joint && $0.skipIfPairMissing }) {
        return nil
      }
    } else if all.contains(where: { $0.kind == .joint && !$0.skipIfPairMissing }) {
      return nil
    }
    return SocialPlan(
      cast: cast, start: start, meeting: meeting, pairLayout: layout, pairClip: pairClip,
      entryByActor: entries, greetingDistance: distance, cursor: cursor, foodPoints: foodPoints)
  }
  /// Estimates each actor's first approach using the same Body route and pose graph.
  public func arrivalEstimates(script: ScriptDefinition, cats: [any SocialCharacterView])
    -> [String:
    Double]?
  {
    let moves = Self.allSteps(script.steps).filter { $0.kind == .goto }
    var result = Dictionary(uniqueKeysWithValues: cast.values.map { ($0, 0.0) })
    for (slot, id) in cast {
      guard let cat = cats.first(where: { $0.socialID == id }) else { return nil }
      guard let step = moves.first(where: { $0.actor == slot }) else { continue }
      let point: WorldPoint?
      if let explicit = step.point {
        point = explicit
      } else {
        let parts = (step.value ?? "").split(separator: ":").map(String.init)
        point =
          (parts.count == 2 || step.value == "cursor" || step.value == "treat")
          ? target(parts[0], slot: slot, cats: cats) : nil
      }
      guard let point, let estimate = try? cat.estimatedArrivalSeconds(to: point) else {
        return nil
      }
      result[id] = estimate
    }
    return result
  }
  public func isAtEntry(cats: [any SocialCharacterView], tolerance: Double = 3) -> Bool {
    guard let layout = pairLayout, entryByActor.count == 2 else { return false }
    for (id, entry) in entryByActor {
      guard let cat = cats.first(where: { $0.socialID == id }),
        cat.socialPose == entry.pose
      else { return false }
      let position = layout.position(of: entry.foot)
      if hypot(position.x - cat.socialFoot.x, position.y - cat.socialFoot.y) > tolerance {
        return false
      }
      switch layout.facing(of: entry) {
      case .left: if cat.socialFacing != .left { return false }
      case .right: if cat.socialFacing != .right { return false }
      case .front: break
      }
    }
    return true
  }
  public func target(_ mode: String, slot: String, cats: [any SocialCharacterView]) -> WorldPoint? {
    guard let id = cast[slot], let cat = cats.first(where: { $0.socialID == id }) else {
      return nil
    }
    switch mode {
    case "cursor": return cursor
    case "treat": return foodPoints[id]
    case "greeting": return meeting[slot]
    case "away": return start[slot]
    case "chase":
      guard let otherID = cast.first(where: { $0.key != slot })?.value,
        let other = cats.first(where: { $0.socialID == otherID })
      else { return nil }
      let length =
        (cat.socialBodyLength * cat.socialScale + other.socialBodyLength * other.socialScale) / 2
      let x = other.socialFoot.x + (cat.socialFoot.x < other.socialFoot.x ? -length : length)
      let point = WorldPoint(
        x: min(cat.socialBounds.maxX, max(cat.socialBounds.minX, x)),
        y: min(cat.socialBounds.maxY, max(cat.socialBounds.minY, other.socialFoot.y)))
      return point
    case "jointStart", "sleepNext":
      if let layout = pairLayout, let entry = entryByActor[id] {
        return layout.position(of: entry.foot)
      }
      if mode == "sleepNext",
        let other = cast.first(where: { $0.key != slot }).flatMap({ start[$0.key] })
      {
        let points = [-greetingDistance, greetingDistance].map {
          WorldPoint(x: other.x + $0, y: other.y)
        }
        .filter { cat.socialBounds.contains($0) }
        return points.min { abs($0.x - cat.socialFoot.x) < abs($1.x - cat.socialFoot.x) }
      }
      return nil
    default: return nil
    }
  }
  public func direction(_ mode: String, slot: String, cats: [any SocialCharacterView]) -> Facing? {
    guard let id = cast[slot], let cat = cats.first(where: { $0.socialID == id }) else {
      return nil
    }
    if mode == "jointFacing", let layout = pairLayout, let entry = entryByActor[id] {
      switch layout.facing(of: entry) {
      case .left: return .left
      case .right: return .right
      case .front: return cat.socialFacing
      }
    }
    if mode == "actor" || mode == "jointFacing",
      let other = cast.first(where: { $0.key != slot }).flatMap({ target in
        cats.first(where: { $0.socialID == target.value })
      })
    {
      return other.socialFoot.x < cat.socialFoot.x ? .left : .right
    }
    return nil
  }
}
