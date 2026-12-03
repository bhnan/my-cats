import Foundation

/// Only standing still without an active clip for a full second requests rest.
public struct StandingWait: Sendable {
  private var since: [String: Double] = [:]
  private var requested: Set<String> = []
  public init() {}
  public mutating func observe(actor: String, stillStanding: Bool, now: Double) -> Bool {
    guard now.isFinite, stillStanding else {
      since.removeValue(forKey: actor)
      requested.remove(actor)
      return false
    }
    if since[actor] == nil { since[actor] = now }
    guard !requested.contains(actor), let start = since[actor], now - start >= 1 else { return false }
    requested.insert(actor)
    return true
  }
}
