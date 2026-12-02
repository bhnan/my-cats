import Foundation

/// Bounded ten-second telemetry. Counts are actual submissions, not display-link callbacks.
public struct RenderDiagnostics: Sendable {
  public struct Report: Sendable, Equatable {
    public let duration: Double
    public let submissions: [Int]
    public let displayCallbacks: [Int]
    public let watchdogCallbacks: [Int]
    public let ropePhysicsSteps: [Int]
    public let groundPhysicsSteps: [Int]
    public let groundSimulationSteps: [Int]
    /// Categories overlap when a single frame has more than one cause.
    public let causes: [String: [Int]]
    public let layerChanges: [String: Int]
  }
  private var start: Double?
  private var submissions = [Int](repeating: 0, count: 10)
  private var displayCallbacks = [Int](repeating: 0, count: 10)
  private var watchdogCallbacks = [Int](repeating: 0, count: 10)
  private var ropeSteps = [Int](repeating: 0, count: 10)
  private var groundSteps = [Int](repeating: 0, count: 10)
  private var groundSimulation = [Int](repeating: 0, count: 10)
  private var causes: [String: [Int]] = [:]
  private var previousLayers: [String: Int] = [:]
  private var layers: [String: Int] = [:]
  public init() {}

  /// `layerTotals` is a cumulative snapshot, allowing events outside the render tick.
  public mutating func record(
    at now: Double, submitted: Bool, reasons: Set<String>, displayCallback: Bool = true,
    ropePhysicsSteps: Int, groundPhysicsSteps: Int, groundSimulationSteps: Int = 0,
    layerTotals: [String: Int]
  ) -> Report? {
    guard now.isFinite else { return nil }
    if start == nil { start = now }
    var report: Report?
    if now - (start ?? now) >= 10 {
      report = Report(
        duration: now - (start ?? now), submissions: submissions,
        displayCallbacks: displayCallbacks, watchdogCallbacks: watchdogCallbacks,
        ropePhysicsSteps: ropeSteps, groundPhysicsSteps: groundSteps,
        groundSimulationSteps: groundSimulation, causes: causes, layerChanges: layers)
      start = now
      submissions = [Int](repeating: 0, count: 10)
      displayCallbacks = [Int](repeating: 0, count: 10)
      watchdogCallbacks = [Int](repeating: 0, count: 10)
      ropeSteps = [Int](repeating: 0, count: 10)
      groundSteps = [Int](repeating: 0, count: 10)
      groundSimulation = [Int](repeating: 0, count: 10)
      causes = [:]
      layers = [:]
    }
    let index = min(9, max(0, Int(now - (start ?? now))))
    if displayCallback { displayCallbacks[index] += 1 } else { watchdogCallbacks[index] += 1 }
    if submitted {
      submissions[index] += 1
      for reason in reasons {
        var bins = causes[reason] ?? [Int](repeating: 0, count: 10)
        bins[index] += 1
        causes[reason] = bins
      }
    }
    ropeSteps[index] += max(0, ropePhysicsSteps)
    groundSteps[index] += max(0, groundPhysicsSteps)
    groundSimulation[index] += max(0, groundSimulationSteps)
    for (key, value) in layerTotals {
      let delta = max(0, value - previousLayers[key, default: 0])
      if delta > 0 { layers[key, default: 0] += delta }
    }
    previousLayers = layerTotals
    return report
  }
}
