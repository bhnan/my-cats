import Core
import Foundation

extension ScriptEngine {
  /// Schedule an observed attention event at a safe autonomous interruption.
  @discardableResult public func requestAttention(
    actor: MindActor, target: WorldPoint, source: String, at now: Double, approach: Bool = false
  ) -> Bool {
    guard !handling.contains(actor.id), actor.state != "sleep", actor.states.contains("sitting"),
      !socialReserved.contains(actor.id), pending[actor.id] == nil,
      now - lastAttention[actor.id, default: -.infinity] >= 8,
      source != "cursor" || now - lastCursorAttention[actor.id, default: -.infinity] >= 30
    else { return false }
    if let run = active[actor.id],
      ![.autonomous, .object].contains(run.script.kind) || run.cancelling
        || ["sleep", "groom", "eat"].contains(where: { run.script.id.contains($0) })
    {
      return false
    }
    let id = "__attention_" + actor.id
    let direction = target.x < actor.foot.x ? "left" : "right"
    var steps = [ScriptStep(kind: .attend, value: direction, timeoutSec: 30)]
    if approach {
      let b = actor.movementBounds ?? bounds
      let point = WorldPoint(
        x: min(b.maxX, max(b.minX, target.x)), y: min(b.maxY, max(b.minY, target.y)))
      steps.append(ScriptStep(kind: .goto, point: point, timeoutSec: 240))
    }
    let script = ScriptDefinition(
      format: "mycats.scripts/2", id: id, kind: .reaction,
      cast: ["cat": ScriptCast()], score: ScriptScore(weight: 1), steps: steps)
    scripts.removeAll { $0.id == id }
    scripts.append(script)
    if let run = active[actor.id] {
      run.cancel(reaction: id, preserveSleep: false)
    } else {
      pending[actor.id] = id
    }
    lastAttention[actor.id] = now
    if source == "cursor" { lastCursorAttention[actor.id] = now }
    log(now, actor.id, id, "attention source=" + source)
    return true
  }
}
