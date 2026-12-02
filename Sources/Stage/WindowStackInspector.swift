import AppKit
import Core
import CoreGraphics
import Foundation

@MainActor public enum WindowStackInspector {
  /// Snapshot relative ordering without reading titles or window contents.
  public static func baseline(own: Int, display: UInt32) -> [UInt32: Bool]? {
    guard let list = CGWindowListCopyWindowInfo(
      [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
      let index = list.firstIndex(where: { ($0[kCGWindowNumber as String] as? NSNumber)?.intValue == own })
    else { return nil }
    let screen = CGDisplayBounds(display)
    var result: [UInt32: Bool] = [:]
    for (offset, entry) in list.enumerated() {
      guard let id = (entry[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
        let pid = (entry[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
        pid != ProcessInfo.processInfo.processIdentifier,
        let dict = entry[kCGWindowBounds as String] as? [String: Any],
        let bounds = CGRect(dictionaryRepresentation: dict as CFDictionary),
        !screen.intersection(bounds).isNull, screen.intersection(bounds).width > 0,
        screen.intersection(bounds).height > 0
      else { continue }
      result[id] = offset < index
    }
    return result
  }

  public static func compareBaseline(own: Int, baseline: [UInt32: Bool]) -> WindowStackCheck.Result {
    guard let list = CGWindowListCopyWindowInfo(
      [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
    else { return .unavailable("window list unavailable") }
    let ids = list.compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value }
    return WindowStackCheck.compareBaseline(ownWindow: UInt32(own), baseline: baseline, frontToBack: ids)
  }
  /// Verify normal desktop order with one transparent, noninteractive test
  /// panel owned by this app. It is closed before returning.
  public static func normalDesktopOrder(
    own: Int, on screen: NSScreen,
    completion: @escaping @MainActor (WindowStackCheck.Result) -> Void
  ) {
    let barrier = NSPanel(
      contentRect: NSRect(x: screen.frame.minX, y: screen.frame.minY, width: 2, height: 2),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    barrier.isOpaque = false
    barrier.backgroundColor = .clear
    barrier.alphaValue = 0.01
    barrier.ignoresMouseEvents = true
    barrier.level = .screenSaver
    barrier.isReleasedWhenClosed = false
    barrier.orderFrontRegardless()
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
      defer { barrier.orderOut(nil); barrier.close() }
      guard let list = CGWindowListCopyWindowInfo(
        [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
      else { completion(.unavailable("window list unavailable")); return }
      let ids = list.compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value }
      // For normal order the reference must be above our status-bar window.
      completion(WindowStackCheck.compare(
        ownWindow: UInt32(own), referenceWindows: [UInt32(barrier.windowNumber)], frontToBack: ids))
    }
  }
  /// Compare only window numbers, owner PIDs and geometry; never read titles.
  public static func lockScreenOrder(own: Int, display: UInt32) -> WindowStackCheck.Result {
    let owners = Set(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.loginwindow")
      .map(\.processIdentifier))
    guard !owners.isEmpty else { return .unavailable("loginwindow process unavailable") }
    guard let list = CGWindowListCopyWindowInfo(
      [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
    else { return .unavailable("window list unavailable") }
    let screen = CGDisplayBounds(display)
    var ids: [UInt32] = [], references: Set<UInt32> = []
    for entry in list {
      guard let number = (entry[kCGWindowNumber as String] as? NSNumber)?.uint32Value else { continue }
      ids.append(number)
      guard let pid = (entry[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
        owners.contains(pid),
        let dict = entry[kCGWindowBounds as String] as? [String: Any],
        let bounds = CGRect(dictionaryRepresentation: dict as CFDictionary),
        !screen.intersection(bounds).isNull,
        screen.intersection(bounds).width * screen.intersection(bounds).height >= screen.width * screen.height * 0.5
      else { continue }
      references.insert(number)
    }
    return WindowStackCheck.compare(ownWindow: UInt32(own), referenceWindows: references, frontToBack: ids)
  }
}
