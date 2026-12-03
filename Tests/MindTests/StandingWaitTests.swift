import Testing
@testable import Mind

@Test func standingWaitOnlyRequestsRestAfterOneSecondAndResetsOnMotion() {
  var wait = StandingWait()
  let a = wait.observe(actor: "cat", stillStanding: true, now: 1)
  let b = wait.observe(actor: "cat", stillStanding: true, now: 1.99)
  let c = wait.observe(actor: "cat", stillStanding: true, now: 2)
  let d = wait.observe(actor: "cat", stillStanding: true, now: 3)
  _ = wait.observe(actor: "cat", stillStanding: false, now: 3.1)
  let e = wait.observe(actor: "cat", stillStanding: true, now: 4)
  let f = wait.observe(actor: "cat", stillStanding: true, now: 5)
  #expect(!a && !b && c && !d && !e && f)
}
