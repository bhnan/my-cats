import Testing

@testable import Core

@Test func renderDiagnosticsCountActualSubmissionsAndOverlappingReasons() throws {
  var metrics = RenderDiagnostics()
  #expect(
    metrics.record(
      at: 10, submitted: false, reasons: ["forced"],
      ropePhysicsSteps: 0, groundPhysicsSteps: 0, layerTotals: [:]) == nil)
  _ = metrics.record(
    at: 10.2, submitted: true, reasons: ["character", "forced:quick"],
    ropePhysicsSteps: 1, groundPhysicsSteps: 2, groundSimulationSteps: 3,
    layerTotals: ["quick": 1])
  _ = metrics.record(
    at: 11.2, submitted: true, reasons: ["pair"],
    ropePhysicsSteps: 0, groundPhysicsSteps: 1, layerTotals: ["quick": 1, "rope": 3])
  let result = metrics.record(
    at: 20.1, submitted: false, reasons: [],
    ropePhysicsSteps: 0, groundPhysicsSteps: 0, layerTotals: ["quick": 1, "rope": 3])
  let r = try #require(result)
  #expect(r.submissions == [1, 1, 0, 0, 0, 0, 0, 0, 0, 0])
  #expect(r.ropePhysicsSteps[0] == 1 && r.groundPhysicsSteps[0] == 2)
  #expect(r.groundSimulationSteps[0] == 3)
  #expect(r.groundPhysicsSteps[1] == 1 && r.causes["forced:quick"]?[0] == 1)
  #expect(r.causes["character"]?[0] == 1 && r.causes["pair"]?[1] == 1)
  #expect(r.layerChanges == ["quick": 1, "rope": 3])
}

@Test func renderDiagnosticsTrackWatchdogWithoutInventingSubmissions() throws {
  var metrics = RenderDiagnostics()
  _ = metrics.record(
    at: 0, submitted: false, reasons: ["watchdog"], displayCallback: false,
    ropePhysicsSteps: 0, groundPhysicsSteps: 0, layerTotals: [:])
  _ = metrics.record(
    at: 1, submitted: false, reasons: ["watchdog"], displayCallback: false,
    ropePhysicsSteps: 0, groundPhysicsSteps: 0, layerTotals: [:])
  let result = metrics.record(
    at: 10.1, submitted: false, reasons: [], displayCallback: true,
    ropePhysicsSteps: 0, groundPhysicsSteps: 0, layerTotals: [:])
  let report = try #require(result)
  #expect(report.submissions.reduce(0, +) == 0)
  #expect(report.watchdogCallbacks[0] == 1 && report.watchdogCallbacks[1] == 1)
  #expect(report.causes.isEmpty)
}
