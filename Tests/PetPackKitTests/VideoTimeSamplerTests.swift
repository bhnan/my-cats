import Testing

@testable import PetPackKit

@Test func resamplesToNearestFrameWithoutInterpolation() throws {
  let times = [0.0, 0.04, 0.10]
  #expect(try VideoTimeSampler.indices(sourceTimes: times, duration: 0.125) == [0, 1, 2])
}
@Test func nearestFrameTiesPreferEarlier() throws {
  #expect(
    try VideoTimeSampler.indices(sourceTimes: [0, 0.125], duration: 0.1, frameRate: 16) == [0, 0])
}
@Test func rejectsUnorderedTimestamps() {
  #expect(throws: PackValidationError.self) {
    try VideoTimeSampler.indices(sourceTimes: [0, 0.1, 0.05], duration: 1)
  }
}
