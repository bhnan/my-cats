import Core
import Foundation

extension ScriptEngine {
  /// Platform loss is an emergency Body operation, not an ordinary transition.
  /// Suppress scheduler commands until the host reports the fall has landed.
  public func beginParkourRecovery(actor: String, at now: Double) {
    if active[actor]?.script.id.hasPrefix("__parkour_") == true { active[actor] = nil }
    if pending[actor]?.hasPrefix("__parkour_") == true { pending[actor] = nil }
    parkourRecovery.insert(actor)
    log(now, actor, "__parkour_recovery", "platform lost, emergency fall")
  }
  public func endParkourRecovery(actor: String, at now: Double) {
    if parkourRecovery.remove(actor) != nil {
      log(now, actor, "__parkour_recovery", "landed")
    }
  }
  /// The host owns physical cleanup and starts the authored entry transition
  /// after this reservation succeeds. A joint playback must finish first.
  @discardableResult public func beginHandling(actor: String, at now: Double) -> Bool {
    if parkourRecovery.remove(actor) != nil {
      log(now, actor, "__parkour_recovery", "preempted by handling")
    }
    guard !handling.contains(actor) else { return true }
    if socialReserved.contains(actor) {
      if let run = socialRun {
        guard let cleanup = run.interruptForHandling(actor: actor, at: now) else { return false }
        handlingCleanup[actor] = cleanup
        socialReserved.remove(actor)
      } else {
        socialPending = nil
        socialReserved = []
        socialID = nil
      }
    }
    if let run = active.removeValue(forKey: actor) {
      // Handling immediately takes over the current pose; delayed onCancel
      // would issue obsolete pose paths after release and delay autonomy.
      log(now, actor, run.script.id, "preempted by handling")
    }
    pending[actor] = nil
    pendingObject[actor] = nil
    petting.remove(actor)
    handling.insert(actor)
    log(now, actor, "__handling", "start")
    return true
  }
  public func endHandling(actor: String, lifted: Bool, at now: Double) {
    guard handling.remove(actor) != nil else { return }
    if lifted { needsTracker.apply(.lifted, to: actor) }
    if let cleanup = handlingCleanup.removeValue(forKey: actor), !cleanup.isEmpty {
      let id = "__handling_cleanup_" + actor
      let script = ScriptDefinition(
        id: id, kind: .reaction, cast: ["cat": ScriptCast()],
        score: .init(weight: 1), steps: cleanup)
      scripts.removeAll { $0.id == id }
      scripts.append(script)
      pending[actor] = id
    }
    log(now, actor, "__handling", "end")
  }
  /// Higher-priority threat response, with an explicit refuge selected from
  /// the immutable world model. A running joint action remains indivisible.
  @discardableResult public func requestStartle(
    actor: MindActor, refuge: WorldPoint,
    fearIncrement: Double, at now: Double
  ) -> Bool {
    guard !handling.contains(actor.id), fearIncrement.isFinite, fearIncrement > 0,
      actor.capabilities.contains("fear.startle"),
      pending[actor.id] == nil || pending[actor.id]?.hasPrefix("__handling_cleanup_") == true
    else { return false }
    if socialReserved.contains(actor.id) {
      if let run = socialRun {
        guard run.interrupt(reason: "preempted by startle actor=\(actor.id)", at: now) else {
          return false
        }
      } else {
        socialPending = nil
        socialReserved = []
        socialID = nil
      }
    }
    let queuedCleanup = pending[actor.id]?.hasPrefix("__handling_cleanup_") == true
    let activeCleanup = active[actor.id]?.script.id.hasPrefix("__handling_cleanup_") == true
    let gait = actor.capabilities.contains("move.run") ? "run" : "walk"
    var steps: [ScriptStep] = [
      .init(kind: .play, value: "fear.startle", count: 1),
      .init(kind: .goto, point: refuge, timeoutSec: 120, gait: gait),
    ]
    if ["fear.cower.in", "fear.cower.loop", "fear.cower.out"].allSatisfy(
      actor.capabilities.contains)
    {
      steps += [
        .init(kind: .play, value: "fear.cower.in", count: 1),
        .init(kind: .play, value: "fear.cower.loop", until: "fearBelow", timeoutSec: 120),
        .init(kind: .play, value: "fear.cower.out", count: 1),
      ]
    } else {
      steps.append(.init(kind: .pose, value: "rest"))
    }
    let id = "__startle_" + actor.id
    let script = ScriptDefinition(
      format: "mycats.scripts/2", id: id, kind: .reaction,
      cast: ["cat": ScriptCast()], score: .init(weight: 1), steps: steps)
    scripts.removeAll { $0.id == id }
    scripts.append(script)
    if queuedCleanup || activeCleanup {
      afterHandlingCleanup[actor.id] = id
    } else if let run = active[actor.id] {
      if run.cancelling {
        run.pendingReaction = id
      } else {
        run.cancel(reaction: id, preserveSleep: false)
      }
    } else {
      pending[actor.id] = id
    }
    needsTracker.apply(.startled(fearIncrement), to: actor.id)
    log(now, actor.id, id, "startle refuge=\(refuge)")
    return true
  }
  /// An escape follows any mandatory deferred social cleanup, and uses a
  /// horizontal route away from the releasing pointer.
  @discardableResult public func requestEscapeRun(
    actor: MindActor, from threat: WorldPoint, at now: Double
  ) -> Bool {
    guard !handling.contains(actor.id), actor.bodyLength > 0,
      threat.x.isFinite, threat.y.isFinite
    else { return false }
    let area = actor.movementBounds ?? bounds
    let sign = actor.foot.x < threat.x ? -1.0 : 1.0
    var x = min(area.maxX, max(area.minX, actor.foot.x + sign * 3 * actor.bodyLength))
    if abs(x - actor.foot.x) < actor.bodyLength * 0.5 {
      x = min(area.maxX, max(area.minX, actor.foot.x - sign * 3 * actor.bodyLength))
    }
    guard abs(x - actor.foot.x) > 1 else { return false }
    let gait = actor.capabilities.contains("move.run") ? "run" : "walk"
    let id = "__escape_" + actor.id
    let script = ScriptDefinition(
      format: "mycats.scripts/2", id: id, kind: .reaction,
      cast: ["cat": ScriptCast()], score: .init(weight: 1),
      steps: [.init(kind: .goto, point: .init(x: x, y: actor.foot.y), timeoutSec: 120, gait: gait)])
    scripts.removeAll { $0.id == id }
    scripts.append(script)
    if let pendingID = pending[actor.id] {
      guard pendingID.hasPrefix("__handling_cleanup_") else { return false }
      afterHandlingCleanup[actor.id] = id
    } else if let run = active[actor.id] {
      if run.script.id.hasPrefix("__handling_cleanup_") {
        afterHandlingCleanup[actor.id] = id
      } else if run.cancelling {
        run.pendingReaction = id
      } else {
        return false
      }
    } else {
      pending[actor.id] = id
    }
    log(now, actor.id, id, "escape run queued")
    return true
  }
  public func react(_ gesture: GestureEvent, at time: Double, actors: [MindActor]) {
    let id: String
    let name: String
    switch gesture {
    case .tap(let x):
      id = x
      name = "tap"
    case .petStart(let x):
      id = x
      name = "pet"
      if !handling.contains(x) { petting.insert(x) }
    case .petEnd(let x):
      petting.remove(x)
      return
    }
    guard !handling.contains(id), let actor = actors.first(where: { $0.id == id }),
      let script = scripts.first(where: { $0.id == name && $0.kind == .reaction }),
      matches(script, actor, time, ignoreCooldown: true)
    else { return }
    if socialReserved.contains(id) {
      if let run = socialRun {
        guard run.interrupt(reason: "preempted by \(name) actor=\(id)", at: time) else { return }
        pending[id] = name
        return
      }
      // Preparation may be interrupted, but no role may remain half-reserved.
      socialPending = nil
      socialReserved = []
      socialID = nil
    }
    if let run = active[id] {
      if run.script.kind == .reaction && !run.script.id.hasPrefix("__food_") { return }
      let sleeping = name == "pet" && actor.state == "sleep"
      run.cancel(reaction: name, preserveSleep: sleeping)
      log(time, id, run.script.id, "preempted by \(name)")
    } else {
      pending[id] = name
    }
  }
}
