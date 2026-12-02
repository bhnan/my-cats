import AppKit
import CoreGraphics
import Foundation
let now = ISO8601DateFormatter().string(from: Date())
let front = NSWorkspace.shared.frontmostApplication?.localizedName ?? "unknown"
let iina = NSRunningApplication.runningApplications(withBundleIdentifier: "com.colliderli.iina").contains { !$0.isTerminated }
let quicktime = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.QuickTimePlayerX").contains { !$0.isTerminated }
let windows = (CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements], kCGNullWindowID) as? [[String:Any]]) ?? []
var owners:[String:Int] = [:]
for w in windows where (w[kCGWindowLayer as String] as? Int) == 0 {
  if let name=w[kCGWindowOwnerName as String] as? String { owners[name,default:0] += 1 }
}
let summary=owners.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }.joined(separator:",")
print("\(now) front=\(front) IINA_running=\(iina) IINA_playback=\(iina ? "unknown" : "not-running") QuickTime_running=\(quicktime) normal_windows=[\(summary)]")
