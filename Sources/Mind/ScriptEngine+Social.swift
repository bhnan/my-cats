import Core
import Foundation

extension ScriptEngine {
  /// Atomically reserve both slots or make no changes. Autonomous cleanup runs
  /// before execution, except required sleepers keep their existing pose.
  @discardableResult public func beginSocial(
    _ script: ScriptDefinition, cast: [String: String], at now: Double, actors: [MindActor],
    pairs: [SocialPair], estimates: [String: Double] = [:], trigger: String? = nil
  ) -> Bool {
    guard socialID == nil, Set(cast.values).count == 2 else { return false }
    let ids = Set(cast.values)
    func canYield(_ id: String) -> Bool {
      guard !handling.contains(id) else { return false }
      if let queued = pending[id], !queued.hasPrefix("__attention_") {
        guard let kind = scripts.first(where: { $0.id == queued })?.kind,
          [.autonomous, .object, .toy].contains(kind)
        else { return false }
      }
      guard let run = active[id] else { return true }
      let allowed =
        [.autonomous, .object, .toy].contains(run.script.kind)
        || run.script.id.hasPrefix("__attention_")
      if !allowed { return false }
      // A prior cancellation may already have issued a wake/pose cleanup.
      // Reserving its currently-sleeping actor before cleanup completes can
      // invalidate a sleep-dependent joint entry underneath the new script.
      // Retry selection from a fresh snapshot once cleanup has finished.
      if run.cancelling { return false }
      return true
    }
    let eligible = Set(actors.filter { canYield($0.id) }.map(\.id))
    guard ids.isSubset(of: eligible),
      SocialMatching.assignments(
        script: script, actors: actors, pairs: pairs, eligible: eligible, trigger: trigger
      )
      .contains(where: { $0 == cast }), SocialExecution(script: script, cast: cast) != nil
    else { return false }
    socialReserved = ids
    socialID = script.id
    socialPending = (
      script, cast, estimates,
      Dictionary(uniqueKeysWithValues: actors.map { ($0.id, $0.capabilities) })
    )
    for (slot, id) in cast {
      if pending[id] != nil {
        pending[id] = nil
        pendingObject[id] = nil
      }
      guard let old = active[id], let actor = actors.first(where: { $0.id == id }) else { continue }
      let required = script.when.all + (script.when.actors?[slot] ?? [])
      let preserve = required.contains("sleep") && actor.states.contains("sleep")
      old.pendingReaction = nil
      old.cancel(reaction: nil, preserveSleep: preserve, preserveMovementPose: true)
      log(now, id, old.script.id, "preempted by social \(script.id)")
    }
    return true
  }
  /// A brief social lie-down is not a completed autonomous nap.
  func finishSocialSleepIfDue(actor: String, now: Double) {
    if let deadline = sleepDeadline[actor], deadline <= now {
      sleepDeadline[actor] = nil
      nextSleep[actor] = now + 40 * 60
    }
  }
  public func deliverSocial(_ items: [MindFeedback]) { socialRun?.deliver(items) }
  /// Called by the host once per engine cycle; unlike the single-actor bridge,
  /// a joint command explicitly identifies both actors.
  public func tickSocial(at now: Double, actors: [MindActor] = []) -> [SocialCommand] {
    guard let run = socialRun else { return [] }
    let commands = run.tick(at: now)
    if run.status == .completed || run.status == .cancelled {
      for id in socialReserved {
        log(now, id, run.script.id, run.status == .completed ? "complete" : "cancelled")
        if run.status == .completed {
          needsTracker.apply(.socialCompleted, to: id)
          if run.script.id == "play_fight" {
            needsTracker.apply(.finishedPlay("playfight"), to: id)
          } else if run.script.id == "stalk_social", run.cast["a"] == id {
            needsTracker.apply(.finishedPlay("stalk"), to: id)
          }
        }
        if run.status == .cancelled, let reason = run.failure {
          log(now, id, run.script.id, "cancel reason: " + reason)
        }
        // A finished social interaction may intentionally leave actors asleep.
        // Continue sleep rather than immediately selecting an activity that wakes them.
        if run.status == .completed, pending[id] == nil,
          let actor = actors.first(where: { $0.id == id }), actor.state == "sleep",
          scripts.contains(where: { $0.id == "sleep" && $0.kind == .autonomous })
        {
          if actor.needs == nil || (sleepDeadline[id].map { $0 > now } ?? false)
            || ((actor.needs?.energy ?? 1) <= 0.4 && now >= nextSleep[id, default: -.infinity])
          {
            pending[id] = "sleep"
          } else {
            // A brief social lie-down is not a full autonomous sleep. Do not
            // postpone the next genuine sleep unless its existing deadline
            // actually finished during the joint activity.
            finishSocialSleepIfDue(actor: id, now: now)
            pending[id] = "idle"
          }
        }
      }
      socialReserved = []
      socialID = nil
      socialRun = nil
    }
    return commands
  }
}
