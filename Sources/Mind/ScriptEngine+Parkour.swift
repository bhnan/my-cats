import Core
import Foundation

extension ScriptEngine {
  /// Parkour can yield lower-priority autonomous, object and toy activity,
  /// but not a reaction, a social reservation, or an unfinished cleanup.
  public func canRequestParkour(actor: String) -> Bool {
    guard !handling.contains(actor), !parkourRecovery.contains(actor),
      !socialReserved.contains(actor),
      pending[actor] == nil || pending[actor]?.hasPrefix("__attention_") == true
    else { return false }
    guard let run = active[actor] else { return true }
    if run.cancelling { return run.pendingReaction?.hasPrefix("__attention_") == true }
    return [.autonomous, .object, .toy].contains(run.script.kind)
      || run.script.id.hasPrefix("__attention_")
  }
  /// Schedule a validated parkour plan as ordinary, feedback-driven Body work.
  /// Screen/platform monitoring belongs to the host, not this pure scheduler.
  @discardableResult public func requestParkour(
    actor: MindActor, plan: ParkourPlan, trigger: ParkourTrigger, at now: Double
  ) -> Bool {
    guard canRequestParkour(actor: actor.id), actor.state != "sleep",
      actor.states.isDisjoint(with: ["held", "eating", "startled", "hiding", "parkour", "joint"]),
      ["zoom.in", "move.sprint", "zoom.out"].allSatisfy(actor.capabilities.contains),
      trigger == .quickAction || (actor.needs?.energy ?? 0) >= 0.4
    else { return false }
    var steps: [ScriptStep] = []
    for instruction in plan.instructions(
      startFacing: actor.facing, canSkid: actor.capabilities.contains("move.skid"))
    {
      switch instruction {
      case .play(let capability):
        steps.append(.init(kind: .play, value: capability, count: 1))
      case .sprint(let to):
        steps.append(.init(kind: .goto, point: to, timeoutSec: 120, gait: "sprint"))
      case .jump(let to):
        guard actor.capabilities.contains("move.jump") else { return false }
        steps.append(.init(kind: .goto, point: to, timeoutSec: 120, gait: "parkourJump"))
      }
    }
    let id = "__parkour_" + actor.id
    let script = ScriptDefinition(
      format: "mycats.scripts/2", id: id, kind: .toy,
      cast: ["cat": ScriptCast()], score: .init(weight: 1), steps: steps)
    scripts.removeAll { $0.id == id }
    scripts.append(script)
    if let run = active[actor.id] {
      run.cancel(reaction: id, preserveSleep: false)
    } else {
      pending[actor.id] = id
    }
    log(now, actor.id, id, "parkour queued trigger=\(trigger) platforms=\(plan.platforms)")
    return true
  }
}
