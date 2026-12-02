import Testing

@testable import PetPackKit

@Test func tracksSeparatedStrikePeriodsWithoutInventingGapFrames() throws {
  let w = 64
  let h = 64
  var base = [UInt8](repeating: 0, count: w * h)
  for y in 20..<40 { for x in 20..<40 { base[y * w + x] = 255 } }
  var strike = base
  for y in 25..<30 { for x in 40..<53 { strike[y * w + x] = 255 } }
  let pose = AlphaMask(width: w, height: h, alpha: base)
  let extended = AlphaMask(width: w, height: h, alpha: strike)
  let track = try #require(
    try PawTracker.track(
      initial: pose, pose: pose, frames: [pose, extended, pose, extended], bodyLength: 20,
      direction: "forward"))
  #expect(
    track.activeRanges == [PackFrameRange(start: 1, end: 2), PackFrameRange(start: 3, end: 4)])
  #expect(track.pawPoints.map(\.frame) == [1, 3])
  #expect(track.pawPoints.allSatisfy { $0.point.x > 50 })
}

@Test func forwardProjectionRejectsFarTailBehindBody() throws {
  let w = 64
  let h = 64
  var base = [UInt8](repeating: 0, count: w * h)
  for y in 20..<40 { for x in 20..<40 { base[y * w + x] = 255 } }
  var changed = base
  // One connected changed region extends both behind and ahead.
  for x in 5..<58 { changed[18 * w + x] = 255 }
  let pose = AlphaMask(width: w, height: h, alpha: base)
  let motion = AlphaMask(width: w, height: h, alpha: changed)
  let track = try #require(
    try PawTracker.track(
      initial: pose, pose: pose, frames: [pose, motion], bodyLength: 20, direction: "forward"))
  #expect(try #require(track.pawPoints.first).point.x > 55)
}
@Test func unsupportedStrikeDirectionIsExplicit() {
  let mask = AlphaMask(width: 8, height: 8, alpha: [UInt8](repeating: 255, count: 64))
  #expect(throws: PackValidationError("strike.direction", "expected forward, ground, up or catch"))
  {
    try PawTracker.track(
      initial: mask, pose: mask, frames: [mask], bodyLength: 5, direction: "backward")
  }
}

@Test func groupedManualKeyframesInterpolateRegardlessOfDistance() throws {
  let keys = [
    PawKeyframe(frame: 3, point: PackPoint(x: 0.2, y: 0.3)),
    PawKeyframe(frame: 9, point: PackPoint(x: 0.8, y: 0.6)),
    PawKeyframe(frame: 12, point: PackPoint(x: 0.4, y: 0.5), group: 1),
    PawKeyframe(frame: 14, point: PackPoint(x: 0.6, y: 0.9), group: 1),
  ]
  let groups = try PawReview.interpolate(keys)
  #expect(groups.count == 2)
  #expect(groups[0].map(\.frame) == [3, 4, 5, 6, 7, 8, 9])
  #expect(groups[1].map(\.frame) == [12, 13, 14])
  #expect(abs(groups[0][3].point.x - 0.5) < 1e-9)
  #expect(abs(groups[1][1].point.y - 0.7) < 1e-9)
  let overlap = keys + [PawKeyframe(frame: 8, point: PackPoint(x: 0.5, y: 0.5), group: 1)]
  #expect(throws: PackValidationError("pawPoints.group", "keyframes or active ranges overlap")) {
    try PawReview.interpolate(overlap)
  }
}

@Test func riskyAutomaticPawDirectionsNeedReview() {
  #expect(PawReview.needsReview(id: "custom", direction: "up"))
  #expect(PawReview.needsReview(id: "custom", direction: "catch"))
  #expect(PawReview.needsReview(id: "custom", direction: "ground"))
  #expect(PawReview.needsReview(id: "pounce", direction: "forward"))
  #expect(!PawReview.needsReview(id: "bat", direction: "forward"))
}
