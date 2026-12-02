import Core
import Foundation

/// Capabilities supplied by the pair package for exactly these two actors.
public struct SocialPair: Sendable {
  public var actors: Set<String>
  public var capabilities: Set<String>
  /// Capabilities for which both actors are already at the authored entrance.
  public var positioned: Set<String>
  public init(actors: Set<String>, capabilities: Set<String>, positioned: Set<String> = []) {
    self.actors = actors
    self.capabilities = capabilities
    self.positioned = positioned
  }
}

public enum SocialMatching {
  /// Enumerates slot assignments without reserving anything. `eligible` must
  /// be a single world snapshot: unreserved or running autonomous only.
  public static func assignments(
    script: ScriptDefinition, actors: [MindActor], pairs: [SocialPair], eligible: Set<String>,
    trigger: String? = nil
  ) -> [[String: String]] {
    guard script.kind == .social || script.when.trigger == "encounter", script.cast.count == 2,
      !script.unavailableInN4
    else {
      return []
    }
    let slots = script.cast.keys.sorted()
    var result: [[String: String]] = []
    for a in actors where eligible.contains(a.id) {
      for b in actors where b.id != a.id && eligible.contains(b.id) {
        let selected = [slots[0]: a, slots[1]: b]
        let relation = pairs.first { $0.actors == Set([a.id, b.id]) }
        func foodClaimsAvailable(_ steps: [ScriptStep], inherited: String? = nil) -> Bool {
          steps.allSatisfy { step in
            let slot = step.actor ?? inherited
            let requiresFood =
              step.kind == .consume || (step.kind == .goto && step.value == "treat")
            if requiresFood && (slot == nil || selected[slot!]?.claimedFood == nil) { return false }
            return foodClaimsAvailable(step.steps ?? [], inherited: slot)
          }
        }
        var valid = foodClaimsAvailable(script.steps) && foodClaimsAvailable(script.onCancel ?? [])
        if let entrance = script.when.pairEntry, relation?.positioned.contains(entrance) != true {
          valid = false
        }
        for slot in slots {
          guard let actor = selected[slot], let cast = script.cast[slot] else {
            valid = false
            break
          }
          if let other = cast.pairWith, other == slot || selected[other] == nil || relation == nil {
            valid = false
            break
          }
          let single = Set(cast.needs.filter { !$0.hasPrefix("joint.") })
          let joint = Set(cast.needs.filter { $0.hasPrefix("joint.") })
          guard single.isSubset(of: actor.capabilities), Set(cast.tags).isSubset(of: actor.tags),
            joint.isEmpty || (relation != nil && joint.isSubset(of: relation!.capabilities))
          else {
            valid = false
            break
          }
          if !script.when.matches(actor: actor, trigger: trigger) { valid = false }
          let required = script.when.all + (script.when.actors?[slot] ?? [])
          if !required.allSatisfy({ $0 == "idle" || actor.states.contains($0) })
            || (script.when.notActors?[slot] ?? []).contains(where: {
              $0 == "idle" || actor.states.contains($0)
            })
          {
            valid = false
            break
          }
        }
        if let limit = script.when.maxDistanceBodies {
          let length = (a.bodyLength + b.bodyLength) / 2
          if !length.isFinite || length <= 0
            || hypot(a.foot.x - b.foot.x, a.foot.y - b.foot.y) > limit * length
          {
            valid = false
          }
        }
        if valid { result.append([slots[0]: a.id, slots[1]: b.id]) }
      }
    }
    return result
  }
}
