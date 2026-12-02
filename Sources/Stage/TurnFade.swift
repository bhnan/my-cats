import Core

/// Keeps the source orientation while progress comes from the shared timeline.
struct TurnFadeTracker {
  private(set) var facing: Facing?
  private var from: Facing?
  mutating func advance(to next: Facing, amount: Double?) -> (from: Facing, amount: Double)? {
    if let facing, facing != next { from = amount == nil ? nil : facing }
    facing = next
    guard let amount, let from else {
      self.from = nil
      return nil
    }
    let result = (from: from, amount: min(1, max(0, amount)))
    if amount >= 1 { self.from = nil }
    return result
  }
}
