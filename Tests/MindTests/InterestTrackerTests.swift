import Testing
@testable import Mind

@Test func interestPersistsOnReplanAndIsSuppressedWithoutBeingLost() {
  var tracker = InterestTracker()
  tracker.begin(actor: "cat", target: .ball)
  #expect(tracker.bubble(actor: "cat", at: 0, suppressed: false)?.interested == true)
  tracker.begin(actor: "cat", target: .ball)
  #expect(tracker.bubble(actor: "cat", at: 2, suppressed: true) == nil)
  #expect(tracker.bubble(actor: "cat", at: 2, suppressed: false)?.target == .ball)
  tracker.arrive(actor: "cat", at: 3)
  #expect(tracker.bubble(actor: "cat", at: 3.3, suppressed: false) == nil)
}
@Test func declinedInterestExpiresAndIsLimitedPerActorAndTarget() {
  var tracker = InterestTracker()
  let first = tracker.decline(actor: "a", target: .food, at: 0)
  let tooSoon = tracker.decline(actor: "a", target: .food, at: 29.9)
  let otherActor = tracker.decline(actor: "b", target: .food, at: 1)
  let otherTarget = tracker.decline(actor: "a", target: .ball, at: 1)
  #expect(first && !tooSoon && otherActor && otherTarget)
  #expect(tracker.bubble(actor: "a", at: 3, suppressed: false) == nil)
  let afterCooldown = tracker.decline(actor: "a", target: .food, at: 30)
  #expect(afterCooldown)
}
@Test func abandonedInterestChangesToDeclinedBeforeFading() {
  var tracker = InterestTracker()
  tracker.begin(actor: "cat", target: .lure)
  tracker.abandon(actor: "cat", at: 1)
  #expect(tracker.bubble(actor: "cat", at: 2, suppressed: false)?.interested == false)
  #expect(tracker.bubble(actor: "cat", at: 2.8, suppressed: false) == nil)
}

@Test func declinedBubbleWaitsUntilQuickBarDisappears() {
  var tracker = InterestTracker()
  _ = tracker.decline(actor: "cat", target: .food, at: 0)
  let hidden = tracker.bubble(actor: "cat", at: 0, suppressed: true)
  let shown = tracker.bubble(actor: "cat", at: 5, suppressed: false)
  let stillVisible = tracker.bubble(actor: "cat", at: 6, suppressed: false)
  let expired = tracker.bubble(actor: "cat", at: 6.8, suppressed: false)
  #expect(hidden == nil)
  #expect(shown?.interested == false && stillVisible != nil)
  #expect(expired == nil)
}
