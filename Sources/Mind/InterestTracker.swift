import Foundation

/// Tracks an actor's expressed interest independently of the presentation layer.
public struct InterestTracker: Sendable {
  public enum Target: String, Sendable, Hashable { case food, ball, lure, folder }
  public struct Bubble: Equatable, Sendable {
    public let target: Target
    public let interested: Bool
    public let alpha: Double
  }
  private struct Entry: Sendable {
    let target: Target
    let interested: Bool
    var fadeStart: Double?
    var suppressedSince: Double? = nil
  }
  private struct Key: Hashable, Sendable { let actor: String; let target: Target }
  private var active: [String: Entry] = [:]
  private var lastDecline: [Key: Double] = [:]
  public init() {}
  /// A repeated replan for the same target must not reset its visual state.
  public mutating func begin(actor: String, target: Target) {
    if let current = active[actor], current.target == target, current.interested,
      current.fadeStart == nil { return }
    active[actor] = Entry(target: target, interested: true, fadeStart: nil)
  }
  @discardableResult public mutating func decline(actor: String, target: Target, at now: Double) -> Bool {
    let key = Key(actor: actor, target: target)
    guard now.isFinite, now - lastDecline[key, default: -.infinity] >= 30 else { return false }
    lastDecline[key] = now
    active[actor] = Entry(target: target, interested: false, fadeStart: now + 1.5)
    return true
  }
  public mutating func arrive(actor: String, at now: Double) {
    guard var entry = active[actor], entry.interested, entry.fadeStart == nil else { return }
    entry.fadeStart = now
    active[actor] = entry
  }
  public mutating func abandon(actor: String, at now: Double) {
    guard let entry = active[actor], entry.interested else { return }
    active[actor] = Entry(target: entry.target, interested: false, fadeStart: now + 1.5)
    lastDecline[Key(actor: actor, target: entry.target)] = now
  }
  public mutating func bubble(actor: String, at now: Double, suppressed: Bool) -> Bubble? {
    guard var entry = active[actor] else { return nil }
    if suppressed {
      if entry.suppressedSince == nil { entry.suppressedSince = now; active[actor] = entry }
      return nil
    }
    if let hiddenSince = entry.suppressedSince {
      if let start = entry.fadeStart { entry.fadeStart = start + max(0, now - hiddenSince) }
      entry.suppressedSince = nil
      active[actor] = entry
    }
    let fade = entry.fadeStart.map { max(0, 1 - max(0, now - $0) / 0.25) } ?? 1
    if fade <= 0 { active.removeValue(forKey: actor); return nil }
    return Bubble(target: entry.target, interested: entry.interested, alpha: fade)
  }
}
