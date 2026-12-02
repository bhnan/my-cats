import Core

/// A behavior coordinator sees only the toy observations supplied by its host.
@MainActor public final class ScopedToyObservation: ToyObservationSource {
  private let source: any ToyObservationSource
  private let allowed: Set<String>
  public init(source: any ToyObservationSource, allowed: Set<String>) {
    self.source = source
    self.allowed = allowed
  }
  public func observedToy(_ name: String) -> ToyTargetSnapshot? {
    allowed.contains(name) ? source.observedToy(name) : nil
  }
  public func consumeToyContact(actor: String) -> Bool {
    // Drain even a stale contact so a toy moved away cannot trigger later.
    let hit = source.consumeToyContact(actor: actor)
    return !allowed.isEmpty && hit
  }
}
