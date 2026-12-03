#if MYCATS_TEST_DRIVER
import AppKit
import Carbon
import Core
import Foundation
import Sense

@MainActor extension AppDelegate {
  /// Test driver only: fail closed if Finder permission is not already granted.
  /// This reads geometry, never names or contents, and never requests access.
  func sampleSafetyIconsIfRequested(now: Double) {
    guard let index = args.firstIndex(of: "--test-icon-safety-file"), index + 1 < args.count,
      !safetyIconsInFlight, now - lastSafetyIconsSample >= 2,
      let screen = NSScreen.screens.first else { return }
    let path = args[index + 1]
    let frame = screen.frame
    let bounds = WorldRect(minX: frame.minX, minY: frame.minY, maxX: frame.maxX, maxY: frame.maxY)
    lastSafetyIconsSample = now
    safetyIconsInFlight = true
    DispatchQueue.global(qos: .utility).async { [weak self] in
      let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.finder")
      let permission = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, false)
      var payload: [String: Any] = ["sampledAt": ProcessInfo.processInfo.systemUptime]
      if permission == noErr {
        switch FinderQuery.fetchAllIconBounds(screen: bounds) {
        case .success(let icons):
          payload["status"] = "ok"
          payload["icons"] = icons.map { ["minX": $0.minX, "minY": $0.minY, "maxX": $0.maxX, "maxY": $0.maxY] }
        case .failure(let error): payload["status"] = "finder_error_\(error.code)"
        }
      } else { payload["status"] = "permission_not_granted_\(permission)" }
      do {
        let data = try JSONSerialization.data(withJSONObject: payload)
        try data.write(to: URL(fileURLWithPath: path), options: .atomic)
      } catch {
        Task { @MainActor [weak self] in self?.log("TEST icon safety write failed: \(error)") }
      }
      Task { @MainActor [weak self] in self?.safetyIconsInFlight = false }
    }
  }
}
#endif
