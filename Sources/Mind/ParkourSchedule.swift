import Foundation
import PetPackKit

public struct ParkourScheduleConfig: Sendable, Equatable {
  public let intervalSeconds: ClosedRange<Double>
  public let durationSeconds: ClosedRange<Double>
  public let cooldownSeconds: Double
  public init?(personality: [String: PackJSON]) {
    guard case .object(let zoomies) = personality["zoomies"],
      case .array(let interval) = zoomies["intervalMin"], interval.count == 2,
      case .number(let low) = interval[0], case .number(let high) = interval[1],
      case .array(let duration) = zoomies["durationSec"], duration.count == 2,
      case .number(let minimum) = duration[0], case .number(let maximum) = duration[1],
      case .number(let cooldown) = zoomies["cooldownMin"],
      [low, high, minimum, maximum, cooldown].allSatisfy(\.isFinite),
      low > 0, high >= low, minimum > 0, maximum >= minimum, cooldown >= 0
    else { return nil }
    intervalSeconds = (low * 60)...(high * 60)
    durationSeconds = minimum...maximum
    cooldownSeconds = cooldown * 60
  }
}

/// The same seeded scheduler is used by the app and the fake-world test.
public struct ParkourSchedule: Sendable {
  private var state: UInt64
  private var next: [String: Double] = [:]
  private var running: Set<String> = []
  public init(seed: UInt64) { state = seed == 0 ? 1 : seed }
  private mutating func interval(_ range: ClosedRange<Double>) -> Double {
    state ^= state << 13
    state ^= state >> 7
    state ^= state << 17
    let fraction = Double(state >> 11) / Double(UInt64(1) << 53)
    return range.lowerBound + fraction * (range.upperBound - range.lowerBound)
  }
  /// Poll no faster than every 30 seconds once the deadline is reached.
  /// A failed eligibility or reservation check retries on that same cadence.
  public mutating func due(actor: MindActor, now: Double, config: ParkourScheduleConfig) -> Bool {
    guard now.isFinite, !running.contains(actor.id) else { return false }
    if next[actor.id] == nil { next[actor.id] = now + interval(config.intervalSeconds) }
    guard now >= (next[actor.id] ?? .infinity) else { return false }
    next[actor.id] = now + 30
    return actor.state != "sleep" && (actor.needs?.energy ?? 0) >= 0.4
      && actor.states.isDisjoint(with: ["held", "eating", "joint", "parkour", "startled", "hiding"])
  }
  /// Both manual and automatic runs suspend the timer immediately; the next
  /// random interval is sampled only after the actual run has ended.
  public mutating func started(actor: String) {
    running.insert(actor)
    next[actor] = nil
  }
  public mutating func finished(actor: String, at now: Double, config: ParkourScheduleConfig) {
    guard now.isFinite, running.remove(actor) != nil else { return }
    next[actor] = now + interval(config.intervalSeconds)
  }
  /// An accepted request which never reached Body is retried in 30 seconds.
  public mutating func abandoned(actor: String, at now: Double) {
    guard now.isFinite, running.remove(actor) != nil else { return }
    next[actor] = now + 30
  }
}
