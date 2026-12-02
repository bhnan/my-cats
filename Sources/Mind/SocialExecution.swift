import Foundation

public enum SocialAction: Equatable, Sendable {
  case step(ScriptStep)
  case cancel
}
public struct SocialCommand: Equatable, Sendable {
  public let token: Int
  /// A joint step is addressed to both actors; ordinary steps to one.
  public let actors: [String]
  public let action: SocialAction
}
public enum SocialStatus: Equatable, Sendable { case running, cleaning, completed, cancelled }
private final class SocialNode {
  let step: ScriptStep
  var started: Double?, duration: Double?, children: [SocialNode]?, index = 0, iterations = 0,
    token: Int?, barrier: String?, done = false
  init(_ step: ScriptStep) { self.step = step }
}

/// Generic multi-actor step execution. The host owns atomic reservations,
/// translates symbolic actions into body/stage commands, and supplies feedback.
public final class SocialExecution {
  public let script: ScriptDefinition, cast: [String: String]
  public private(set) var status: SocialStatus = .running
  public private(set) var failure: String?
  private var roots: [SocialNode], index = 0, nextToken = 0, feedback: [Int: Bool] = [:]
  private var arrived: [String: Set<String>] = [:], released: Set<String> = [],
    barrierCount: [String: Int] = [:]
  private var cancelSent = false, jointInFlight = false, randomState: UInt64
  private var deferredHandlingActor: String?
  private let estimates: [String: Double]
  private let capabilities: [String: Set<String>]
  private func random() -> Double {
    randomState ^= randomState << 13
    randomState ^= randomState >> 7
    randomState ^= randomState << 17
    return Double(randomState >> 11) / Double(UInt64(1) << 53)
  }
  public init?(
    script: ScriptDefinition, cast: [String: String], seed: UInt64 = 42,
    estimates: [String: Double] = [:], capabilities: [String: Set<String>] = [:]
  ) {
    guard script.kind == .social || script.when.trigger == "encounter",
      Set(script.cast.keys) == Set(cast.keys), cast.count == 2,
      Set(cast.values).count == 2
    else { return nil }
    self.script = script
    self.cast = cast
    self.estimates = estimates
    self.capabilities = capabilities
    randomState = seed == 0 ? 1 : seed
    roots = ScriptStep.expandFood(script.steps).map(SocialNode.init)
  }
  public func deliver(_ results: [MindFeedback]) {
    for result in results { feedback[result.token] = result.success }
  }
  /// A currently playing joint action cannot be interrupted, per spec §9.3.
  @discardableResult public func interrupt(reason: String = "preempted", at now: Double? = nil)
    -> Bool
  {
    guard status == .running, !jointInFlight else { return false }
    var detail = reason
    if let now, index < roots.count {
      detail +=
        ": " + timeoutDetails(roots[index], inherited: nil, now: now).joined(separator: "; ")
    }
    beginCleanup(detail)
    return true
  }
  /// Once joint playback is over, hand priority takes the selected actor
  /// immediately. Its normal cleanup is returned to run after release;
  /// the other actor's cleanup still runs in the social executor.
  public func interruptForHandling(actor: String, at now: Double) -> [ScriptStep]? {
    guard status == .running, !jointInFlight,
      let slot = cast.first(where: { $0.value == actor })?.key
    else { return nil }
    let cleanup = ScriptStep.expandFood(
      script.onCancel ?? [ScriptStep(kind: .pose, value: "rest", timeoutSec: 30)])
    let deferred = cleanup.filter { $0.actor == nil || $0.actor == slot }.map { step in
      var step = step
      step.actor = nil
      return step
    }
    deferredHandlingActor = actor
    beginCleanup("preempted by handling actor=\(actor)")
    return deferred
  }
  private func beginCleanup(_ reason: String) {
    failure = reason
    status = .cleaning
    index = 0
    cancelSent = false
    let cleanup = ScriptStep.expandFood(
      script.onCancel ?? [ScriptStep(kind: .pose, value: "rest", timeoutSec: 30)])
    // Each slot runs its own cleanup; explicitly addressed steps only run there.
    let branches = cast.keys.sorted().filter { cast[$0] != deferredHandlingActor }.map { slot in
      ScriptStep(
        kind: .repeat, actor: slot, steps: cleanup.filter { $0.actor == nil || $0.actor == slot },
        count: 1)
    }
    roots = [SocialNode(ScriptStep(kind: .parallel, steps: branches))]
  }
  private enum Result {
    case running, done
    case failed(String)
  }
  private func actorID(_ slot: String?) -> String? { slot.flatMap { cast[$0] } }
  private func timeoutDetails(_ node: SocialNode, inherited: String?, now: Double) -> [String] {
    let slot = node.step.actor ?? inherited
    if let children = node.children {
      let unfinished = children.filter { !$0.done }.flatMap {
        timeoutDetails($0, inherited: slot, now: now)
      }
      if !unfinished.isEmpty { return unfinished }
    }
    let id = actorID(slot) ?? "all"
    let estimate = actorID(slot).flatMap { estimates[$0] }
    let actual = max(0, now - (node.started ?? now))
    return [
      "actor=\(id) step=\(node.step.kind.rawValue) estimateSec=\(estimate.map { String(format:"%.3f",$0) } ?? "n/a") actualSec=\(String(format:"%.3f",actual))"
    ]
  }
  private func advance(
    _ n: SocialNode, actor inherited: String?, now: Double, commands: inout [SocialCommand]
  ) -> Result {
    if n.done { return .done }
    let s = n.step
    let slot = s.actor ?? inherited
    if n.started == nil {
      n.started = now
      if s.probability < 1 && random() >= s.probability {
        n.done = true
        return .done
      }
      if let lo = s.durationMin, let hi = s.durationMax {
        n.duration = lo + (hi - lo) * random()
      } else {
        n.duration = s.durationSec
      }
    }
    if now - (n.started ?? now) > s.timeoutSec {
      return .failed(
        "timeout \(s.kind.rawValue): "
          + timeoutDetails(n, inherited: inherited, now: now).joined(separator: "; "))
    }
    switch s.kind {
    case .parallel:
      if n.children == nil { n.children = (s.steps ?? []).map(SocialNode.init) }
      var all = true
      for child in n.children ?? [] {
        switch advance(child, actor: slot, now: now, commands: &commands) {
        case .done: break
        case .running: all = false
        case .failed(let error): return .failed(error)
        }
      }
      if all {
        n.done = true
        return .done
      }
      return .running
    case .repeat:
      if let duration = s.durationSec, now - (n.started ?? now) >= duration {
        n.done = true
        return .done
      }
      if let count = s.count, n.iterations >= count {
        n.done = true
        return .done
      }
      if n.children == nil {
        n.children = (s.steps ?? []).map(SocialNode.init)
        n.index = 0
      }
      while n.index < (n.children?.count ?? 0) {
        switch advance(n.children![n.index], actor: slot, now: now, commands: &commands) {
        case .done: n.index += 1
        case .running: return .running
        case .failed(let error): return .failed(error)
        }
      }
      n.iterations += 1
      n.children = nil
      return .running
    case .attend:
      guard let slot, let id = actorID(slot) else { return .failed("attention has no actor") }
      if n.children == nil {
        let target = s.value ?? ""
        let direction = cast[target] != nil ? "actor:" + target : target
        var steps = [ScriptStep(kind: .face, value: direction, actor: slot)]
        if capabilities[id]?.contains("attend") == true {
          steps.append(ScriptStep(kind: .play, value: "attend", actor: slot, count: 1))
        }
        n.children = steps.map(SocialNode.init)
        n.index = 0
      }
      while n.index < (n.children?.count ?? 0) {
        switch advance(n.children![n.index], actor: slot, now: now, commands: &commands) {
        case .done: n.index += 1
        case .running: return .running
        case .failed(let reason): return .failed(reason)
        }
      }
      n.done = true
      return .done
    case .sync:
      let participants = Set(s.actors ?? [])
      guard !participants.isEmpty, participants.isSubset(of: Set(cast.keys)) else {
        return .failed("invalid barrier actors")
      }
      // A sync following a completed parallel is already reached by both.
      guard let slot else {
        n.done = true
        return .done
      }
      guard participants.contains(slot) else { return .failed("actor not in barrier") }
      let base = participants.sorted().joined(separator: "|")
      if n.barrier == nil {
        let k = base + "|" + slot
        let ordinal = barrierCount[k, default: 0]
        barrierCount[k] = ordinal + 1
        n.barrier = base + "#\(ordinal)"
      }
      let key = n.barrier!
      arrived[key, default: []].insert(slot)
      if arrived[key] == participants { released.insert(key) }
      if released.contains(key) {
        n.done = true
        return .done
      }
      return .running
    case .wait where s.value == "timer":
      if now - (n.started ?? now) >= (n.duration ?? 0) {
        n.done = true
        return .done
      }
      return .running
    case .chase, .strike: return .failed("not implemented \(s.kind.rawValue)")
    default:
      if let token = n.token {
        guard let ok = feedback.removeValue(forKey: token) else { return .running }
        if s.kind == .joint { jointInFlight = false }
        if !ok {
          return .failed(
            "command failed \(s.kind.rawValue): "
              + timeoutDetails(n, inherited: inherited, now: now).joined(separator: "; "))
        }
        n.done = true
        return .done
      }
      let ids: [String]
      if s.kind == .joint {
        ids = cast.keys.sorted().compactMap { cast[$0] }
        jointInFlight = true
      } else if let id = actorID(slot) {
        ids = [id]
      } else if let slots = s.actors {
        ids = slots.compactMap { cast[$0] }
        guard ids.count == slots.count else { return .failed("unknown actors") }
      } else {
        return .failed("step has no actor")
      }
      nextToken += 1
      n.token = nextToken
      commands.append(SocialCommand(token: nextToken, actors: ids, action: .step(s)))
      return .running
    }
  }
  public func tick(at now: Double) -> [SocialCommand] {
    guard status == .running || status == .cleaning else { return [] }
    var commands: [SocialCommand] = []
    if status == .cleaning && !cancelSent {
      cancelSent = true
      for id in cast.values.sorted() where id != deferredHandlingActor {
        nextToken += 1
        commands.append(SocialCommand(token: nextToken, actors: [id], action: .cancel))
      }
    }
    while index < roots.count {
      switch advance(roots[index], actor: nil, now: now, commands: &commands) {
      case .done: index += 1
      case .running: return commands
      case .failed(let error):
        if status == .cleaning {
          failure = (failure ?? "cancelled") + "; cleanup " + error
          status = .cancelled
        } else {
          beginCleanup(error)
        }
        return commands
      }
    }
    status = status == .cleaning ? .cancelled : .completed
    return commands
  }
}
