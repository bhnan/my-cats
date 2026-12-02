import Testing

@testable import PetPackKit

@Test func contiguousExitRangesUseHalfOpenLoopIndices() {
  let ranges = ExitFrames.ranges([false, true, true, false, true, false, true, true])
  #expect(ranges.map(\.start) == [1, 4, 6])
  #expect(ranges.map(\.end) == [3, 5, 8])
  #expect(ExitFrames.ranges([]).isEmpty)
  #expect(ExitFrames.ranges([false, false]).isEmpty)
  #expect(ExitFrames.ranges([true, true]).first?.end == 2)
}
