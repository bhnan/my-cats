import Foundation

/// An already downsampled frame, with RGB bytes and an 8-bit alpha mask.
public struct MotionFrame: Sendable {
  public let mask: AlphaMask
  public let rgb: [UInt8]

  public init(mask: AlphaMask, rgb: [UInt8]) {
    precondition(rgb.count == mask.width * mask.height * 3)
    self.mask = mask
    self.rgb = rgb
  }
}

public enum MotionAnalysis {
  public struct Loop: Equatable, Sendable {
    public let range: Range<Int>
    public let iou: Double
    public let meanRGBDifference: Double
  }

  /// The foreground threshold is alpha >= 0.5, for comparison with Appendix A.
  public static func iou(_ a: AlphaMask, _ b: AlphaMask) -> Double {
    precondition(a.width == b.width && a.height == b.height)
    var intersection = 0
    var union = 0
    for i in a.alpha.indices {
      let x = a.alpha[i] >= 128
      let y = b.alpha[i] >= 128
      if x || y { union += 1 }
      if x && y { intersection += 1 }
    }
    return union == 0 ? 1 : Double(intersection) / Double(union)
  }

  public static func quantities(_ frames: [MotionFrame]) -> (raw: [Double], smooth: [Double]) {
    guard !frames.isEmpty else { return ([], []) }
    guard frames.count > 1 else { return ([0], [0]) }
    var raw = [Double](repeating: 0, count: frames.count)
    for i in 1..<frames.count { raw[i] = 1 - iou(frames[i].mask, frames[i - 1].mask) }
    raw[0] = raw[1]
    let smooth = raw.indices.map { i in
      (raw[max(0, i - 1)] + raw[i] + raw[min(raw.count - 1, i + 1)]) / 3
    }
    return (raw, smooth)
  }

  /// Mean per-channel RGB change, normalized to 0...1, over the union of the foreground masks.
  public static func colorQuantities(_ frames: [MotionFrame]) -> (raw: [Double], smooth: [Double]) {
    guard !frames.isEmpty else { return ([], []) }
    guard frames.count > 1 else { return ([0], [0]) }
    var raw = [Double](repeating: 0, count: frames.count)
    for i in 1..<frames.count {
      let a = frames[i - 1]
      let b = frames[i]
      var sum: UInt64 = 0
      var channels = 0
      for p in a.mask.alpha.indices where a.mask.alpha[p] >= 128 || b.mask.alpha[p] >= 128 {
        for c in 0..<3 { sum += UInt64(abs(Int(a.rgb[3 * p + c]) - Int(b.rgb[3 * p + c]))) }
        channels += 3
      }
      raw[i] = channels == 0 ? 0 : Double(sum) / Double(channels) / 255
    }
    raw[0] = raw[1]
    let smooth = raw.indices.map { i in
      (raw[max(0, i - 1)] + raw[i] + raw[min(raw.count - 1, i + 1)]) / 3
    }
    return (raw, smooth)
  }
  /// Frame indices left after trimming continuous stationary runs at each end.
  public static func movingRange(_ frames: [MotionFrame]) -> Range<Int> {
    let smooth = quantities(frames).smooth
    var first = 0
    var end = smooth.count
    while first < end && smooth[first] < 0.02 { first += 1 }
    while end > first && smooth[end - 1] < 0.02 { end -= 1 }
    return first..<end
  }

  public struct GaitRange: Equatable, Sendable {
    public let moving: Range<Int>
    public let stable: Range<Int>
    public let colorThreshold: Double?
  }
  public static func gaitRange(_ frames: [MotionFrame], threshold: Double = 0.002) -> GaitRange {
    var moving = movingRange(frames)
    var used: Double?
    if moving.count < 24 {
      used = threshold
      let color = colorQuantities(frames).smooth
      var first = 0
      var end = color.count
      while first < end && color[first] < threshold { first += 1 }
      while end > first && color[end - 1] < threshold { end -= 1 }
      moving = first == end || (first == 0 && end == color.count) ? 0..<color.count : first..<end
    }
    let stable = moving.count >= 24 ? (moving.lowerBound + 6)..<(moving.upperBound - 6) : moving
    return GaitRange(moving: moving, stable: stable, colorThreshold: used)
  }

  private static func meanDifference(_ a: MotionFrame, _ b: MotionFrame) -> Double {
    var sum: UInt64 = 0
    var pixels = 0
    for i in a.mask.alpha.indices where a.mask.alpha[i] >= 128 || b.mask.alpha[i] >= 128 {
      pixels += 1
      for channel in 0..<3 {
        sum += UInt64(abs(Int(a.rgb[i * 3 + channel]) - Int(b.rgb[i * 3 + channel])))
      }
    }
    return pixels == 0 ? 0 : Double(sum) / Double(pixels * 3)
  }

  public static func compare(_ frames: [MotionFrame], start: Int, end: Int) throws -> Loop {
    guard start >= 0, end > start, end < frames.count else {
      throw PackValidationError("loopRange", "seam indices out of bounds")
    }
    return Loop(
      range: start..<end, iou: iou(frames[start].mask, frames[end].mask),
      meanRGBDifference: meanDifference(frames[start], frames[end]))
  }

  /// Finds [i,j), comparing i with the seam frame j; ties within 0.002 of
  /// the best IoU are broken by RGB difference over the union foreground.
  public static func findLoop(_ frames: [MotionFrame], search: Range<Int>) -> Loop? {
    guard search.lowerBound >= 0, search.upperBound <= frames.count else { return nil }
    // A 24-frame movement leaves exactly 12 stable frames after the two
    // six-frame margins. The seam frame at the half-open upper bound is still
    // in the movement; it can be compared without including it in playback.
    if search.count == 12 && search.upperBound < frames.count {
      return try? compare(frames, start: search.lowerBound, end: search.upperBound)
    }
    guard search.count >= 13 else { return nil }
    var candidates: [(Int, Int, Double)] = []
    var maximum = -Double.infinity
    for i in search.lowerBound..<search.upperBound {
      let earliest = i + 12
      let latest = min(i + 72, search.upperBound - 1)
      guard earliest <= latest else { continue }
      for j in earliest...latest {
        let score = iou(frames[i].mask, frames[j].mask)
        candidates.append((i, j, score))
        maximum = max(maximum, score)
      }
    }
    var best: Loop?
    for (i, j, score) in candidates where maximum - score < 0.002 {
      let difference = meanDifference(frames[i], frames[j])
      if best == nil || difference < best!.meanRGBDifference {
        best = Loop(range: i..<j, iou: score, meanRGBDifference: difference)
      }
    }
    return best
  }
  public struct LongCandidate: Sendable {
    public let candidate: Loop?
    public let eligible: Bool
  }
  /// After choosing a gait seam, compare near-double-length seams. Eligible
  /// candidates lose no more than 0.01 IoU and improve the RGB seam error.
  public static func findFullCycle(_ frames: [MotionFrame], search: Range<Int>, short: Loop)
    -> LongCandidate
  {
    let length = short.range.count
    let minimum = max(12, 2 * length - 2)
    let maximum = min(72, 2 * length + 2)
    guard search.lowerBound >= 0, search.upperBound <= frames.count, minimum <= maximum else {
      return LongCandidate(candidate: nil, eligible: false)
    }
    var all: [Loop] = []
    var eligible: [Loop] = []
    for i in search.lowerBound..<search.upperBound {
      let lo = i + minimum
      let hi = min(i + maximum, search.upperBound - 1)
      guard lo <= hi else { continue }
      for j in lo...hi {
        let overlap = iou(frames[i].mask, frames[j].mask)
        let candidate = Loop(
          range: i..<j, iou: overlap, meanRGBDifference: meanDifference(frames[i], frames[j]))
        all.append(candidate)
        if overlap >= short.iou - 0.01 && candidate.meanRGBDifference < short.meanRGBDifference {
          eligible.append(candidate)
        }
      }
    }
    func best(_ candidates: [Loop]) -> Loop? {
      guard let maxIoU = candidates.map(\.iou).max() else { return nil }
      return candidates.filter { maxIoU - $0.iou < 0.002 }.min {
        $0.meanRGBDifference < $1.meanRGBDifference
      }
    }
    if let chosen = best(eligible) { return LongCandidate(candidate: chosen, eligible: true) }
    return LongCandidate(candidate: best(all), eligible: false)
  }

}
