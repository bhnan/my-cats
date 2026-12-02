import Body
import Core
import Foundation
import Mind
import PetPackKit
import Stage

/// Translates Mind actions to Body and Stage adapter calls and returns feedback.
public struct HostAction {
  public let command: MindCommand
  var started = false, seen = false, retreating = false, stopForStrike = false
  public var hasStarted: Bool { started }
  var startedAt = 0.0, loops = 0
  var groomingLoops: Int?
  var lastChaseReplan = -Double.infinity
  var cachedToyPlan: ToyPlan?
  public let isSocial: Bool
  var lastFrame: Int?, clip: String?
  var foodSlideFrom: WorldPoint?, foodSlideTo: WorldPoint?
  public init(command: MindCommand, isSocial: Bool = false) {
    self.command = command
    self.isSocial = isSocial
  }
}
@MainActor public enum HostActionRunner {
  /// Clear an obsolete actor's commands without interrupting its Body pose.
  public static func discardPendingActions(for actor: String, queue: inout [HostAction]) {
    queue.removeAll { $0.command.actor == actor }
  }
  /// Play whole grooming clips without letting the last cycle exceed the configured maximum.
  static func groomingCycles(requested: Double, clipSeconds: Double, range: ClosedRange<Double>) -> Int? {
    guard clipSeconds.isFinite, clipSeconds > 0 else { return nil }
    let least = max(1, Int(ceil(range.lowerBound / clipSeconds)))
    let most = Int(floor(range.upperBound / clipSeconds))
    guard least <= most else { return nil }
    return min(most, max(least, Int((requested / clipSeconds).rounded())))
  }
  @discardableResult public static func process(
    queue: inout [HostAction], engine: ScriptEngine?, now: Double,
    cats: [CharacterPresentationAdapter], toys: ToyRuntime?, food: FoodRuntime?,
    foodBounds: WorldRect?, foodBoundsForActor: ((String) -> WorldRect?)? = nil,
    foodSlideSeconds: Double, toyCoordinator: ToyCoordinator,
    visibleActors: ((String) -> Set<String>)? = nil,
    toyVisible: ((String, String) -> Bool)? = nil,
    petting: Set<String>, hearts: inout [String: Double], zzz: inout [String: Double],
    trace: Bool, onRelocation: (CharacterPresentationAdapter) -> Void,
    log: (String) -> Void, onActorError: (String, Error) -> Void = { _, _ in }
  ) -> Bool {
    guard let engine else { return false }
    for event in food?.advance(to: now) ?? [] {
      if case .completed(_, let actor) = event {
        engine.recordNeedsEvent(actor: actor, event: .ateTreat)
      }
      log("N4 treat \(event)")
    }
    var feedback: [MindFeedback] = []
    var socialFeedback: [MindFeedback] = []
    var remaining: [HostAction] = []
    var busy: Set<String> = []
    func finish(_ item: HostAction, _ success: Bool) {
      let result = MindFeedback(token: item.command.token, success: success)
      if item.isSocial { socialFeedback.append(result) } else { feedback.append(result) }
    }
    for var item in queue {
      let command = item.command
      guard let cat = cats.first(where: { $0.package.id == command.actor }) else {
        finish(item, false)
        continue
      }
      if case .effect(let effect) = command.action {
        switch effect {
        case "hearts": hearts[command.actor] = now + 1.5
        case "zzz": zzz[command.actor] = now + 1.5
        default:
          finish(item, false)
          continue
        }
        finish(item, true)
        continue
      }
      if busy.contains(command.actor) {
        remaining.append(item)
        continue
      }
      busy.insert(command.actor)
      var done = false
      var success = true
      do {
        if !item.started && !cat.mover.isMoving {
          switch command.action {
          case .go(let target):
            let b = cat.bounds
            let p = WorldPoint(
              x: min(b.maxX, max(b.minX, target.x)), y: min(b.maxY, max(b.minY, target.y)))
            try cat.mover.move(to: p)
            item.started = true
          case .goWithGait(let target, let gait):
            let b = cat.bounds
            let p = WorldPoint(
              x: min(b.maxX, max(b.minX, target.x)), y: min(b.maxY, max(b.minY, target.y)))
            if gait == "parkourJump" {
              let jump = cat.package.body.jump
              let rise =
                (jump?.upSittingHeights ?? 2.5) * cat.package.body.sittingHeight * cat.scale
              let speed = 3.5 * cat.package.body.length * cat.scale
              let duration = max(0.5, abs(p.x - cat.mover.foot.x) / max(1, speed))
              try cat.mover.jump(to: p, maxRise: rise, duration: duration)
            } else {
              let speed = gait == "stalk" ? 0.3 : (gait == "sprint" ? 3.5 : nil)
              let slope = gait == "sprint" ? tan(35 * .pi / 180) : 0.5
              try cat.mover.move(to: p, gait: gait, speedBodiesPerSecond: speed, maxSlope: slope)
            }
            item.started = true
          case .pose(let purpose):
            guard let target = CharacterPose.Purpose(rawValue: purpose) else {
              throw StageDecodeError.message("invalid pose purpose \(purpose)")
            }
            let current = cat.package.poses.first(where: { $0.name == cat.mover.scheduler.pose })?
              .purpose
            if current == target {
              done = true
            } else {
              let clip: String
              if target == .sleep {
                clip = "sleep"
              } else if target == .rest {
                clip = "idle"
              } else {
                let graph = ActionGraph(character: cat.package)
                let candidates = cat.package.clips.filter { c in
                  c.fromPose != c.toPose
                    && cat.package.poses.contains(where: {
                      $0.name == c.toPose && $0.purpose == target
                    })
                }
                var reachable: [(String, Int)] = []
                for candidate in candidates {
                  do {
                    let path = try graph.path(from: cat.mover.scheduler.pose, toClip: candidate.id)
                    reachable.append((candidate.id, path.count))
                  } catch BodyError.noPath {
                    continue
                  } catch {
                    throw error
                  }
                }
                guard let selected = reachable.min(by: { $0.1 < $1.1 }) else {
                  throw StageDecodeError.message("no action reaches pose \(purpose)")
                }
                clip = selected.0
              }
              try cat.mover.play(clip)
              item.clip = clip
              item.started = true
            }
          case .face(let direction):
            guard let facing = Facing(rawValue: direction) else {
              throw StageDecodeError.message("invalid facing \(direction)")
            }
            try cat.mover.face(facing)
            item.started = true
          case .play(_, _, _, let until)
          where until == "petEnd" && !petting.contains(command.actor):
            done = true
          case .play(let capability, _, let duration, _):
            if capability == "zoom.in" && cat.mover.parkourIntroAlreadySatisfied {
              done = true
              break
            }
            let candidates = cat.package.clips.filter { $0.capabilities.contains(capability) }
            guard
              let clip = candidates.first(where: { $0.fromPose == cat.mover.scheduler.pose })
                ?? candidates.first
            else { throw StageDecodeError.message("missing capability \(capability)") }
            if capability == "selfcare", clip.type == .once, let duration {
              var range = 15.0...40.0
              if case .object(let groom) = cat.package.personalityV2?["groom"],
                case .array(let bounds) = groom["durationSec"], bounds.count == 2,
                case .number(let lower) = bounds[0], case .number(let upper) = bounds[1],
                lower > 0, lower <= upper
              { range = lower...upper }
              let seconds = Double(clip.segments.reduce(0) { $0 + $1.frames })
                / 24 / max(0.01, clip.playbackRate ?? 1)
              item.groomingLoops = groomingCycles(requested: duration, clipSeconds: seconds, range: range)
              if item.groomingLoops == nil {
                log("M4 grooming duration cannot fit whole clip actor=\(command.actor) clip=\(clip.id)")
              }
            }
            try cat.mover.play(clip.id)
            if capability == "eat.in", let food {
              _ = food.store.beginEatingIntro(actor: command.actor)
            }
            item.clip = clip.id
            item.started = true
          case .consume(let treat, _):
            guard let food,
              food.store.treats.contains(where: { $0.id == treat && $0.owner == command.actor }),
              let loop = cat.package.clips.first(where: { $0.capabilities.contains("eat.loop") })
            else { throw StageDecodeError.message("missing claimed treat or eat.loop") }
            try cat.mover.play(loop.id)
            item.clip = loop.id
            item.started = true
          case .strike(let name) where name.hasPrefix("food:"):
            guard let food, let bounds = foodBoundsForActor?(command.actor) ?? foodBounds,
              let id = Int(name.dropFirst("food:".count)),
              let treat = food.store.treats.first(where: {
                $0.id == id && $0.owner == command.actor
              }),
              foodSlideSeconds.isFinite, foodSlideSeconds > 0
            else { throw StageDecodeError.message("missing claimed food or slide bounds") }
            let sign = cat.mover.facing == .right ? 1.0 : -1.0
            let x = treat.ground.x + sign * 0.5 * cat.package.body.length * cat.scale
            item.foodSlideFrom = treat.ground
            item.foodSlideTo = WorldPoint(
              x: min(bounds.maxX, max(bounds.minX, x)), y: treat.ground.y)
            item.started = true
            item.startedAt = now
            log("N4 treat bat actor=\(command.actor) id=\(id) from=\(treat.ground)")
          case .chase, .strike:
            item.started = true
            item.startedAt = now
          case .effect, .cancel, .cancelPreservingPose: done = true
          }
        }
        if item.started {
          switch command.action {
          case .go, .goWithGait:
            done = !cat.mover.isMoving
            if done, case .go(let point) = command.action,
              engine.isRelocationArrival(actor: command.actor, point: point) {
              onRelocation(cat)
            }
          case .face: done = !cat.mover.isMoving
          case .pose(let purpose):
            let state = cat.package.poses.first(where: { $0.name == cat.mover.scheduler.pose })?
              .purpose.rawValue
            done =
              state == purpose && !cat.mover.isMoving
              && (purpose != "move" || cat.mover.scheduler.activeClip == nil)
          case .play(_, let count, let duration, let until):
            if cat.mover.scheduler.activeClip == item.clip {
              if !item.seen {
                item.seen = true
                if item.startedAt == 0 { item.startedAt = now }
              }
              let frame = cat.mover.scheduler.frameIndex
              if let last = item.lastFrame, frame < last { item.loops += 1 }
              item.lastFrame = frame
              if item.groomingLoops != nil {
                // A once-only grooming clip must finish its last full cycle.
              } else if let duration {
                done = now - item.startedAt >= duration
              } else if until == "petEnd" {
                done = !petting.contains(command.actor)
                if done { try cat.mover.play("idle") }
              } else if until == "fearBelow" {
                done = (engine.needsState(actor: command.actor)?.fear ?? 1) < 0.3
              } else if cat.package.clips.first(where: { $0.id == item.clip })?.type == .loop {
                done = item.loops >= (count ?? 1)
              }
            } else if item.seen {
              item.loops += 1
              let repeatForDuration = item.groomingLoops == nil
                && (duration.map { now - item.startedAt < $0 } ?? false)
              let repeatForCount = item.groomingLoops.map { item.loops < $0 }
                ?? (count.map { item.loops < $0 } ?? false)
              let repeatUntilPet = until == "petEnd" && petting.contains(command.actor)
              let repeatUntilCalm =
                until == "fearBelow" && (engine.needsState(actor: command.actor)?.fear ?? 1) >= 0.3
              if repeatForDuration || repeatForCount || repeatUntilPet || repeatUntilCalm {
                if let clip = item.clip {
                  try cat.mover.play(clip)
                  item.seen = false
                  item.lastFrame = nil
                }
              } else {
                done = true
              }
            }
          case .effect, .cancel, .cancelPreservingPose: done = true
          case .consume(let treat, let duration):
            guard let food else {
              done = true
              success = false
              break
            }
            if !item.seen, cat.mover.scheduler.activeClip == item.clip {
              guard
                food.store.startEating(treat, actor: command.actor, at: now, duration: duration)
                  != nil
              else {
                throw StageDecodeError.message("could not start claimed food")
              }
              item.seen = true
              log("N4 treat started actor=\(command.actor) id=\(treat) duration=\(duration)")
            }
            if item.seen && food.takeCompletion(treat: treat) {
              done = true
            }
          case .strike(let name) where name.hasPrefix("food:"):
            guard let food, let bounds = foodBoundsForActor?(command.actor) ?? foodBounds,
              let id = Int(name.dropFirst("food:".count)),
              let from = item.foodSlideFrom, let to = item.foodSlideTo
            else {
              done = true
              success = false
              break
            }
            let t = min(1, max(0, (now - item.startedAt) / foodSlideSeconds))
            let point = WorldPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)
            guard food.store.move(id, actor: command.actor, to: point, bounds: bounds) else {
              done = true
              success = false
              break
            }
            done = t >= 1
          case .chase(let name) where name.hasPrefix("actor:"):
            let targetID = String(name.dropFirst("actor:".count))
            guard let target = cats.first(where: { $0.package.id == targetID }) else {
              done = true
              success = false
              break
            }
            if item.retreating {
              done = !cat.mover.isMoving
            } else if now - item.startedAt >= 4 {
              try cat.mover.stop()
              item.retreating = true
            } else if now - item.lastChaseReplan >= 0.5 {
              let length = cat.package.body.length * cat.scale
              let dx = cat.mover.foot.x - target.mover.foot.x
              let point = WorldPoint(
                x: min(
                  cat.bounds.maxX,
                  max(
                    cat.bounds.minX,
                    target.mover.foot.x + (dx < 0 ? -length : length))),
                y: min(cat.bounds.maxY, max(cat.bounds.minY, target.mover.foot.y)))
              if cat.mover.isMoving {
                try cat.mover.retarget(to: point)
              } else if hypot(point.x - cat.mover.foot.x, point.y - cat.mover.foot.y) > 1 {
                try cat.mover.move(to: point, gait: "run")
              }
              item.lastChaseReplan = now
            }
          case .chase(let name):
            guard toyVisible?(command.actor, name) ?? true,
              let toys, let target = toys.target(name)
            else {
              done = true
              success = false
              break
            }
            let targetSnapshot = ToyTargetSnapshot(
              position: target.position, velocity: target.velocity, radius: target.radius,
              gravity: target.gravity, groundPosition: target.groundPosition,
              height: target.height, verticalVelocity: target.verticalVelocity)
            let (outcome, plan) = try toyCoordinator.chase(
              now: now, name: name, target: targetSnapshot, actor: cat, package: cat.package,
              others: cats.filter { visibleActors?(command.actor).contains($0.package.id) ?? true },
              config: toys.interaction, previousPlan: item.cachedToyPlan,
              stoppingForStrike: item.stopForStrike, random: Double.random(in: 0..<1))
            item.cachedToyPlan = plan
            let didReplan: Bool
            switch outcome {
            case .waiting(let replanned), .stoppedForStrike(let replanned, _):
              didReplan = replanned
            case .shotQueued(_, _, _, let replanned): didReplan = replanned
            case .gaveUp: didReplan = false
            }
            if name == "lure", didReplan {
              let foot = cat.mover.foot
              let reach = plan.flatMap { plan in
                StrikePlacement.reaches(
                  package: cat.package, facing: plan.desiredFacing ?? cat.mover.facing,
                  scale: cat.scale
                ).first { $0.clipID == plan.clipID }
              }
              let why: String
              if plan?.clipID != nil {
                why = "height-eligible"
              } else if plan?.choice == .wait && plan?.idealFootX != nil {
                why = "seat-occupied"
              } else {
                why = "no-reachable-height-or-seat"
              }
              log(
                String(
                  format:
                    "N1 lure plan actor=%@ choice=%@ reason=%@ clip=%@ relative=(%.2f,%.2f) idealX=%@ pawHeight=%@ radius=%.2f",
                  command.actor, String(describing: plan?.choice), why, plan?.clipID ?? "none",
                  target.position.x - foot.x, target.position.y - foot.y,
                  plan?.idealFootX.map { String(format: "%.2f", $0) } ?? "none",
                  reach.map { String(format: "%.2f..%.2f", $0.minHeight, $0.maxHeight) } ?? "none",
                  target.radius))
            }
            switch outcome {
            case .gaveUp(let reason, let distance):
              log(
                "M6 chase give up actor=\(command.actor) toy=\(name) reason=\(reason) distanceBodies=\(distance)"
              )
              done = true
              success = false
            case .stoppedForStrike(_, let ready):
              done = ready
            case .waiting(let replanned):
              if replanned {
                log(
                  "N3 move purpose=toy actor=\(command.actor) target=(\(target.position.x),\(target.position.y))"
                )
              }
            case .shotQueued(let shot, let distance, let ready, let replanned):
              if replanned {
                log(
                  "N3 move purpose=toy actor=\(command.actor) target=(\(target.position.x),\(target.position.y))"
                )
              }
              item.stopForStrike = true
              done = ready
              log(
                String(
                  format: "M6 shot queued actor=%@ clip=%@ reason=%@ idealDistanceBodies=%.3f",
                  command.actor, shot.clipID, shot.reason, distance))
            }
          case .strike(let name):
            guard toyVisible?(command.actor, name) ?? true,
              let toys, let target = toys.target(name)
            else {
              toys?.endAttack(actor: cat.package.id)
              done = true
              success = false
              break
            }
            if item.retreating {
              if !cat.mover.isMoving {
                toyCoordinator.finishRetreat(actor: cat.package.id)
                done = true
              }
            } else if let selected = item.clip {
              if cat.mover.scheduler.activeClip == selected {
                if !item.seen {
                  log(
                    "M6 strike active actor=\(command.actor) clip=\(selected) token=\(command.token)"
                  )
                }
                item.seen = true
              } else if item.seen {
                let targetSnapshot = ToyTargetSnapshot(
                  position: target.position, velocity: target.velocity, radius: target.radius,
                  gravity: target.gravity, groundPosition: target.groundPosition,
                  height: target.height, verticalVelocity: target.verticalVelocity)
                if try toyCoordinator.finishStrike(
                  now: now, actor: cat,
                  others: cats.filter {
                    visibleActors?(command.actor).contains($0.package.id) ?? true
                  },
                  target: targetSnapshot,
                  config: toys.interaction, sink: toys)
                {
                  item.retreating = true
                  if let x = toyCoordinator.seatReservations[cat.package.id] {
                    log("N3 move purpose=toy actor=\(cat.package.id) seatRetreat=\(x)")
                  }
                } else {
                  done = true
                }
              }
            } else if !cat.mover.isMoving {
              switch try toyCoordinator.beginStrike(actor: cat, token: command.token, sink: toys) {
              case .missingShot:
                done = true
                success = false
              case .waitingForTurn:
                break
              case .started(let shot):
                item.clip = shot.clipID
                log("M6 shot start actor=\(command.actor) reason=\(shot.reason)")
              }
            }
          }
        }
      } catch {
        log("M4 command failed \(command.actor): \(error)")
        onActorError(command.actor, error)
        done = true
        success = false
      }
      if done {
        if case .play(let capability, _, _, _) = command.action, capability == "react.tap", success,
          !cat.mover.isMoving
        {
          CancellationReporting.attempt(actor: command.actor, action: "tap-return/idle", log: log) {
            try cat.mover.play("idle")
          }
        }
        finish(item, success)
      } else {
        remaining.append(item)
      }
    }
    queue = remaining
    if !feedback.isEmpty { engine.deliver(feedback) }
    if !socialFeedback.isEmpty { engine.deliverSocial(socialFeedback) }
    return !feedback.isEmpty || !socialFeedback.isEmpty
  }
}
