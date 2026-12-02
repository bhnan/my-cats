import Foundation
import PetPackKit

/// Per-character v2 personality input. Rates are per minute except fear decay.
public struct NeedsParameters: Codable, Equatable, Sendable {
  public struct Energy: Codable, Equatable, Sendable {
    public var initial: Double
    public var riseSleepingPerMin: Double
    /// Baseline awake drain; nil preserves older personality packages.
    public var awakeFallPerMin: Double?
    public var fallPerMin: [String: Double]
  }
  public struct Play: Codable, Equatable, Sendable {
    public var initial: Double
    public var risePerMin: Double
    public var riseToyOrCursorVisiblePerMin: Double
    public var fallAfter: [String: Double]
  }
  public struct Hunger: Codable, Equatable, Sendable {
    public var initial: Double
    public var risePerMin: Double
    public var fallPerTreat: Double
  }
  public struct Social: Codable, Equatable, Sendable {
    public var initial: Double
    public var riseAlonePerMin: Double
    public var fallAfterSocial: Double
  }
  public struct Fear: Codable, Equatable, Sendable {
    public var initial: Double
    public var decayPerSec: Double
    public var heldDecayPerSec: Double
  }
  public struct Drives: Codable, Equatable, Sendable {
    public var energy: Energy
    public var play: Play
    public var hunger: Hunger
    public var social: Social
    public var fear: Fear
  }
  public var drives: Drives
  public var liftFear: Double?
  public var liftPlayBoost: Double?
  public struct GroomRhythm: Codable, Equatable, Sendable {
    public var durationSec: [Double]
    public var intervalMin: [Double]
  }
  public struct SleepRhythm: Codable, Equatable, Sendable {
    public var durationMin: [Double]
  }
  public var groom: GroomRhythm?
  public var sleep: SleepRhythm?

  public static func fromPersonality(
    _ personality: [String: PackJSON], defaults: [String: PackJSON] = [:]
  ) throws -> Self {
    func merge(_ base: [String: PackJSON], _ overrides: [String: PackJSON]) -> [String: PackJSON] {
      var result = base
      for (key, value) in overrides {
        if case .object(let next) = value, case .object(let previous) = result[key] {
          result[key] = .object(merge(previous, next))
        } else {
          result[key] = value
        }
      }
      return result
    }
    let data = try JSONEncoder().encode(merge(defaults, personality))
    return try JSONDecoder().decode(Self.self, from: data)
  }
}

public struct NeedsState: Equatable, Sendable {
  public var energy: Double
  public var play: Double
  public var hunger: Double
  public var social: Double
  public var fear: Double
  private static func clamp(_ v: Double) -> Double { min(1, max(0, v)) }
  public init(parameters p: NeedsParameters) {
    energy = Self.clamp(p.drives.energy.initial)
    play = Self.clamp(p.drives.play.initial)
    hunger = Self.clamp(p.drives.hunger.initial)
    social = Self.clamp(p.drives.social.initial)
    fear = Self.clamp(p.drives.fear.initial)
  }
  public enum Activity: String, Sendable { case idle, walk, run, play, parkour, sleeping }
  /// Apply actual elapsed time, never timer callback counts. The caller supplies
  /// observation from the current world snapshot.
  public mutating func advance(
    seconds: Double, parameters p: NeedsParameters, activity: Activity,
    awake: Bool, toyOrCursorVisible: Bool, alone: Bool, held: Bool
  ) {
    guard seconds.isFinite, seconds > 0 else { return }
    let minutes = seconds / 60
    if activity == .sleeping {
      energy = Self.clamp(energy + p.drives.energy.riseSleepingPerMin * minutes)
    } else if awake {
      let energyParameters = p.drives.energy
      let oldIdle = energyParameters.fallPerMin["idle"] ?? 0
      let priorActivityRate = energyParameters.fallPerMin[activity.rawValue] ?? oldIdle
      let rate: Double
      if let baseline = energyParameters.awakeFallPerMin {
        rate = max(0, baseline) + max(0, priorActivityRate - oldIdle)
      } else {
        // Old packs used absolute activity rates; retain their semantics.
        rate = energyParameters.fallPerMin[activity.rawValue] ?? 0
      }
      energy = Self.clamp(energy - rate * minutes)
    }
    if awake {
      let rate =
        toyOrCursorVisible ? p.drives.play.riseToyOrCursorVisiblePerMin : p.drives.play.risePerMin
      play = Self.clamp(play + rate * minutes)
    }
    hunger = Self.clamp(hunger + p.drives.hunger.risePerMin * minutes)
    if alone { social = Self.clamp(social + p.drives.social.riseAlonePerMin * minutes) }
    let fearRate = held ? p.drives.fear.heldDecayPerSec : p.drives.fear.decayPerSec
    fear = Self.clamp(fear - fearRate * seconds)
  }
  public enum Event: Sendable {
    case finishedPlay(String)
    case socialCompleted, ateTreat, lifted
    case startled(Double)
  }
  public mutating func apply(_ event: Event, parameters p: NeedsParameters) {
    switch event {
    case .finishedPlay(let kind): play = Self.clamp(play - (p.drives.play.fallAfter[kind] ?? 0))
    case .socialCompleted: social = Self.clamp(social - p.drives.social.fallAfterSocial)
    case .ateTreat: hunger = Self.clamp(hunger - p.drives.hunger.fallPerTreat)
    case .lifted:
      fear = Self.clamp(fear + (p.liftFear ?? 0))
      play = Self.clamp(play + (p.liftPlayBoost ?? 0))
    case .startled(let amount): if amount.isFinite { fear = Self.clamp(fear + max(0, amount)) }
    }
  }
  public func value(named name: String) -> Double? {
    switch name {
    case "energy": return energy
    case "play": return play
    case "hunger": return hunger
    case "social": return social
    case "fear": return fear
    default: return nil
    }
  }
  public enum Category: Sendable { case sleep, toy, eat, social, hide, neutral }
  public func coefficient(for category: Category) -> Double {
    switch category {
    case .sleep: return 1 - energy
    case .toy: return play * energy
    case .eat: return hunger
    case .social: return social
    case .hide: return fear
    case .neutral: return 0.5
    }
  }
  public func eligible(for category: Category) -> Bool { coefficient(for: category) >= 0.15 }
}

/// Need multiplier for a script. Reactions bypass autonomous need selection.
public enum NeedScoring {
  public static func category(scriptID: String, kind: ScriptDefinition.Kind) -> NeedsState.Category
  {
    if scriptID == "folder_nap" || scriptID == "sleep" { return .sleep }
    if kind == .toy || scriptID == "parkour" || scriptID == "stalk" { return .toy }
    if scriptID == "eat" || scriptID == "beg" { return .eat }
    if kind == .social { return .social }
    if scriptID == "hide" || scriptID == "cower" { return .hide }
    return .neutral
  }
  public static func factor(script: ScriptDefinition, needs: NeedsState?) -> Double? {
    guard let needs else { return 1 }  // Existing v1 characters keep their compatibility behavior.
    let value = needs.coefficient(for: category(scriptID: script.id, kind: script.kind))
    return value >= 0.15 ? value : nil
  }
}
