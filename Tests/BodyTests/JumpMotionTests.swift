import Core
import Testing

@testable import Body

@Test func jumpTracksMonotonicTimeAndLandsExactlyAfterLateTick() throws {
  let jump = try #require(
    JumpMotion(
      from: .init(x: 100, y: 100), to: .init(x: 300, y: 200),
      maxRise: 250, duration: 2, startTime: 10))
  #expect(jump.sample(at: 10).foot == .init(x: 100, y: 100))
  let mid = jump.sample(at: 11)
  #expect(mid.foot.x == 200 && mid.foot.y > 200 && !mid.complete)
  let end = jump.sample(at: 13)
  #expect(end.foot == .init(x: 300, y: 200) && end.complete)
}
