import Foundation
import PetPackKit
import Testing

@testable import Stage

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_PAIR_PACKAGE"] != nil))
func realCuddleTimelineUsesOneScaleGroupAndSharedTick() throws {
  let root = URL(
    fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MYCATS_PAIR_PACKAGE"]))
  let package = try PackCodec.readPair(Data(contentsOf: root.appendingPathComponent("pair.json")))
    .value
  let timeline = try PairTimeline(package: package, capability: "joint.cuddle", cuddleLoops: 3)
  #expect(timeline.scaleGroup == "cuddle")
  #expect(timeline.totalFrames == 98 + 122 * 3 + 98)
  #expect(timeline.frame(at: 0)?.pairAmount == 1.0 / 3.0)
  #expect(timeline.frame(at: 2)?.pairAmount == 1)
  #expect(timeline.frame(at: 96)?.next?.clip == "cuddle_loop")
  #expect(timeline.frame(at: 98)?.reference.clip == "cuddle_loop")
  #expect(timeline.frame(at: 98 + 122)?.reference.frame == 0)
  #expect(timeline.frame(at: timeline.totalFrames - 1)?.pairAmount == 0)
  #expect(timeline.frame(at: timeline.totalFrames) == nil)
  let late = try #require(timeline.frame(at: 200))
  #expect(late.reference.frame == 102)
  #expect(throws: (any Error).self) {
    try PairTimeline(package: package, capability: "joint.cuddle", cuddleLoops: 2)
  }
}

@Test func pairDisplayLinkDoesNotSubmitAtScreenRefreshRate() {
  var lastTick = 0
  var submissions = 0
  var callbacks = 0
  for refresh in 1...120 {
    callbacks += 1
    let current = (refresh * 24) / 60
    let steps = current - lastTick
    lastTick = current
    if PairTimeline.shouldAdvance(sharedClockSteps: steps) { submissions += 1 }
  }
  #expect(callbacks == 120)
  #expect(submissions == 48)
  #expect(!PairTimeline.shouldAdvance(sharedClockSteps: 0))
  #expect(PairTimeline.shouldAdvance(sharedClockSteps: 3))
}
