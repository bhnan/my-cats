import Core
import Testing
@testable import RuntimeAdapters

@Test func movementTraceRecordsActualClipsAndNonTurnPauses() {
  var trace = MovementTrace(start: .init(x: 0, y: 0), goal: .init(x: 10, y: 0), purpose: "food")
  trace.observe(foot: .init(x: 0, y: 0), goal: nil, clip: "stand_up", now: 0, moving: true, turning: false)
  trace.observe(foot: .init(x: 1, y: 0), goal: nil, clip: "walk", now: 1, moving: true, turning: false)
  trace.observe(foot: .init(x: 1, y: 0), goal: nil, clip: "walk", now: 1.1, moving: true, turning: false)
  trace.observe(foot: .init(x: 1, y: 0), goal: nil, clip: "walk", now: 1.5, moving: true, turning: false)
  trace.observe(foot: .init(x: 2, y: 0), goal: nil, clip: "walk", now: 1.6, moving: true, turning: false)
  trace.observe(foot: .init(x: 2, y: 0), goal: nil, clip: "eat_start", now: 2, moving: false, turning: false)
  #expect(trace.clips == ["stand_up", "walk", "eat_start"])
  #expect(trace.pauses.count == 1)
  #expect(abs(trace.pauses[0] - 0.5) < 0.001)
  #expect(trace.pauseWindows.count == 1)
  #expect(abs(trace.pauseWindows[0].lowerBound - 1.1) < 0.001)
  #expect(abs(trace.pauseWindows[0].upperBound - 1.6) < 0.001)
}
