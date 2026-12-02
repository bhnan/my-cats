import AppKit
import CoreGraphics
import Darwin
import Foundation

let watching = CommandLine.arguments.contains("--watch")
let confirmedUnknown = CommandLine.arguments.contains("--user-confirmed-unlocked") || CommandLine.arguments.contains("--visually-confirmed-unlocked")
repeat {
  let now = ISO8601DateFormatter().string(from: Date())
  let session = CGSessionCopyCurrentDictionary() as? [String: Any]
  let flag = session?["CGSSessionScreenIsLocked"] as? NSNumber
  let lock = flag.map { $0.boolValue ? "true" : "false" } ?? "unknown"
  let front = NSWorkspace.shared.frontmostApplication
  let frontID = front?.bundleIdentifier ?? "unknown"
  let frontName = front?.localizedName ?? "unknown"
  let iina = NSRunningApplication.runningApplications(withBundleIdentifier: "com.colliderli.iina").contains { !$0.isTerminated }
  let quicktime = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.QuickTimePlayerX").contains { !$0.isTerminated }
  let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
  let normalWindows = list?.filter { ($0[kCGWindowLayer as String] as? Int) == 0 }.count ?? -1
  print("\(now) locked=\(lock) frontID=\(frontID) frontName=\(frontName) IINA_running=\(iina) QuickTime_running=\(quicktime) normalWindows=\(normalWindows)")
  fflush(stdout)
  if !watching {
    let lockAcceptable = lock == "false" || (lock == "unknown" && confirmedUnknown)
    if !lockAcceptable || frontID == "com.apple.loginwindow" || frontID == "unknown" { exit(3) }
    exit(normalWindows >= 5 ? 0 : 4)
  }
  sleep(2)
} while watching
