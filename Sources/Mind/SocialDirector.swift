import Foundation

public struct SocialSelection: Equatable, Sendable {
  public let scriptID: String
  public let cast: [String: String]
}

/// Pure selection layer. The owner must atomically reserve both actors before
/// calling `committed`; a failed reservation must not update history.
public struct SocialDirector {
  private var randomState: UInt64
  private var lastStarted: [String: Double] = [:]
  public private(set) var nextCheck: Double
  public init(seed: UInt64, now: Double = 0) {
    randomState = seed == 0 ? 1 : seed
    nextCheck = now + 120
    nextCheck = now + 120 + random() * 120
  }
  private mutating func random() -> Double {
    randomState ^= randomState << 13
    randomState ^= randomState >> 7
    randomState ^= randomState << 17
    return Double(randomState >> 11) / Double(UInt64(1) << 53)
  }
  private func key(_ id: String, _ cast: [String: String]) -> String {
    id + "\u{1f}" + cast.values.sorted().joined(separator: "\u{1f}")
  }
  public mutating func select(
    now: Double, scripts: [ScriptDefinition], actors: [MindActor], pairs: [SocialPair],
    eligible: Set<String>, trigger: String? = nil,
    prepareSeconds: ((ScriptDefinition, [String: String]) -> Double?)? = nil
  ) -> SocialSelection? {
    if trigger == nil {
      guard now >= nextCheck else { return nil }
      nextCheck = now + 120 + random() * 120
    }
    var best: SocialSelection?
    var bestScore = -Double.infinity
    let byID = Dictionary(uniqueKeysWithValues: actors.map { ($0.id, $0) })
    for script in scripts where script.kind == .social && (trigger == nil || script.id == trigger) {
      for cast in SocialMatching.assignments(
        script: script, actors: actors, pairs: pairs, eligible: eligible)
      {
        let last = lastStarted[key(script.id, cast)]
        if trigger == nil, let last, now - last < script.score.cooldownMin * 60 { continue }
        let freshness =
          last.map { 1 + max(0, now - $0) / 600 * script.score.novelty }
          ?? (10 * script.score.novelty)
        let factors = cast.values.map { max(0, byID[$0]?.personality[script.id] ?? 1) }
        let personality = sqrt(factors.reduce(1, *))
        let selected = cast.values.compactMap { byID[$0] }
        guard selected.count == 2 else { continue }
        let needFactors = selected.compactMap {
          NeedScoring.factor(script: script, needs: $0.needs)
        }
        guard needFactors.count == selected.count else { continue }
        let need = sqrt(needFactors.reduce(1, *))
        let meanLength = (selected[0].bodyLength + selected[1].bodyLength) / 2
        guard meanLength.isFinite, meanLength > 0 else { continue }
        let distance =
          hypot(selected[0].foot.x - selected[1].foot.x, selected[0].foot.y - selected[1].foot.y)
          / meanLength
        var distanceFactor = 1 / (1 + distance * script.score.distance)
        if let prepareSeconds {
          guard let seconds = prepareSeconds(script, cast), seconds.isFinite, seconds >= 0 else {
            continue
          }
          // Bounded cost keeps never-seen interactions competitive.
          distanceFactor *= 1 / (1 + min(90, seconds) / 30)
        }
        let score =
          script.score.weight * freshness * distanceFactor * personality * need
          * (0.9 + random() * 0.2)
        if score > bestScore {
          bestScore = score
          best = SocialSelection(scriptID: script.id, cast: cast)
        }
      }
    }
    return best
  }
  public mutating func committed(_ selection: SocialSelection, at time: Double) {
    lastStarted[key(selection.scriptID, selection.cast)] = time
  }
}
