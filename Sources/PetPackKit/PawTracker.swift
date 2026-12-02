import Foundation

public enum PawTracker {
  /// The largest 8-connected XOR region compared with the first clip frame is the moving
  /// part; the furthest positive projection along the ability direction from
  /// the first-frame centroid is the candidate paw. Frames qualify when that
  /// point lies >8% body length outside the pose.
  public static func track(
    initial: AlphaMask, pose: AlphaMask, frames: [AlphaMask], bodyLength: Double, direction: String
  ) throws -> PackStrike? {
    guard bodyLength > 0, !frames.isEmpty else {
      throw PackValidationError("strike", "invalid body length or no frames")
    }
    guard initial.width == pose.width, initial.height == pose.height,
      frames.allSatisfy({ $0.width == pose.width && $0.height == pose.height })
    else { throw PackValidationError("strike.frames", "mask size mismatch") }
    let width = pose.width
    let height = pose.height
    let count = width * height
    let vector: (Double, Double)
    switch direction {
    case "forward": vector = (1, 0)
    case "ground": vector = (1, 0.5)
    case "up", "catch": vector = (0, -1)
    default: throw PackValidationError("strike.direction", "expected forward, ground, up or catch")
    }
    var sumX = 0.0
    var sumY = 0.0
    var n = 0
    for i in initial.alpha.indices where initial.alpha[i] >= 128 {
      sumX += Double(i % width) + 0.5
      sumY += Double(i / width) + 0.5
      n += 1
    }
    guard n > 0 else { throw PackValidationError("strike.reference", "empty pose") }
    let cx = sumX / Double(n)
    let cy = sumY / Double(n)
    let threshold = bodyLength * 0.08
    let radius = Int(ceil(threshold))
    var found: [PackFramePoint] = []
    for (frameIndex, frame) in frames.enumerated() {
      var visited = [Bool](repeating: false, count: count)
      var biggest: [Int] = []
      for i in 0..<count where !visited[i] && (initial.alpha[i] >= 128) != (frame.alpha[i] >= 128) {
        var component = [i]
        visited[i] = true
        var cursor = 0
        while cursor < component.count {
          let p = component[cursor]
          cursor += 1
          let x = p % width
          let y = p / width
          for dy in -1...1 {
            for dx in -1...1 where dx != 0 || dy != 0 {
              let xx = x + dx
              let yy = y + dy
              guard xx >= 0 && xx < width && yy >= 0 && yy < height else { continue }
              let q = yy * width + xx
              if !visited[q] && (initial.alpha[q] >= 128) != (frame.alpha[q] >= 128) {
                visited[q] = true
                component.append(q)
              }
            }
          }
        }
        if component.count > biggest.count { biggest = component }
      }
      func projection(_ p: Int) -> Double {
        (Double(p % width) + 0.5 - cx) * vector.0 + (Double(p / width) + 0.5 - cy) * vector.1
      }
      guard
        let p = biggest.filter({ projection($0) >= 0 }).max(by: { projection($0) < projection($1) })
      else { continue }
      let x = p % width
      let y = p / width
      var near = false
      for dy in -radius...radius {
        for dx in -radius...radius where Double(dx * dx + dy * dy) <= threshold * threshold {
          let xx = x + dx
          let yy = y + dy
          if xx >= 0 && xx < width && yy >= 0 && yy < height && pose.alpha[yy * width + xx] >= 128 {
            near = true
            break
          }
        }
        if near { break }
      }
      if !near {
        found.append(
          PackFramePoint(
            frame: frameIndex, point: PackPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)))
      }
    }
    guard !found.isEmpty else { return nil }
    var ranges: [PackFrameRange] = []
    var start = found[0].frame
    var last = start
    for point in found.dropFirst() {
      if point.frame != last + 1 {
        ranges.append(PackFrameRange(start: start, end: last + 1))
        start = point.frame
      }
      last = point.frame
    }
    ranges.append(PackFrameRange(start: start, end: last + 1))
    return PackStrike(activeRanges: ranges, pawPoints: found, direction: direction)
  }
}
