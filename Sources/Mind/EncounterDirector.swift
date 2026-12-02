import Core
import Foundation

/// Encounter decisions are based only on one immutable world snapshot.
public struct EncounterActor: Sendable {
  public let id: String
  public let foot: WorldPoint
  public let bodyLength: Double
  public let states: Set<String>
  public let needs: NeedsState
  public let canStalk: Bool
  public init(
    id: String, foot: WorldPoint, bodyLength: Double, states: Set<String>, needs: NeedsState,
    canStalk: Bool = false
  ) {
    self.id = id
    self.foot = foot
    self.bodyLength = bodyLength
    self.states = states
    self.needs = needs
    self.canStalk = canStalk
  }
}
public enum EncounterAction: String, CaseIterable, Sendable {
  case sleepNext, playFight, chase, stalk, groomEachOther, greeting, custom
}
public enum EncounterDecision: Equatable, Sendable {
  case attend([String])
  case interaction(EncounterAction, actors: [String], initiator: String?)
  case ignored(actors: [String], reason: String)
}
public struct EncounterCustomCandidate: Sendable {
  public let scriptID: String
  public let base: Double
  public init(scriptID: String, base: Double) {
    self.scriptID = scriptID
    self.base = base
  }
}
public struct EncounterWeight: Equatable, Sendable {
  public let action: EncounterAction
  public let initiator: String?
  public let base: Double
  public let freshness: Double
  public let perturbation: Double
  public var total: Double { base * freshness * perturbation }
}
public struct EncounterDraw: Equatable, Sendable {
  public let actors: [String]
  public let time: Double
  public let candidates: [EncounterWeight]
  public let selectedIndex: Int
  public var selected: EncounterWeight { candidates[selectedIndex] }
}
/// One director per world, with a seeded RNG, cooldown and per-pair history.
public struct EncounterDirector: Sendable {
  private struct Pending: Sendable { let start: Double }
  private var pending: [String: Pending] = [:]
  private var cooldownUntil: [String: Double] = [:]
  private var lastPerformed: [String: Double] = [:]
  private var insideRange: Set<String> = []
  private var randomState: UInt64
  public var cooldownSeconds: Double
  public private(set) var lastDraw: EncounterDraw?
  public init(seed: UInt64 = 42, cooldownSeconds: Double = 180) {
    self.randomState = seed == 0 ? 1 : seed
    self.cooldownSeconds = cooldownSeconds
  }
  private mutating func random() -> Double {
    randomState ^= randomState << 13
    randomState ^= randomState >> 7
    randomState ^= randomState << 17
    return Double(randomState >> 11) / Double(UInt64(1) << 53)
  }
  private func key(_ ids: [String]) -> String { ids.sorted().joined(separator: "\u{1f}") }
  private func historyKey(_ ids: [String], _ action: EncounterAction, scriptID: String? = nil)
    -> String
  {
    if action == .custom { return key(ids) + "\u{1f}custom\u{1f}" + (scriptID ?? "") }
    // playFight and chase are the same table row and share its freshness.
    return key(ids) + "\u{1f}" + ((action == .chase ? EncounterAction.playFight : action).rawValue)
  }
  public func baseCandidates(
    _ a: EncounterActor, _ b: EncounterActor, available: Set<EncounterAction>
  ) -> [(EncounterAction, String?, Double)] {
    let sleepingA = a.states.contains("sleep")
    let sleepingB = b.states.contains("sleep")
    var result: [(EncounterAction, String?, Double)] = []
    if sleepingA != sleepingB {
      let awake = sleepingA ? b : a
      if available.contains(.sleepNext) {
        result.append((.sleepNext, nil, (1.2 - awake.needs.energy) * (1 - 0.5 * awake.needs.play)))
      }
    } else if !sleepingA && !sleepingB {
      if available.contains(.playFight) {
        result.append((.playFight, nil, 1.2 * a.needs.play * b.needs.play))
      } else if available.contains(.chase) {
        result.append((.chase, nil, 1.2 * a.needs.play * b.needs.play))
      }
      if available.contains(.stalk) {
        if a.canStalk && a.needs.play >= 0.5 {
          result.append((.stalk, a.id, a.needs.play * (1 - b.needs.play)))
        }
        if b.canStalk && b.needs.play >= 0.5 {
          result.append((.stalk, b.id, b.needs.play * (1 - a.needs.play)))
        }
      }
      if available.contains(.groomEachOther) {
        result.append(
          (
            .groomEachOther, nil,
            (0.3 + (a.needs.social + b.needs.social) / 2)
              * (1 - 0.5 * (a.needs.play + b.needs.play) / 2)
          ))
      }
      if available.contains(.greeting) { result.append((.greeting, nil, 0.5)) }
    }
    return result
  }
  public mutating func draw(
    now: Double, _ a: EncounterActor, _ b: EncounterActor, available: Set<EncounterAction>,
    custom: [EncounterCustomCandidate] = []
  ) -> EncounterDraw? {
    let actors = [a.id, b.id].sorted()
    let candidates =
      baseCandidates(a, b, available: available)
      + custom.map { (.custom, Optional($0.scriptID), $0.base) }
    let weights = candidates.map { action, initiator, base in
      let minutes =
        lastPerformed[historyKey(actors, action, scriptID: action == .custom ? initiator : nil)].map
      { max(0, now - $0) / 60 } ?? 60
      return EncounterWeight(
        action: action, initiator: initiator, base: max(0, base),
        freshness: 1 + min(minutes / 20, 2), perturbation: 0.9 + 0.2 * random())
    }
    let total = weights.reduce(0) { $0 + $1.total }
    guard total > 0 else {
      lastDraw = nil
      return nil
    }
    let target = random() * total
    var sum = 0.0
    var selected = weights.count - 1
    for i in weights.indices {
      sum += weights[i].total
      if target < sum {
        selected = i
        break
      }
    }
    let result = EncounterDraw(
      actors: actors, time: now, candidates: weights, selectedIndex: selected)
    lastDraw = result
    return result
  }
  public mutating func evaluate(
    now: Double, _ a: EncounterActor, _ b: EncounterActor, available: Set<EncounterAction>,
    custom: [EncounterCustomCandidate] = []
  ) -> EncounterDecision {
    let ids = [a.id, b.id].sorted()
    let key = key(ids)
    guard a.id != b.id else { return .ignored(actors: ids, reason: "same actor") }
    guard a.bodyLength > 0, b.bodyLength > 0, a.bodyLength.isFinite, b.bodyLength.isFinite else {
      pending[key] = nil
      insideRange.remove(key)
      return .ignored(actors: ids, reason: "invalid body length")
    }
    let distance = hypot(a.foot.x - b.foot.x, a.foot.y - b.foot.y)
    let near = distance <= 1.5 * (a.bodyLength + b.bodyLength) / 2
    if !near { insideRange.remove(key) }
    // Once triggered, crossing away cannot silently erase an encounter.
    if !near && pending[key] == nil { return .ignored(actors: ids, reason: "distance") }
    let entered = near && insideRange.insert(key).inserted
    let forbidden = ["held", "startled", "hiding", "eating", "joint", "parkour"]
    for state in forbidden where a.states.contains(state) || b.states.contains(state) {
      pending[key] = nil
      return .ignored(actors: ids, reason: state)
    }
    guard now >= cooldownUntil[key, default: 0] else {
      pending[key] = nil
      return .ignored(actors: ids, reason: "cooldown")
    }
    guard let attention = pending[key] else {
      guard entered else { return .ignored(actors: ids, reason: "already within range") }
      pending[key] = Pending(start: now)
      return .attend(ids)
    }
    guard now - attention.start >= 3 else { return .ignored(actors: ids, reason: "attending") }
    pending[key] = nil
    guard let draw = draw(now: now, a, b, available: available, custom: custom) else {
      let bothAsleep = a.states.contains("sleep") && b.states.contains("sleep")
      return .ignored(actors: ids, reason: bothAsleep ? "both asleep" : "no matching capability")
    }
    return .interaction(draw.selected.action, actors: ids, initiator: draw.selected.initiator)
  }
  /// Reservation starts the cooldown; it does not claim a performance.
  public mutating func committed(actors: [String], at now: Double) {
    cooldownUntil[key(actors)] = now + cooldownSeconds
  }
  /// Only a completed combination resets its freshness.
  public mutating func performed(
    actors: [String], action: EncounterAction, scriptID: String? = nil, at now: Double
  ) {
    lastPerformed[historyKey(actors, action, scriptID: scriptID)] = now
  }
}
