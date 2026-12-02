import Testing

@testable import Stage

@Test func groundDepthUsesLowerScreenYAsForegroundAndStableTies() {
  let items = [("cat", 300.0), ("ball", 100.0), ("pair", 200.0), ("second", 200.0)]
  let result = StageGroundDepth.backToFront(items) { $0.1 }.map { $0.0 }
  #expect(result == ["cat", "pair", "second", "ball"])
}
@Test func airborneShadowShrinksAndFadesWithHeight() {
  let ground = StageGroundDepth.shadowScale(height: 0, diameter: 64)
  let airborne = StageGroundDepth.shadowScale(height: 64, diameter: 64)
  let higher = StageGroundDepth.shadowScale(height: 128, diameter: 64)
  #expect(ground == 1)
  #expect(airborne < ground && higher < airborne && higher > 0)
}

@Test func groundedBallShadowExtendsBeyondTheBall() {
  let radius = 32.0
  let width = StageGroundDepth.ballShadowWidth(radius: radius)
  #expect(width == 76.8)
  #expect(width > radius * 2)
  #expect((width - radius * 2) / 2 > 0)
}
