import Foundation

/// Front-to-back window numbers only; no title or content is inspected.
public enum WindowStackCheck {
  public enum Result: Equatable, Sendable {
    case above, below, unavailable(String)
  }
  public static func compare(
    ownWindow: UInt32, referenceWindows: Set<UInt32>, frontToBack: [UInt32]?
  ) -> Result {
    guard let frontToBack else { return .unavailable("window list unavailable") }
    guard let own = frontToBack.firstIndex(of: ownWindow) else {
      return .unavailable("own window not in list")
    }
    let refs = frontToBack.enumerated().filter { referenceWindows.contains($0.element) }.map(\.offset)
    guard let frontmost = refs.min() else { return .unavailable("reference window not in list") }
    return own < frontmost ? .above : .below
  }

  /// Preserve the pre-lock ordering for windows that still exist. A missing
  /// reference is not evidence of success: the user may have closed it.
  public static func compareBaseline(
    ownWindow: UInt32, baseline: [UInt32: Bool], frontToBack: [UInt32]?
  ) -> Result {
    guard let frontToBack, let own = frontToBack.firstIndex(of: ownWindow) else {
      return .unavailable("window list or own window unavailable")
    }
    guard !baseline.isEmpty else { return .unavailable("no baseline reference windows") }
    var missing = 0
    for (number, wasAbove) in baseline {
      guard let index = frontToBack.firstIndex(of: number) else { missing += 1; continue }
      if (index < own) != wasAbove { return .above }
    }
    if missing > 0 { return .unavailable("\(missing) baseline reference windows missing") }
    return .below
  }
}
