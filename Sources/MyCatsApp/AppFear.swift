import AppKit
import Core
import Foundation
import Mind
import PetPackKit

@MainActor extension AppDelegate {
  @discardableResult func triggerFear(actor id: String, threat: FearThreat, now: Double) -> Bool {
    guard let engine, let cat = visibleCats.first(where: { $0.package.id == id }),
      let world = worldForActor(id), handlingRuntimes[id] == nil
    else { return false }
    let personality = cat.package.personalityV2 ?? [:]
    guard case .number(let sensitivity) = personality["startle"], sensitivity > 0 else {
      return false
    }
    let maxSpeed: Double
    if case .number(let value) = personality["petApproachMaxSpeed"] {
      maxSpeed = value
    } else {
      maxSpeed = .infinity
    }
    let parameters = FearParameters(sensitivity: sensitivity, petApproachMaxSpeed: maxSpeed)
    var coordinator = fearCoordinators[id] ?? FearCoordinator()
    let foot = cat.mover.foot
    let length = cat.package.body.length * cat.scale
    guard
      coordinator.canObserve(
        threat, now: now, foot: foot, bodyLength: length,
        parameters: parameters),
      let actor = actorSnapshots().first(where: { $0.id == id }),
      let refuge = FearCoordinator.hidePoint(
        foot: actor.foot, threat: threat.point,
        bodyLength: actor.bodyLength, sittingHeight: cat.package.body.sittingHeight * cat.scale,
        world: world, occupiedFolders: occupiedFolderIDs,
        movementBounds: actor.movementBounds)
    else { return false }
    guard
      engine.requestStartle(actor: actor, refuge: refuge, fearIncrement: 0.5 * sensitivity, at: now)
    else { return false }
    _ = coordinator.observe(
      threat, now: now, foot: actor.foot, bodyLength: actor.bodyLength,
      parameters: parameters)
    fearCoordinators[id] = coordinator
    petting.remove(id)
    log("N5 startle actor=\(id) threat=\(threat) refuge=\(refuge)")
    return true
  }
  func observeFearMouse(_ event: StageEvent) {
    guard !sessionLifecycle.locked else { return }
    guard case .pointerMove(let hit, let point, let time) = event else { return }
    defer { fearLastMouse = (point, time, hit) }
    guard let old = fearLastMouse, time > old.time, engine != nil else { return }
    let speed = hypot(point.x - old.point.x, point.y - old.point.y) / (time - old.time)
    for cat in visibleCats {
      let id = cat.package.id
      let entered = hit == id && old.hit != id
      _ = triggerFear(
        actor: id, threat: .mouseMotion(point: point, speed: speed, enteredMask: entered),
        now: time - engineStart)
    }
  }
  func observeFearWorld(now: Double) {
    guard engine != nil else { return }
    if let ball = toys?.target("ball"), let ground = ball.groundPosition {
      let speed = hypot(ball.velocity.x, ball.velocity.y)
      let landed = (fearLastBallHeight ?? 0) > 0.5 && ball.height <= 0.5
      fearLastBallHeight = ball.height
      for cat in visibleCats where displayMembership.sameDisplay(cat.package.id, "toy.ball") {
        let threat: FearThreat =
          landed ? .ballLanding(point: ground) : .ballPassing(point: ground, groundSpeed: speed)
        _ = triggerFear(actor: cat.package.id, threat: threat, now: now)
      }
    } else {
      fearLastBallHeight = nil
    }
    for sprinting in visibleCats {
      guard
        let clip = sprinting.package.clips.first(where: {
          $0.id == sprinting.mover.scheduler.activeClip
        }),
        clip.capabilities.contains("move.sprint")
      else { continue }
      for target in visibleCats
      where target.package.id != sprinting.package.id
        && displayMembership.sameDisplay(target.package.id, sprinting.package.id)
      {
        _ = triggerFear(
          actor: target.package.id, threat: .sprintingCat(point: sprinting.mover.foot), now: now)
      }
    }
  }
}
