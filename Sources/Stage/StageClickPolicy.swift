import Foundation

/// Centralizes the single-click capture and ball double-click routing.
public enum StageClickPolicy {
  public enum Target: Equatable { case normal, wandDismiss, ballDoubleClick }
  public static func target(hit: String?, wandHeld: Bool, clickCount: Int, ballID: String?) -> Target? {
    if wandHeld {
      if let hit, hit.hasPrefix("quick:"), hit.hasSuffix(":放下") { return .normal }
      return .wandDismiss
    }
    guard let hit else { return nil }
    if hit == ballID && clickCount >= 2 { return .ballDoubleClick }
    return .normal
  }
}
