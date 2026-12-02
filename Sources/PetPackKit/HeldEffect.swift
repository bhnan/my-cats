import Foundation

/// Only effects the Stage already knows can be selected by personality.
public enum HeldEffect: String, Sendable {
  case hearts, zzz
  public static func resolve(_ personality: [String: PackJSON]?) -> HeldEffect? {
    guard case .string(let name) = personality?["heldEffect"] else { return nil }
    return HeldEffect(rawValue: name)
  }
  public static func warning(_ personality: [String: PackJSON]?) -> String? {
    guard let value = personality?["heldEffect"], value != .null else { return nil }
    if case .string(let name) = value {
      if HeldEffect(rawValue: name) != nil { return nil }
      return "personality.heldEffect: unknown effect \(name); runtime will not display it"
    }
    return "personality.heldEffect: expected hearts, zzz or null; runtime will not display it"
  }
  public static func qualityEntry(_ personality: [String: PackJSON]?) -> QualityEntry? {
    guard let reason = warning(personality) else { return nil }
    return QualityEntry(
      clip: "$personality", firstIoU: nil, lastIoU: nil, loopIoU: nil,
      edgeFrames: [], result: .warning, reasons: [reason], firstThumbnail: nil,
      lastThumbnail: nil, pawThumbnail: nil)
  }

}
