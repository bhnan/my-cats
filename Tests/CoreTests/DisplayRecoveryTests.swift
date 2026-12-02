import Core
import Foundation
import Testing

@Test func physicalDefaultSurvivesVirtualJoiningAndLeaving() throws {
  let physical = DisplayCandidate(id: 2, kind: .physical, isMain: false)
  let remote = DisplayCandidate(id: 64, kind: .virtual, isMain: true)
  #expect(DisplaySelection.choose([remote, physical], preferred: nil)?.id == 2)
  #expect(DisplaySelection.choose([physical], preferred: nil)?.id == 2)
  #expect(DisplaySelection.choose([remote], preferred: nil)?.id == 64)
  #expect(DisplaySelection.choose([remote, physical], preferred: 64)?.id == 64)
  #expect(DisplaySelection.choose([physical], preferred: 64)?.id == 2)
  #expect(DisplaySelection.choose([], preferred: nil) == nil)
}

@Test func missingDisplayFallsBackAndRebindIsRateLimited() {
  var heartbeat = DisplayHeartbeat(now: 0)
  #expect(!heartbeat.needsFallback(at: 0.49, paused: false))
  #expect(heartbeat.needsFallback(at: 0.5, paused: false))
  #expect(!heartbeat.shouldRebind(at: 4.9, paused: false))
  #expect(heartbeat.shouldRebind(at: 5, paused: false))
  heartbeat.attempted(at: 5)
  #expect(heartbeat.needsFallback(at: 5.1, paused: false))
  #expect(!heartbeat.shouldRebind(at: 5.1, paused: false))
  #expect(!heartbeat.needsFallback(at: 30, paused: true))
  heartbeat.bound(at: 10)
  #expect(!heartbeat.needsFallback(at: 10.1, paused: false))
  heartbeat.callback(at: 10.2)
  #expect(!heartbeat.needsFallback(at: 10.6, paused: false))
  heartbeat.lost(at: 10.7)
  #expect(heartbeat.needsFallback(at: 10.7, paused: false))
}

@Test func knownScreenSharingDisplayIsNotMisclassifiedAsHardware() {
  #expect(
    DisplaySelection.classify(builtin: false, vendor: 0x6161_706c, model: 0x1234, name: "")
      == .virtual)
  #expect(
    DisplaySelection.classify(builtin: false, vendor: 0x1e6d, model: 1, name: "LG") == .physical)
  #expect(DisplaySelection.classify(builtin: true, vendor: 0, model: 0, name: "") == .physical)
  #expect(
    DisplaySelection.classify(builtin: false, vendor: 0xffff_ffff, model: 0, name: "") == .unknown)
  #expect(
    DisplaySelection.classify(builtin: false, vendor: 123, model: 1, name: "Virtual Display")
      == .virtual)
}

@Test func legacyScreenSettingDoesNotImplyExplicitSelection() throws {
  let data = Data(
    "{\"size\":\"medium\",\"activity\":\"low\",\"displayID\":64,\"foldersEnabled\":true,\"visible\":{},\"displayNames\":{}}"
      .utf8)
  var p = try JSONDecoder().decode(AppPreferences.self, from: data)
  #expect(p.preferredDisplayID == nil)
  p.explicitDisplaySelection = true
  #expect(p.preferredDisplayID == 64)
  p.explicitDisplaySelection = false
  #expect(p.preferredDisplayID == nil)
}

@Test func fallbackRecoveredBeforeTenSecondsIsNotAnError() {
  var tracker = DisplayFallbackTracker()
  tracker.begin(at: 100)
  let early = tracker.shouldReportError(at: 109.99)
  let duration = tracker.recover(at: 109.99)
  #expect(!early)
  #expect(abs((duration ?? 0) - 9.99) < 0.0001)
}

@Test func fallbackAfterTenSecondsReportsErrorOnlyOnceAcrossRebinds() {
  var tracker = DisplayFallbackTracker()
  tracker.begin(at: 100)
  tracker.begin(at: 105) // A rebind must not reset the ten-second deadline.
  let before = tracker.shouldReportError(at: 109.99)
  let atLimit = tracker.shouldReportError(at: 110)
  let repeated = tracker.shouldReportError(at: 111)
  let duration = tracker.recover(at: 112)
  #expect(!before && atLimit && !repeated)
  #expect(duration == 12)
}
