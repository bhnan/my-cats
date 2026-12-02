import Foundation

/// Computes source-frame trimming for a once-only clip. Pose overlap is supplied
/// by the same fitting routine used by the compiler; ranges are half-open.
public enum TransitionTrim {
  public struct Result: Equatable, Sendable {
    public let range: Range<Int>
    public let usedColorFallback: Bool
  }
  public static func choose(
    frames: [MotionFrame], firstOverlap: (Int) -> Double, lastOverlap: (Int) -> Double
  ) -> Result {
    guard frames.count > 1 else { return Result(range: 0..<frames.count, usedColorFallback: false) }
    var motion = MotionAnalysis.quantities(frames).smooth
    var colorFallback = false
    let active = motion.indices.filter { motion[$0] >= 0.02 }
    // A single short silhouette spike can be codec noise while the face keeps
    // moving. Treat a sub-half-second mask span as nearly-static and inspect
    // foreground colour instead of cutting the rest of the action away.
    let almostStatic = active.isEmpty || (active.last! - active.first! + 1) < 12
    if almostStatic {
      colorFallback = true
      motion = MotionAnalysis.colorQuantities(frames).smooth
      if motion.allSatisfy({ $0 < 0.02 }) {
        return Result(range: 0..<frames.count, usedColorFallback: true)
      }
    }
    var first = 0
    var end = frames.count
    while first < end && motion[first] < 0.02 { first += 1 }
    while end > first && motion[end - 1] < 0.02 { end -= 1 }
    first = max(0, first - 1)
    end = min(frames.count, end + 1)
    while first > 0 && firstOverlap(first) < 0.93 { first -= 1 }
    while end < frames.count && lastOverlap(end - 1) < 0.93 { end += 1 }
    guard first < end else {
      return Result(range: 0..<frames.count, usedColorFallback: colorFallback)
    }
    // A boundary already below 0.93 cannot be repaired by untrimming. Do not
    // trim the other end either: that would output a trimmed clip below spec.
    if (first > 0 || end < frames.count)
      && (firstOverlap(first) < 0.93 || lastOverlap(end - 1) < 0.93)
    {
      return Result(range: 0..<frames.count, usedColorFallback: colorFallback)
    }
    return Result(range: first..<end, usedColorFallback: colorFallback)
  }
  public static func automaticPlaybackRate(
    kind: CharacterClip.Kind, frameCount: Int, targetSeconds: Double, fps: Double = 24
  ) -> Double {
    guard kind != .loop && kind != .gait else { return 1 }
    return playbackRate(frameCount: frameCount, targetSeconds: targetSeconds, fps: fps)
  }
  public static func playbackRate(frameCount: Int, targetSeconds: Double, fps: Double = 24)
    -> Double
  {
    guard frameCount > 0, targetSeconds > 0, fps > 0 else { return 1 }
    return min(2, max(1, Double(frameCount) / fps / targetSeconds))
  }
}
