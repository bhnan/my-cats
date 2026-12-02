import Foundation

public enum PawReview {
  /// Each group defines one inclusive active interval; groups may not overlap.
  public static func interpolate(_ points: [PawKeyframe]) throws -> [[PackFramePoint]] {
    let keyed = Dictionary(grouping: points, by: { $0.group ?? 0 })
    let ordered = keyed.values.map { $0.sorted { $0.frame < $1.frame } }
      .sorted { ($0.first?.frame ?? 0) < ($1.first?.frame ?? 0) }
    var previousEnd = -1
    var groups: [[PackFramePoint]] = []
    for keys in ordered {
      guard let first = keys.first, let last = keys.last else { continue }
      guard first.frame > previousEnd, Set(keys.map(\.frame)).count == keys.count else {
        throw PackValidationError("pawPoints.group", "keyframes or active ranges overlap")
      }
      var result = [PackFramePoint(frame: first.frame, point: first.point)]
      for (a, b) in zip(keys, keys.dropFirst()) {
        let distance = b.frame - a.frame
        if distance > 1 {
          for frame in (a.frame + 1)..<b.frame {
            let t = Double(frame - a.frame) / Double(distance)
            result.append(
              PackFramePoint(
                frame: frame,
                point: PackPoint(
                  x: a.point.x + (b.point.x - a.point.x) * t,
                  y: a.point.y + (b.point.y - a.point.y) * t)))
          }
        }
        result.append(PackFramePoint(frame: b.frame, point: b.point))
      }
      groups.append(result)
      previousEnd = last.frame
    }
    return groups
  }
  public static func needsReview(id: String, direction: String) -> Bool {
    ["swat", "jump_catch", "pounce"].contains(id) || ["up", "catch", "ground"].contains(direction)
  }
}
