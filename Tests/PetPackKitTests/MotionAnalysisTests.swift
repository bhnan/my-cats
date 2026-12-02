import Testing

@testable import PetPackKit

private func frame(x: Int, color: UInt8 = 120) -> MotionFrame {
  let w = 40
  let h = 20
  var alpha = [UInt8](repeating: 0, count: w * h)
  var rgb = [UInt8](repeating: 0, count: w * h * 3)
  for y in 5..<15 {
    for x0 in x..<(x + 5) {
      let i = y * w + x0
      alpha[i] = 255
      rgb[i * 3] = color
      rgb[i * 3 + 1] = color
      rgb[i * 3 + 2] = color
    }
  }
  return MotionFrame(mask: AlphaMask(width: w, height: h, alpha: alpha), rgb: rgb)
}

@Test func findsSyntheticSixteenFramePeriod() throws {
  let frames = (0..<65).map { frame(x: $0 % 16) }
  let loop = try #require(MotionAnalysis.findLoop(frames, search: 0..<frames.count))
  #expect(loop.range == 0..<16)
  #expect(loop.iou == 1)
}

@Test func trimsContinuousStationaryHeadAndTail() {
  let positions = [0, 0, 0, 0, 0, 1, 2, 3, 4, 5, 6, 7, 7, 7, 7, 7, 7]
  let frames = positions.map { frame(x: $0) }
  let (raw, smooth) = MotionAnalysis.quantities(frames)
  #expect(raw[0] == raw[1])
  #expect(smooth[0] == 0)
  let range = MotionAnalysis.movingRange(frames)
  #expect(range.lowerBound > 0)
  #expect(range.upperBound < frames.count)
  #expect(range.contains(8))
}

@Test func loopSearchRejectsTooFewFrames() {
  let frames = (0..<12).map { frame(x: $0) }
  #expect(MotionAnalysis.findLoop(frames, search: 0..<frames.count) == nil)
}

@Test func wholeGaitCyclePreferredOnlyWhenBothConditionsImprove() throws {
  let frames = (0..<45).map { i in frame(x: i % 12, color: (i / 12) % 2 == 0 ? 50 : 200) }
  let short = try MotionAnalysis.compare(frames, start: 0, end: 12)
  let result = MotionAnalysis.findFullCycle(frames, search: 0..<frames.count, short: short)
  let longer = try #require(result.candidate)
  #expect(result.eligible)
  #expect(longer.range.count >= 22 && longer.range.count <= 26)
  #expect(longer.iou >= short.iou - 0.01)
  #expect(longer.meanRGBDifference < short.meanRGBDifference)
}
@Test func equalRGBDoesNotPromoteLongCycle() throws {
  let frames = (0..<45).map { frame(x: $0 % 12, color: 100) }
  let short = try MotionAnalysis.compare(frames, start: 0, end: 12)
  let result = MotionAnalysis.findFullCycle(frames, search: 0..<frames.count, short: short)
  #expect(!result.eligible)
}
