import Foundation

/// A display can be unknown when the OS exposes no trustworthy hardware identity.
public struct DisplayCandidate: Equatable, Sendable {
  public enum Kind: Int, Sendable { case physical, unknown, virtual }
  public let id: UInt32
  public let kind: Kind
  public let isMain: Bool
  public init(id: UInt32, kind: Kind, isMain: Bool) {
    self.id = id
    self.kind = kind
    self.isMain = isMain
  }
}
public enum DisplaySelection {
  /// This heuristic recognises observed Apple Screen Sharing IDs and explicit
  /// virtual names; unidentified displays remain unknown, not guaranteed hardware.
  public static func classify(builtin: Bool, vendor: UInt32, model: UInt32, name: String)
    -> DisplayCandidate.Kind
  {
    if builtin { return .physical }
    let label = name.lowercased()
    if label.contains("virtual") || label.contains("screen sharing")
      || label.contains("\u{865a}\u{62df}")
    {
      return .virtual
    }
    if vendor == 0x6161_706c && model == 0x1234 { return .virtual }
    if vendor == 0 || vendor == UInt32.max { return .unknown }
    return .physical
  }

  public static func choose(_ candidates: [DisplayCandidate], preferred: UInt32?)
    -> DisplayCandidate?
  {
    if let preferred, let selected = candidates.first(where: { $0.id == preferred }) {
      return selected
    }
    return candidates.enumerated().min {
      if $0.element.kind.rawValue != $1.element.kind.rawValue {
        return $0.element.kind.rawValue < $1.element.kind.rawValue
      }
      if $0.element.isMain != $1.element.isMain { return $0.element.isMain }
      return $0.offset < $1.offset
    }?.element
  }
}

/// The fallback clock does not depend on a display callback. Bind attempts are
/// rate-limited, but the simulation can continue while waiting for recovery.
public struct DisplayHeartbeat: Sendable {
  public var staleAfter: Double
  public var retryAfter: Double
  public private(set) var lastCallback: Double
  public private(set) var lastBind: Double
  public init(now: Double, staleAfter: Double = 0.5, retryAfter: Double = 5) {
    self.staleAfter = staleAfter
    self.retryAfter = retryAfter
    lastCallback = now
    lastBind = now
  }
  public mutating func callback(at now: Double) { lastCallback = now }
  public mutating func attempted(at now: Double) { lastBind = now }
  public mutating func lost(at now: Double) { lastCallback = now - staleAfter }
  public mutating func bound(at now: Double) {
    lastBind = now
    lastCallback = now
  }
  public func needsFallback(at now: Double, paused: Bool) -> Bool {
    !paused && now - lastCallback >= staleAfter
  }
  public func shouldRebind(at now: Double, paused: Bool) -> Bool {
    needsFallback(at: now, paused: paused) && now - lastBind >= retryAfter
  }
}

/// Tracks the watchdog's fallback interval independently of link rebinds.
public struct DisplayFallbackTracker: Sendable {
  private var started: Double?
  private var reported = false
  public init() {}
  public mutating func begin(at now: Double) {
    if started == nil { started = now; reported = false }
  }
  public mutating func shouldReportError(at now: Double) -> Bool {
    guard let started, !reported, now - started >= 10 else { return false }
    reported = true
    return true
  }
  public mutating func recover(at now: Double) -> Double? {
    guard let started else { return nil }
    self.started = nil
    reported = false
    return max(0, now - started)
  }
}
