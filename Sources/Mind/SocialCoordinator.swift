import Core
import Foundation
import PetPackKit

/// Owns social selection, eligibility, preparation estimates and actor reservation.
/// The host supplies only Core character views and authored pair data.
@MainActor public final class SocialCoordinator {
  public struct Selection {
    public let selection: SocialSelection
    public let plan: SocialPlan
    public let estimates: [String: Double]
  }
  public struct JointSession {
    public let command: SocialCommand
    public let timeline: PairTimeline
    public let layout: PairLayout
    public let actors: Set<String>
    public fileprivate(set) var startTick: UInt64?
    fileprivate var exitApplied = false
    fileprivate var handlingExit: (loopEnd: Int, closingStart: Int)?
  }
  public enum JointAdvance {
    case waiting
    case frame(
      session: JointSession, elapsed: Int, frame: PairTimeline.Frame, applyExit: Bool, started: Bool
    )
    case complete(session: JointSession, applyExit: Bool)
  }
  public enum Directive {
    case cancel([String])
    case command(MindCommand)
    case effect(name: String, actors: [String])
    case jointPrewarm(String)
    case diagnostic(String)
    case planCleared
  }
  public private(set) var activePlan: SocialPlan?
  public private(set) var joint: JointSession?
  private var director: SocialDirector
  private var encounter: EncounterDirector
  private struct DeferredEncounter {
    let actors: [String]
    let action: EncounterAction
    let scriptID: String?
    let initiator: String?
  }
  private var deferredEncounter: DeferredEncounter?
  private struct ActiveEncounter {
    let actors: Set<String>
    let action: EncounterAction
    let script: String
    let start: Double
    let cast: [String: String]
  }
  private var activeEncounter: ActiveEncounter?
  private var lastEncounterLog: [String: String] = [:]
  public var onEncounter: ((String) -> Void)?
  public var onEncounterDecision: ((EncounterDecision) -> Void)?
  public var onEncounterDraw: ((EncounterDraw) -> Void)?
  public var onStalkCompleted: ((String, String) -> Void)?

  public init(seed: UInt64) {
    director = SocialDirector(seed: seed)
    encounter = EncounterDirector(seed: seed)
  }

  public func selectAndReserve(
    now: Double, engine: ScriptEngine, scripts: [ScriptDefinition],
    actors: [MindActor], characters: [any SocialCharacterView], pair: PairPackage?,
    bounds: WorldRect, trigger: String? = nil
  ) -> Selection? {
    let foodPoints = Dictionary(
      uniqueKeysWithValues: actors.compactMap { actor in
        actor.claimedFood.map { (actor.id, $0.point) }
      })
    let types = Dictionary(
      (scripts + engine.scripts).map { ($0.id, $0.kind) }, uniquingKeysWith: { first, _ in first })
    let eligible = Set(
      actors.filter { actor in
        guard let id = engine.reservations[actor.id] else { return true }
        return [.autonomous, .object, .toy].contains(types[id]) || id.hasPrefix("__attention_")
      }.map(\.id))
    var relations: [SocialPair] = []
    if let pair {
      let capabilities = Set(pair.clips.flatMap(\.capabilities))
      var positioned: Set<String> = []
      for script in scripts {
        guard let capability = script.when.pairEntry else { continue }
        let slots = script.cast.keys.sorted()
        guard slots.count == 2, pair.characters.count == 2 else { continue }
        for ids in [pair.characters, Array(pair.characters.reversed())] {
          let cast = [slots[0]: ids[0], slots[1]: ids[1]]
          if let plan = SocialPlan.make(
            script: script, cast: cast, cats: characters, pair: pair, bounds: bounds,
            cursor: actors.first?.cursor, foodPoints: foodPoints),
            plan.isAtEntry(cats: characters)
          {
            positioned.insert(capability)
          }
        }
      }
      relations = [
        SocialPair(actors: Set(pair.characters), capabilities: capabilities, positioned: positioned)
      ]
    }
    let usingEncounter =
      trigger == nil && actors.count >= 2 && actors.allSatisfy { $0.needs != nil }
    let ids: [(EncounterAction, String)] = [
      (.sleepNext, "sleep_next"), (.playFight, "play_fight"), (.chase, "chase_social"),
      (.groomEachOther, "groom_each_other"), (.greeting, "greeting"),
      (.stalk, "stalk_social"),
    ]
    func input(_ actor: MindActor) -> EncounterActor {
      EncounterActor(
        id: actor.id, foot: actor.foot, bodyLength: actor.bodyLength,
        states: actor.states, needs: actor.needs!,
        canStalk: ["stalk.in", "move.stalk", "stalk.strike"].allSatisfy(actor.capabilities.contains)
      )
    }
    func choices(_ a: MindActor, _ b: MindActor) -> [EncounterAction: [[String: String]]] {
      var result: [EncounterAction: [[String: String]]] = [:]
      for (action, scriptID) in ids {
        guard let script = scripts.first(where: { $0.id == scriptID }) else { continue }
        let casts = SocialMatching.assignments(
          script: script, actors: [a, b], pairs: relations,
          eligible: Set([a.id, b.id]), trigger: "encounter")
        let valid = casts.filter {
          SocialPlan.make(
            script: script, cast: $0, cats: characters, pair: pair, bounds: bounds,
            cursor: actors.first?.cursor, foodPoints: foodPoints)
            != nil
        }
        if !valid.isEmpty { result[action] = valid }
      }
      return result
    }
    func assigned(
      _ action: EncounterAction, _ initiator: String?,
      _ options: [EncounterAction: [[String: String]]]
    ) -> [String: String]? {
      let casts = options[action] ?? []
      return action == .stalk ? casts.first(where: { $0["a"] == initiator }) : casts.first
    }
    func customChoices(_ a: MindActor, _ b: MindActor) -> [(
      EncounterCustomCandidate, [String: String]
    )] {
      let builtinIDs = Set(ids.map(\.1))
      return scripts.filter { $0.when.trigger == "encounter" && !builtinIDs.contains($0.id) }
        .sorted { $0.id < $1.id }.compactMap { script in
          let casts = SocialMatching.assignments(
            script: script, actors: [a, b], pairs: relations,
            eligible: Set([a.id, b.id]), trigger: "encounter")
          guard
            let cast = casts.first(where: {
              SocialPlan.make(
                script: script, cast: $0, cats: characters, pair: pair,
                bounds: bounds, cursor: actors.first?.cursor, foodPoints: foodPoints) != nil
            }), let first = a.needs, let second = b.needs
          else { return nil }
          let category = NeedScoring.category(scriptID: script.id, kind: script.kind)
          let coefficient =
            (first.coefficient(for: category) + second.coefficient(for: category)) / 2
          return (
            EncounterCustomCandidate(scriptID: script.id, base: script.score.weight * coefficient),
            cast
          )
        }
    }
    var selected: SocialSelection?
    var selectedAction: EncounterAction?
    var selectedInitiator: String?
    if usingEncounter {
      if let pending = deferredEncounter {
        let values = pending.actors.compactMap { id in actors.first(where: { $0.id == id }) }
        let excluded: Set<String> = ["held", "startled", "hiding", "eating", "joint", "parkour"]
        if values.count != 2 || values.contains(where: { !$0.states.isDisjoint(with: excluded) }) {
          onEncounter?("actors=\(pending.actors) deferred-cancelled=actor-absent-or-excluded")
          deferredEncounter = nil
        } else {
          let assignment = choices(values[0], values[1])
          let custom = customChoices(values[0], values[1])
          let candidates = encounter.baseCandidates(
            input(values[0]), input(values[1]), available: Set(assignment.keys))
          var action: EncounterAction? =
            pending.action == .custom
            ? (custom.contains(where: { $0.0.scriptID == pending.scriptID }) ? .custom : nil)
            : (candidates.contains(where: { $0.0 == pending.action }) ? pending.action : nil)
          var scriptID = pending.scriptID
          var initiator = pending.initiator
          if action == nil,
            let draw = encounter.draw(
              now: now, input(values[0]), input(values[1]), available: Set(assignment.keys),
              custom: custom.map(\.0))
          {
            action = draw.selected.action
            scriptID = draw.selected.initiator
            initiator = draw.selected.initiator
            onEncounterDraw?(draw)
          }
          if let action {
            let name = action == .custom ? scriptID : ids.first(where: { $0.0 == action })?.1
            let cast =
              action == .custom
              ? custom.first(where: { $0.0.scriptID == name })?.1
              : assigned(action, initiator, assignment)
            if let name, let cast {
              selected = SocialSelection(scriptID: name, cast: cast)
              selectedAction = action
              selectedInitiator = initiator
            }
          }
          if selected == nil {
            onEncounter?("actors=\(pending.actors) deferred-cancelled=no-matching-capability")
            deferredEncounter = nil
          }
        }
      }
      if selected == nil && deferredEncounter == nil {
        pairLoop: for i in actors.indices {
          for j in actors.indices where j > i {
            let a = actors[i]
            let b = actors[j]
            let assignment = choices(a, b)
            let custom = customChoices(a, b)
            let decision = encounter.evaluate(
              now: now, input(a), input(b), available: Set(assignment.keys), custom: custom.map(\.0)
            )
            onEncounterDecision?(decision)
            let logKey = [a.id, b.id].sorted().joined(separator: "+")
            let text =
              "actors=\(logKey) distance=\(hypot(a.foot.x-b.foot.x,a.foot.y-b.foot.y)) states=\(a.state),\(b.state) needs=\(a.needs!),\(b.needs!) candidates=\(assignment.keys.map(\.rawValue).sorted()) decision=\(decision)"
            let outcome: String
            switch decision {
            case .attend:
              outcome = "attend"
              _ = engine.requestAttention(actor: a, target: b.foot, source: "companion", at: now)
              _ = engine.requestAttention(actor: b, target: a.foot, source: "companion", at: now)
            case .ignored(_, let reason): outcome = "ignored:" + reason
            case .interaction(let action, _, let initiator):
              outcome = "interaction:" + action.rawValue
              let name = action == .custom ? initiator : ids.first(where: { $0.0 == action })?.1
              let cast =
                action == .custom
                ? custom.first(where: { $0.0.scriptID == name })?.1
                : assigned(action, initiator, assignment)
              if let cast, let name {
                selected = SocialSelection(scriptID: name, cast: cast)
                selectedAction = action
                selectedInitiator = initiator
                if let draw = encounter.lastDraw { onEncounterDraw?(draw) }
              }
            }
            if lastEncounterLog[logKey] != outcome {
              lastEncounterLog[logKey] = outcome
              onEncounter?(text)
            }
            if selected != nil { break pairLoop }
          }
        }
      }
    } else {
      selected = director.select(
        now: now, scripts: scripts, actors: actors, pairs: relations,
        eligible: eligible, trigger: trigger,
        prepareSeconds: { script, cast in
          guard
            let plan = SocialPlan.make(
              script: script, cast: cast, cats: characters, pair: pair, bounds: bounds,
              cursor: actors.first?.cursor, foodPoints: foodPoints),
            let estimates = plan.arrivalEstimates(script: script, cats: characters)
          else { return nil }
          return estimates.values.max() ?? 0
        })
    }
    guard let selected, let script = scripts.first(where: { $0.id == selected.scriptID }) else {
      return nil
    }
    guard
      let plan = SocialPlan.make(
        script: script, cast: selected.cast, cats: characters, pair: pair, bounds: bounds,
        cursor: actors.first?.cursor, foodPoints: foodPoints)
    else {
      onEncounter?(
        "actors=\(selected.cast) script=\(selected.scriptID) ignored=placement-unavailable")
      return nil
    }
    guard let estimates = plan.arrivalEstimates(script: script, cats: characters),
      let prepared = SocialTiming.preparing(script, estimates: estimates)
    else {
      onEncounter?(
        "actors=\(selected.cast) script=\(selected.scriptID) ignored=arrival-estimate-unavailable")
      return nil
    }
    guard
      engine.beginSocial(
        prepared, cast: selected.cast, at: now, actors: actors, pairs: relations,
        estimates: estimates, trigger: usingEncounter ? "encounter" : nil)
    else {
      if usingEncounter {
        if deferredEncounter == nil {
          onEncounter?(
            "actors=\(selected.cast) script=\(selected.scriptID) deferred=priority-or-precondition")
        }
        if let selectedAction {
          deferredEncounter = DeferredEncounter(
            actors: Array(selected.cast.values).sorted(), action: selectedAction,
            scriptID: selectedAction == .custom ? selected.scriptID : nil,
            initiator: selectedInitiator)
        }
      } else {
        onEncounter?(
          "actors=\(selected.cast) script=\(selected.scriptID) ignored=reservation-or-precondition")
      }
      return nil
    }
    if usingEncounter {
      deferredEncounter = nil
      encounter.committed(actors: Array(selected.cast.values), at: now)
      if let selectedAction {
        activeEncounter = ActiveEncounter(
          actors: Set(selected.cast.values), action: selectedAction, script: selected.scriptID,
          start: now, cast: selected.cast)
      }
    } else {
      director.committed(selected, at: now)
    }
    activePlan = plan
    return Selection(selection: selected, plan: plan, estimates: estimates)
  }

  /// Translate social engine steps into platform-neutral host directives.
  /// Pair availability and actor geometry are supplied by the host; the
  /// coordinator never refers to a concrete window or decoder.
  public func handle(
    _ commands: [SocialCommand], engine: ScriptEngine, scripts: [ScriptDefinition],
    characters: [any SocialCharacterView], pair: PairPackage?, cursor: WorldPoint? = nil,
    foodClaims: [String: ClaimedFood] = [:], cuddleLoops: () -> Int
  ) -> [Directive] {
    var directives: [Directive] = []
    for command in commands {
      switch command.action {
      case .cancel:
        directives.append(.cancel(command.actors))
      case .step(let step):
        guard let plan = activePlan else {
          engine.deliverSocial([MindFeedback(token: command.token, success: false)])
          continue
        }
        if step.kind == .joint {
          if step.skipIfPairMissing
            && (pair == nil || Set(pair!.characters) != Set(command.actors)
              || plan.pairLayout == nil)
          {
            directives.append(.diagnostic("M5 optional joint skipped: pair package absent"))
            engine.deliverSocial([MindFeedback(token: command.token, success: true)])
            continue
          }
          guard joint == nil, let pair, let layout = plan.pairLayout, let value = step.value else {
            directives.append(
              .diagnostic("joint unavailable: pair, layout, capability or active joint"))
            engine.deliverSocial([MindFeedback(token: command.token, success: false)])
            continue
          }
          guard plan.isAtEntry(cats: characters) else {
            let details = plan.entryByActor.keys.sorted().compactMap { id -> String? in
              guard let expected = plan.entryByActor[id],
                let cat = characters.first(where: { $0.socialID == id })
              else { return nil }
              let point = layout.position(of: expected.foot)
              return
                "actor=\(id) pose=\(cat.socialPose)/\(expected.pose) facing=\(cat.socialFacing.rawValue)/\(layout.facing(of: expected)) distance=\(hypot(point.x-cat.socialFoot.x,point.y-cat.socialFoot.y))"
            }.joined(separator: "; ")
            directives.append(.diagnostic("joint entry mismatch " + details))
            engine.deliverSocial([MindFeedback(token: command.token, success: false)])
            continue
          }
          do {
            try beginJoint(
              command: command, package: pair, capability: value, layout: layout,
              actors: Set(command.actors), cuddleLoops: cuddleLoops())
            directives.append(.jointPrewarm(value))
          } catch {
            directives.append(.diagnostic("M5 joint failed \(error)"))
            engine.deliverSocial([MindFeedback(token: command.token, success: false)])
          }
          continue
        }
        if step.kind == .effect, let effect = step.value, !command.actors.isEmpty {
          let success = effect == "hearts" || effect == "zzz"
          if success { directives.append(.effect(name: effect, actors: command.actors)) }
          engine.deliverSocial([MindFeedback(token: command.token, success: success)])
          continue
        }
        guard command.actors.count == 1, let id = command.actors.first,
          let slot = plan.cast.first(where: { $0.value == id })?.key
        else {
          engine.deliverSocial([MindFeedback(token: command.token, success: false)])
          continue
        }
        let action: MindAction?
        switch step.kind {
        case .goto:
          if let point = step.point ?? (step.value == "treat" ? foodClaims[id]?.point : nil) {
            action = step.gait.map { .goWithGait(point, $0) } ?? .go(point)
          } else {
            let parts = (step.value ?? "").split(separator: ":").map(String.init)
            action =
              (parts.count == 2 || step.value == "cursor")
              ? plan.target(parts[0], slot: slot, cats: characters).map { point in
                step.gait.map { .goWithGait(point, $0) } ?? .go(point)
              } : nil
          }
        case .face:
          let parts = (step.value ?? "").split(separator: ":").map(String.init)
          if step.value == "cursor", let cursor,
            let cat = characters.first(where: { $0.socialID == id })
          {
            action = .face(cursor.x < cat.socialFoot.x ? "left" : "right")
          } else {
            action =
              parts.count == 2
              ? plan.direction(parts[0], slot: slot, cats: characters).map { .face($0.rawValue) }
              : step.value.map(MindAction.face)
          }
        case .pose: action = step.value.map(MindAction.pose)
        case .play:
          action = step.value.map {
            .play(capability: $0, count: step.count, duration: step.durationSec, until: step.until)
          }
        case .effect: action = step.value.map(MindAction.effect)
        case .consume:
          if step.value == "treat", let claim = foodClaims[id] {
            let duration = step.durationSec ?? claim.duration
            action =
              duration.isFinite && duration > 0
              ? .consume(treat: claim.id, duration: duration) : nil
          } else {
            action = nil
          }
        default: action = nil
        }
        if let action {
          directives.append(.command(MindCommand(token: command.token, actor: id, action: action)))
        } else {
          directives.append(.diagnostic("M5 unsupported host step \(step.kind.rawValue)"))
          engine.deliverSocial([MindFeedback(token: command.token, success: false)])
        }
      }
    }
    if joint == nil && activePlan != nil
      && !engine.reservations.values.contains(where: { id in scripts.contains { $0.id == id } })
    {
      if let active = activeEncounter {
        let completed = engine.history.filter {
          $0.script == active.script && $0.time >= active.start && $0.event == "complete"
            && active.actors.contains($0.actor)
        }
        if Set(completed.map(\.actor)) == active.actors, let time = completed.map(\.time).max() {
          encounter.performed(
            actors: Array(active.actors), action: active.action,
            scriptID: active.action == .custom ? active.script : nil, at: time)
          if active.action == .stalk, let attacker = active.cast["a"],
            let victim = active.cast["b"]
          {
            onStalkCompleted?(attacker, victim)
          }
        }
        activeEncounter = nil
      }
      activePlan = nil
      directives.append(.planCleared)
    }
    return directives
  }
  /// A joint action is a finite, non-preemptible authored chain. The
  /// presentation adapter performs prewarming; time starts only when ready.
  public func beginJoint(
    command: SocialCommand, package: PairPackage, capability: String,
    layout: PairLayout, actors: Set<String>, cuddleLoops: Int
  ) throws {
    guard joint == nil else { throw SocialCoordinatorError.jointAlreadyActive }
    let timeline = try PairTimeline(
      package: package, capability: capability, cuddleLoops: cuddleLoops)
    joint = JointSession(command: command, timeline: timeline, layout: layout, actors: actors)
  }
  /// Request a safe exit from a joint chain; unrelated joint clips continue
  /// normally. This is requested once on press, not revoked by later release.
  @discardableResult public func requestHandlingExit(tick: UInt64) -> Bool {
    guard var run = joint, let start = run.startTick, tick >= start else { return false }
    if run.handlingExit != nil { return true }
    guard let plan = run.timeline.handlingExitPlan(at: Int(tick - start)) else { return false }
    run.handlingExit = plan
    joint = run
    return true
  }
  public func advanceJoint(tick: UInt64, ready: Bool) -> JointAdvance {
    guard var run = joint else { return .waiting }
    let started = run.startTick == nil && ready
    if run.startTick == nil {
      guard ready else { return .waiting }
      run.startTick = tick
    }
    let wallElapsed = Int(tick - (run.startTick ?? tick))
    let elapsed: Int
    if let exit = run.handlingExit, wallElapsed >= exit.loopEnd {
      elapsed = exit.closingStart + 2 * (wallElapsed - exit.loopEnd)
    } else {
      elapsed = wallElapsed
    }
    let applyExit = elapsed >= run.timeline.exitTransitionStart && !run.exitApplied
    if applyExit { run.exitApplied = true }
    joint = run
    guard let frame = run.timeline.frame(at: elapsed) else {
      return .complete(session: run, applyExit: applyExit)
    }
    return .frame(
      session: run, elapsed: elapsed, frame: frame, applyExit: applyExit, started: started)
  }
  public func finishJoint(engine: ScriptEngine?) {
    guard let run = joint else { return }
    engine?.deliverSocial([MindFeedback(token: run.command.token, success: true)])
    joint = nil
  }

}

public enum SocialCoordinatorError: Error, Equatable { case jointAlreadyActive }
