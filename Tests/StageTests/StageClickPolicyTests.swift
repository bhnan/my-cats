import Testing
@testable import Stage

@Test func wandCaptureAndBallDoubleClickRouting() {
  #expect(StageClickPolicy.target(hit: nil, wandHeld: false, clickCount: 1, ballID: "toy.ball") == nil)
  #expect(StageClickPolicy.target(hit: nil, wandHeld: true, clickCount: 1, ballID: "toy.ball") == .wandDismiss)
  #expect(StageClickPolicy.target(hit: "cat", wandHeld: true, clickCount: 1, ballID: "toy.ball") == .wandDismiss)
  #expect(StageClickPolicy.target(hit: "quick:cat:放下", wandHeld: true, clickCount: 1, ballID: "toy.ball") == .normal)
  #expect(StageClickPolicy.target(hit: "toy.ball", wandHeld: false, clickCount: 2, ballID: "toy.ball") == .ballDoubleClick)
  #expect(StageClickPolicy.target(hit: "toy.ball", wandHeld: false, clickCount: 1, ballID: "toy.ball") == .normal)
  #expect(StageClickPolicy.target(hit: "cat", wandHeld: false, clickCount: 2, ballID: "toy.ball") == .normal)
}
