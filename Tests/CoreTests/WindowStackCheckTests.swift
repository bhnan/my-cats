import Testing
@testable import Core

@Test func lockWindowOrderReportsAboveBelowAndMissing() {
  #expect(WindowStackCheck.compare(ownWindow: 8, referenceWindows: [9], frontToBack: [8, 9]) == .above)
  #expect(WindowStackCheck.compare(ownWindow: 8, referenceWindows: [9], frontToBack: [9, 8]) == .below)
  #expect(WindowStackCheck.compare(ownWindow: 8, referenceWindows: [9], frontToBack: [8]) == .unavailable("reference window not in list"))
  #expect(WindowStackCheck.compare(ownWindow: 8, referenceWindows: [9], frontToBack: nil) == .unavailable("window list unavailable"))
}

@Test func restoredWindowOrderMatchesTheActualPreLockOrder() {
  let baseline: [UInt32: Bool] = [10: true, 11: false]
  #expect(WindowStackCheck.compareBaseline(ownWindow: 8, baseline: baseline, frontToBack: [10, 8, 11]) == .below)
  #expect(WindowStackCheck.compareBaseline(ownWindow: 8, baseline: baseline, frontToBack: [8, 10, 11]) == .above)
  #expect(WindowStackCheck.compareBaseline(ownWindow: 8, baseline: baseline, frontToBack: [10, 8]) == .unavailable("1 baseline reference windows missing"))
}
