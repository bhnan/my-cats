import AppKit
#if MYCATS_TEST_DRIVER
import Carbon
import Core
import Foundation
import Sense

// Read-only helper for test preflight. It never starts the App or requests TCC access.
if CommandLine.arguments.contains("--test-safety-icon-scan") {
  guard let screen = NSScreen.screens.first else { print("{\"status\":\"screen_unavailable\"}"); exit(1) }
  let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.finder")
  let status = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, false)
  guard status == noErr else { print("{\"status\":\"permission_not_granted_\(status)\"}"); exit(1) }
  let f = screen.frame
  let bounds = WorldRect(minX: f.minX, minY: f.minY, maxX: f.maxX, maxY: f.maxY)
  switch FinderQuery.fetchAllIconBounds(screen: bounds) {
  case .success(let icons):
    let payload: [String: Any] = ["status": "ok", "sampledAt": ProcessInfo.processInfo.systemUptime,
      "icons": icons.map { ["minX": $0.minX, "minY": $0.minY, "maxX": $0.maxX, "maxY": $0.maxY] }]
    do { let data = try JSONSerialization.data(withJSONObject: payload); print(String(decoding: data, as: UTF8.self)); exit(0) }
    catch { print("{\"status\":\"serialization_error\"}"); exit(1) }
  case .failure(let failure): print("{\"status\":\"finder_error_\(failure.code)\"}"); exit(1)
  }
}
#endif

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
