import Core
import Testing

@testable import Mind

@Test func quickToyLabelsAndBallActionFollowPresence() {
  #expect(ToyQuickToggle.isDismiss("🧶", ballOut: true, wandOut: false))
  #expect(!ToyQuickToggle.isDismiss("🧶", ballOut: false, wandOut: true))
  #expect(ToyQuickToggle.isDismiss("🪶", ballOut: false, wandOut: true))
  #expect(ToyQuickToggle.ballAction(isOut: false) == .roll)
  #expect(ToyQuickToggle.ballAction(isOut: true) == .putAway)
  #expect(ToyQuickToggle.label("🧶", ballOut: false, wandOut: false) == "🧶")
  #expect(ToyQuickToggle.label("🧶", ballOut: true, wandOut: false) == "收起")
  #expect(ToyQuickToggle.label("🪶", ballOut: false, wandOut: false) == "🪶")
  #expect(ToyQuickToggle.label("🪶", ballOut: false, wandOut: true) == "放下")
}

@Test func existingToysRemainDismissibleWhenActorBlocked() {
  var bar = QuickActionBar()
  let bounds = Core.WorldRect(minX: 0, minY: 0, maxX: 100, maxY: 100)
  for t in [0.0, 0.6] {
    bar.update(
      now: t, pointer: .init(x: 50, y: 50), speed: 0, hitActor: "cat",
      actorBounds: bounds, symbols: ["🧶", "🪶"], enabled: true, suppressed: false,
      treatCount: 0, hasBall: true, hasWand: true, canHold: false,
      interactionBlocked: true, ballOut: true, wandOut: true)
  }
  #expect(bar.buttons.count == 2)
  #expect(bar.buttons.allSatisfy { $0.enabled })
}
