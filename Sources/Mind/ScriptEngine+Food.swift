import Core
import Foundation

extension ScriptEngine {
  public func cancelFood(actor: String, at time: Double, reason: String) {
    let id = "__food_" + actor
    if pending[actor] == id { pending.removeValue(forKey: actor) }
    guard let run = active[actor] else { return }
    if run.pendingReaction == id { run.pendingReaction = nil }
    if run.script.id == id {
      run.cancel(reaction: nil, preserveSleep: false)
      log(time, actor, id, "food invalidated: \(reason)")
    }
  }
  /// Uses the engine's seeded generator for a reproducible optional bat.
  public func rollFoodBat(chance: Double) -> Bool {
    guard chance.isFinite, chance > 0 else { return false }
    return rng.next() < min(1, chance)
  }
  /// An acknowledged food claim reserves one actor at food priority. A reaction
  /// can still preempt it; a currently playing joint action cannot.
  @discardableResult public func requestFood(
    actor: MindActor, treat: Int, target: WorldPoint, gait: String,
    facing: Facing? = nil, duration: Double, batBefore: Bool = false,
    targetAfterBat: WorldPoint? = nil, at now: Double
  ) -> Bool {
    guard !handling.contains(actor.id), actor.state != "sleep", treat > 0, duration.isFinite,
      duration > 0,
      ["eat.in", "eat.loop", "eat.out"].allSatisfy({ actor.capabilities.contains($0) }),
      pending[actor.id] == nil
    else { return false }
    if let run = active[actor.id],
      run.script.kind == .reaction && !run.script.id.hasPrefix("__attention_")
    {
      return false
    }
    if socialReserved.contains(actor.id) {
      if let run = socialRun {
        guard run.interrupt(reason: "preempted by food actor=\(actor.id)", at: now) else {
          return false
        }
      } else {
        socialPending = nil
        socialReserved = []
        socialID = nil
      }
    }
    let id = "__food_" + actor.id
    var steps: [ScriptStep] = []
    if actor.capabilities.contains("sniff.air") {
      steps.append(.init(kind: .play, value: "sniff.air", count: 1))
    }
    steps.append(.init(kind: .goto, point: target, timeoutSec: 240, gait: gait))
    if let facing { steps.append(.init(kind: .face, value: facing.rawValue)) }
    if batBefore, actor.capabilities.contains("play.strike.forward"), let targetAfterBat {
      steps.append(.init(kind: .play, value: "play.strike.forward", count: 1))
      steps.append(.init(kind: .strike, value: "food:" + String(treat)))
      steps.append(.init(kind: .goto, point: targetAfterBat, timeoutSec: 240, gait: gait))
    }
    steps.append(.init(kind: .play, value: "eat.in", count: 1))
    steps.append(.init(kind: .consume, value: String(treat), durationSec: duration))
    steps.append(.init(kind: .play, value: "eat.out", count: 1))
    let script = ScriptDefinition(
      format: "mycats.scripts/2", id: id, kind: .reaction,
      cast: ["cat": ScriptCast()], score: .init(weight: 1), steps: steps)
    scripts.removeAll { $0.id == id }
    scripts.append(script)
    if let run = active[actor.id] {
      run.cancel(reaction: id, preserveSleep: false)
      log(now, actor.id, run.script.id, "preempted by food")
    } else {
      pending[actor.id] = id
    }
    return true
  }
  /// Begging is a food-purpose reaction, not a synthetic mouse click. It may
  /// preempt autonomous work but never takes a cat away from another reaction
  /// or a joint reservation.
  @discardableResult public func requestBeg(actor: MindActor, cursor: WorldPoint, at now: Double)
    -> Bool
  {
    guard actor.state != "sleep", actor.capabilities.contains("beg"),
      actor.bodyLength > 0, cursor.x.isFinite, cursor.y.isFinite,
      !handling.contains(actor.id), !socialReserved.contains(actor.id), pending[actor.id] == nil
    else { return false }
    if let run = active[actor.id], run.script.kind != .autonomous { return false }
    let area = actor.movementBounds ?? bounds
    let target = WorldPoint(
      x: min(area.maxX, max(area.minX, cursor.x)),
      y: min(area.maxY, max(area.minY, cursor.y - actor.bodyLength)))
    let id = "__food_beg_" + actor.id
    let script = ScriptDefinition(
      format: "mycats.scripts/2", id: id, kind: .reaction,
      cast: ["cat": ScriptCast()], score: .init(weight: 1),
      steps: [
        .init(kind: .goto, point: target, timeoutSec: 240, gait: "walk"),
        .init(kind: .play, value: "beg", count: 1),
      ])
    scripts.removeAll { $0.id == id }
    scripts.append(script)
    if let run = active[actor.id] {
      run.cancel(reaction: id, preserveSleep: false)
      log(now, actor.id, run.script.id, "preempted by begging")
    } else {
      pending[actor.id] = id
    }
    return true
  }
}
