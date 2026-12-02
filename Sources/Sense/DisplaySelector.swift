import AppKit
import Core
import CoreGraphics

/// Public CoreGraphics provides no definitive virtual-display flag. This
/// recognises Apple's Screen Sharing virtual identity and common virtual names;
/// unidentified devices are kept distinct rather than asserted physical.
@MainActor public enum DisplaySelector {
  public static func id(_ screen: NSScreen) -> UInt32? {
    (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
  }
  public static func kind(_ screen: NSScreen) -> DisplayCandidate.Kind {
    guard let id = id(screen) else { return .unknown }
    return DisplaySelection.classify(
      builtin: CGDisplayIsBuiltin(id) != 0, vendor: CGDisplayVendorNumber(id),
      model: CGDisplayModelNumber(id), name: screen.localizedName)

  }
  public static func select(preferred: UInt32?) -> NSScreen? {
    let screens = NSScreen.screens
    let candidates = screens.compactMap { screen -> DisplayCandidate? in
      guard let id = id(screen) else { return nil }
      return DisplayCandidate(id: id, kind: kind(screen), isMain: screen == NSScreen.main)
    }
    guard let selection = DisplaySelection.choose(candidates, preferred: preferred) else {
      return nil
    }
    return screens.first { id($0) == selection.id }
  }
}
