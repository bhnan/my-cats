import Foundation
import Testing

@testable import PetPackKit

private func frame(_ left: Int, color: UInt8 = 100) -> MotionFrame {
  let w = 20
  let h = 20
  var alpha = [UInt8](repeating: 0, count: w * h)
  var rgb = [UInt8](repeating: 0, count: w * h * 3)
  for y in 5..<15 {
    for x in left..<(left + 8) {
      alpha[y * w + x] = 255
      for c in 0..<3 { rgb[(y * w + x) * 3 + c] = color }
    }
  }
  return MotionFrame(mask: AlphaMask(width: w, height: h, alpha: alpha), rgb: rgb)
}
@Test func trimKeepsStaticMarginAndBacksUpForFit() {
  let frames =
    Array(repeating: frame(1), count: 12) + [frame(2), frame(3), frame(4)]
    + Array(repeating: frame(5), count: 12)
  let free = TransitionTrim.choose(
    frames: frames, firstOverlap: { _ in 1 }, lastOverlap: { _ in 1 })
  #expect(free.range.lowerBound > 0)
  #expect(free.range.upperBound < frames.count)
  let constrained = TransitionTrim.choose(
    frames: frames, firstOverlap: { $0 <= 3 ? 0.95 : 0.8 }, lastOverlap: { $0 >= 23 ? 0.95 : 0.8 })
  #expect(constrained.range.lowerBound <= 3)
  #expect(constrained.range.upperBound >= 24)
}
@Test func noTrimWhenOriginalBoundaryCannotReachRequiredOverlap() {
  let frames =
    Array(repeating: frame(1), count: 12) + [frame(2), frame(3), frame(4)]
    + Array(repeating: frame(5), count: 12)
  let trim = TransitionTrim.choose(
    frames: frames, firstOverlap: { _ in 0.90 }, lastOverlap: { _ in 1 })
  #expect(trim.range == 0..<frames.count)
}
@Test func trimUsesColorForFixedSilhouetteAndKeepsNoMotionClips() {
  let frames =
    Array(repeating: frame(1, color: 60), count: 12) + [frame(1, color: 120), frame(1, color: 180)]
    + Array(repeating: frame(1, color: 60), count: 12)
  let trim = TransitionTrim.choose(
    frames: frames, firstOverlap: { _ in 1 }, lastOverlap: { _ in 1 })
  #expect(trim.usedColorFallback)
  #expect(trim.range.count > 2 && trim.range.count < frames.count)
  let still = TransitionTrim.choose(
    frames: Array(repeating: frame(1), count: 10), firstOverlap: { _ in 1 }, lastOverlap: { _ in 1 }
  )
  #expect(still.range == 0..<10)
}
@Test func rateIsBoundedToOneAndTwo() {
  #expect(TransitionTrim.playbackRate(frameCount: 48, targetSeconds: 4) == 1)
  #expect(TransitionTrim.playbackRate(frameCount: 72, targetSeconds: 2) == 1.5)
  #expect(TransitionTrim.playbackRate(frameCount: 144, targetSeconds: 2) == 2)
}
@Test func automaticRatesExcludeLoopsAndGaitsButAllowOverrides() {
  #expect(TransitionTrim.automaticPlaybackRate(kind: .once, frameCount: 96, targetSeconds: 2) == 2)
  #expect(TransitionTrim.automaticPlaybackRate(kind: .strike, frameCount: 96, targetSeconds: 2) == 2)
  #expect(TransitionTrim.automaticPlaybackRate(kind: .loop, frameCount: 96, targetSeconds: 2) == 1)
  #expect(TransitionTrim.automaticPlaybackRate(kind: .gait, frameCount: 96, targetSeconds: 2) == 1)
}
@Test func gripUsesNeckContourAndForegroundCentroid() throws {
  var alpha = [UInt8](repeating: 0, count: 100)
  for y in 2...8 { for x in 2...8 { alpha[y * 10 + x] = 255 } }
  // One additional tail pixel changes the centroid rather than the box center.
  alpha[9 * 10 + 1] = 255
  let mask = AlphaMask(width: 10, height: 10, alpha: alpha)
  let dangle = try GripPoint.find(mask, pose: .dangle, sittingHeight: 10)
  #expect(dangle.x == 6.5)
  #expect(abs(dangle.y - 2.8) < 0.00001)
  let held = try GripPoint.find(mask, pose: .held, sittingHeight: 10)
  #expect(abs(held.x - 5.42) < 0.00001)
  #expect(abs(held.y - 5.58) < 0.00001)
}

@Test func lowMotionGaitFallsBackToColorWithoutInventingStaticBoundaries() {
  let frames = (0..<40).map { frame(1, color: UInt8(40 + ($0 % 2) * 8)) }
  let ranges = MotionAnalysis.gaitRange(frames)
  #expect(ranges.colorThreshold == 0.002)
  #expect(ranges.moving == 0..<40)
  #expect(ranges.stable == 6..<34)
  let short = MotionAnalysis.gaitRange(Array(frames.prefix(20)))
  #expect(short.moving == 0..<20)
  #expect(short.stable == short.moving)
}

@Test func fittingChecksExactCenteredSeventyPercentTransform() throws {
  let width = 100
  var source = [UInt8](repeating: 0, count: width * width)
  for y in 19..<82 {
    for x in 17..<84 where !(x > 45 && x < 52 && y > 30 && y < 40) { source[y * width + x] = 255 }
  }
  var target = [UInt8](repeating: 0, count: width * width)
  for y in 0..<width {
    for x in 0..<width {
      let sx = Int(floor((Double(x) + 0.5 - 50) / 0.7 + 50))
      let sy = Int(floor((Double(y) + 0.5 - 50) / 0.7 + 50))
      if sx >= 0 && sx < width && sy >= 0 && sy < width {
        target[y * width + x] = source[sy * width + sx]
      }
    }
  }
  let reference = AlphaMask(width: width, height: width, alpha: source)
  let observed = AlphaMask(width: width, height: width, alpha: target)
  let result = try #require(MaskFitting.fit(reference: reference, observed: observed))
  #expect(result.iou == 1)
  #expect(abs(result.scale - 0.7) < 0.00001)
}

@Test func twelveStableFramesCanUseExclusiveEndAsSeam() {
  let frames = Array(repeating: frame(1), count: 24)
  let loop = MotionAnalysis.findLoop(frames, search: 6..<18)
  #expect(loop?.range == 6..<18)
  #expect(loop?.iou == 1)
}

@Test func oneShortSilhouetteSpikeDoesNotEraseLongFaceMotion() {
  let frames = (0..<80).map { i in
    frame(i == 15 ? 2 : 1, color: (i >= 20 && i < 65 && i % 2 == 0) ? 160 : 60)
  }
  let trim = TransitionTrim.choose(
    frames: frames, firstOverlap: { _ in 1 }, lastOverlap: { _ in 1 })
  #expect(trim.usedColorFallback)
  #expect(trim.range.count > 30)
}

@Test func leapFootIsMidpointOfLowestForegroundRow() throws {
  var alpha = [UInt8](repeating: 0, count: 100)
  for y in 1...5 { for x in 1...8 { alpha[y * 10 + x] = 255 } }
  for x in 6...8 { alpha[6 * 10 + x] = 255 }
  let mask = AlphaMask(width: 10, height: 10, alpha: alpha)
  let foot = try Alignment.lowestRowMidpoint(mask)
  #expect(foot.x == 7.5)
  #expect(foot.y == 7)
  #expect(foot.x != (try Alignment.foot(mask)).x)
}

@Test func shortSourceAlsoUsesTwelveFrameMaskSpanRule() {
  let frames = (0..<20).map { i in
    frame(i == 5 ? 2 : 1, color: (i >= 4 && i < 16 && i % 2 == 0) ? 160 : 60)
  }
  let result = TransitionTrim.choose(
    frames: frames, firstOverlap: { _ in 1 }, lastOverlap: { _ in 1 })
  #expect(result.usedColorFallback)
  #expect(result.range.count > 8)
}
