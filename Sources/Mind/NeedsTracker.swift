import Foundation

/// Global world interpretation, stored in Resources/config/needs-default.json.
public struct NeedsEnvironmentConfig: Decodable, Equatable, Sendable {
  public let aloneDistanceBodies: Double
  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let distance = try container.decode(Double.self, forKey: .aloneDistanceBodies)
    guard distance.isFinite, distance > 0 else {
      throw DecodingError.dataCorruptedError(
        forKey: .aloneDistanceBodies, in: container, debugDescription: "must be finite and positive"
      )
    }
    aloneDistanceBodies = distance
  }
  enum CodingKeys: String, CodingKey { case aloneDistanceBodies }
}

/// Owns per-character monotonic integration and explicit behavior events.
/// Observations are supplied by the host, never read from UI or global state.
public struct NeedsTracker: Sendable {
  public struct Observation: Sendable {
    public var activity: NeedsState.Activity
    public var awake: Bool
    public var toyOrCursorVisible: Bool
    public var alone: Bool
    public var held: Bool
    public init(
      activity: NeedsState.Activity, awake: Bool, toyOrCursorVisible: Bool, alone: Bool, held: Bool
    ) {
      self.activity = activity
      self.awake = awake
      self.toyOrCursorVisible = toyOrCursorVisible
      self.alone = alone
      self.held = held
    }
  }
  private struct Entry: Sendable {
    var parameters: NeedsParameters
    var state: NeedsState
    var lastTime: Double
  }
  private var entries: [String: Entry] = [:]
  public init() {}
  public mutating func register(_ id: String, parameters: NeedsParameters, at now: Double) {
    guard entries[id] == nil, now.isFinite else { return }
    entries[id] = Entry(
      parameters: parameters, state: NeedsState(parameters: parameters), lastTime: now)
  }
  public func state(for id: String) -> NeedsState? { entries[id]?.state }
  /// Recover exactly the missing energy over this particular sleep, rather than
  /// reaching full energy early and remaining asleep for the rest of the timer.
  public mutating func setSleepRecovery(_ id: String, durationSeconds: Double) {
    guard var entry = entries[id], durationSeconds.isFinite, durationSeconds > 0 else { return }
    entry.parameters.drives.energy.riseSleepingPerMin =
      max(0, 1 - entry.state.energy) * 60 / durationSeconds
    entries[id] = entry
  }
  public mutating func observe(_ id: String, at now: Double, observation: Observation) {
    guard var entry = entries[id], now.isFinite, now >= entry.lastTime else { return }
    entry.state.advance(
      seconds: now - entry.lastTime, parameters: entry.parameters, activity: observation.activity,
      awake: observation.awake, toyOrCursorVisible: observation.toyOrCursorVisible,
      alone: observation.alone, held: observation.held)
    entry.lastTime = now
    entries[id] = entry
  }
  public mutating func apply(_ event: NeedsState.Event, to id: String) {
    guard var entry = entries[id] else { return }
    entry.state.apply(event, parameters: entry.parameters)
    entries[id] = entry
  }
  public mutating func remove(_ id: String) { entries[id] = nil }
}
