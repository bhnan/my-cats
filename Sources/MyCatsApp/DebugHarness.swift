import Core
import Foundation

/// Command-line probe configuration and bookkeeping, separate from application
/// behavior. It never synthesizes user input or changes system permissions.
struct DebugHarness {
  let arguments: [String]
  var triggerIndex = 0
  var nextTriggerTime: Double = 3
  var relocationProbeCount = 0
  var relocationRequests: [String: Int] = [:]
  var relocationArrivals: [String: Int] = [:]
  var relocationDecisionValid: [String: Bool] = [:]
  var objectProbeFired = false
  #if MYCATS_TEST_DRIVER
    var handlingProbe: (actor: String, state: String)?
    var handlingProbeReported = false
    var handlingProbeArmed = false
  #endif

  init(arguments: [String]) {
    self.arguments = arguments
    #if MYCATS_TEST_DRIVER
      if arguments.contains("--debug"), let i = arguments.firstIndex(of: "--test-force"),
        i + 2 < arguments.count
      {
        handlingProbe = (arguments[i + 1], arguments[i + 2])
        handlingProbeArmed = true
      }
    #endif
    if let i = arguments.firstIndex(of: "--trigger-delay"), i + 1 < arguments.count,
      let value = Double(arguments[i + 1]), value >= 0
    {
      nextTriggerTime = value
    }
    if let ti = arguments.firstIndex(of: "--trigger"), ti + 1 < arguments.count,
      arguments[ti + 1] == "relocate", let i = arguments.firstIndex(of: "--probe-count"),
      i + 1 < arguments.count, let count = Int(arguments[i + 1]), count > 0
    {
      relocationProbeCount = count
    }
  }
  var objectProbeID: String? {
    guard let i = arguments.firstIndex(of: "--trigger"), i + 1 < arguments.count,
      ["folder_perch", "folder_beside", "folder_nap"].contains(arguments[i + 1])
    else { return nil }
    return arguments[i + 1]
  }
  var requestedTriggers: [String] {
    arguments.indices.filter { arguments[$0] == "--trigger" && $0 + 1 < arguments.count }
      .map { arguments[$0 + 1] }
  }
  mutating func recordRelocation(
    actor: String, foot: WorldPoint, footprint: WorldRect, bounds: WorldRect, source: String,
    snapshot: WorldSnapshot?, allActors: [String], log: (String) -> Void
  ) -> Bool {
    let area = footprint.offsetBy(x: foot.x, y: foot.y)
    let front = snapshot?.frontWindow
    let screen = snapshot?.available ?? bounds
    let upper = foot.y >= (screen.minY + screen.maxY) / 2
    let overlap = front.map { area.area > 0 ? area.intersectionArea($0.bounds) / area.area : 0 }
    let value = overlap.map { String(format: "%.4f", $0) } ?? "NA"
    let valid = relocationProbeCount > 0 ? (relocationDecisionValid[actor] ?? false) : true
    let window = front.map { "\($0.ownerPID):\($0.number)" } ?? "none"
    let rectangle =
      front.map {
        String(
          format: "%.1f,%.1f,%.1f,%.1f", $0.bounds.minX, $0.bounds.minY, $0.bounds.maxX,
          $0.bounds.maxY)
      } ?? "none"
    log(
      String(
        format:
          "M7 relocate arrived actor=%@ foot=(%.2f,%.2f) source=%@ upper=%@ foreground=%@ window=%@ windowBounds=%@ foregroundOverlap=%@ probeValid=%@",
        actor, foot.x, foot.y, source, upper ? "true" : "false", front == nil ? "absent" : "present",
        window, rectangle, value, valid ? "true" : "false"))
    guard relocationProbeCount > 0 else { return false }
    if valid {
      relocationArrivals[actor, default: 0] += 1
    } else {
      relocationRequests[actor, default: 1] -= 1
    }
    return allActors.allSatisfy { relocationArrivals[$0, default: 0] >= relocationProbeCount }
  }

}
