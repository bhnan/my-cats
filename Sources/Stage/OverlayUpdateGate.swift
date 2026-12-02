/// Suppresses redundant layer property writes while preserving the latest state.
struct OverlayUpdateGate<Value: Equatable> {
  private var last: Value?
  init(initial: Value? = nil) { last = initial }
  mutating func shouldUpdate(_ value: Value) -> Bool {
    guard last != value else { return false }
    last = value
    return true
  }
  mutating func invalidate() { last = nil }
}
