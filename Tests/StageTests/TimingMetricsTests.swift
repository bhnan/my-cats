import Testing

@testable import Stage

@Test func latencyHistogramIsBoundedAndReportsQuantiles() {
  var h = TimingHistogram()
  for x in [1.01, 2.05, 2.51, 4.0, 250.0] { h.record(x) }
  #expect(h.count == 5)
  #expect(h.quantile(0.5) == 2.5)
  #expect(h.quantile(0.95) == 200.1)
  #expect(h.max == 250)
}
@Test func submissionCounterCountsAndLimitsStorage() {
  var c = SubmissionCounter()
  c.record(at: 10)
  c.record(at: 10.1)
  c.record(at: 11.1)
  #expect(c.bins == [2, 1])
  c.record(at: 4010)
  #expect(c.bins.count == 3600)
  #expect(c.bins.last == 1)
}

@Test func overlayUpdateGateSkipsUnchangedAndRefreshesAfterScreenChange() {
  var gate = OverlayUpdateGate<[Int]>(initial: [])
  let a = gate.shouldUpdate([])
  let b = gate.shouldUpdate([1, 2])
  let c = gate.shouldUpdate([1, 2])
  let d = gate.shouldUpdate([])
  gate.invalidate()
  let e = gate.shouldUpdate([])
  #expect(!a && b && !c && d && e)
}

@Test func effectOverlayGateSeesAppearanceExpiryAndScreenRebind() {
  var gate = OverlayUpdateGate<[String]>(initial: [])
  let appeared = gate.shouldUpdate(["cat:hearts"])
  let same = gate.shouldUpdate(["cat:hearts"])
  let expired = gate.shouldUpdate([])
  let unchanged = gate.shouldUpdate([])
  gate.invalidate()
  let rebound = gate.shouldUpdate([])
  #expect(appeared && !same && expired && !unchanged && rebound)
}
