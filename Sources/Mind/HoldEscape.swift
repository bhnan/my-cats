import Foundation
import PetPackKit

/// A sampled per-hold tolerance. A missing or zero value disables escape;
/// callers supply the random draw so tests and simulations are reproducible.
public struct HoldEscape: Sendable {
  public let deadline: Double?
  public init(
    personality: [String: PackJSON], startedAt: Double, randomUnit: Double,
    hasEscapeClip: Bool
  ) {
    guard hasEscapeClip, startedAt.isFinite, randomUnit.isFinite else {
      deadline = nil
      return
    }
    let value = personality["holdToleranceSec"]
    let lo: Double
    let hi: Double
    switch value {
    case .number(let n):
      lo = n
      hi = n
    case .array(let values) where values.count == 2:
      guard case .number(let a) = values[0], case .number(let b) = values[1] else {
        deadline = nil
        return
      }
      lo = a
      hi = b
    default:
      deadline = nil
      return
    }
    guard lo.isFinite, hi.isFinite, lo > 0, hi >= lo else {
      deadline = nil
      return
    }
    deadline = startedAt + lo + (hi - lo) * min(1, max(0, randomUnit))
  }
  public func shouldEscape(at now: Double, stillHeld: Bool) -> Bool {
    guard stillHeld, now.isFinite, let deadline else { return false }
    return now >= deadline
  }
}
