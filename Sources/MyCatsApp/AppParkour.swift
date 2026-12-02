import AppKit
import Core
import Foundation
import Mind
import PetPackKit
import RuntimeAdapters

@MainActor extension AppDelegate {
  private func parkourPlatforms(for cat: CharacterPresentationAdapter) -> [ParkourPlatform] {
    guard let snapshot = worldForActor(cat.package.id) else { return [] }
    return ParkourPlatforms.candidates(
      snapshot: snapshot, bodyLength: cat.package.body.length * cat.scale,
      sittingHeight: cat.package.body.sittingHeight * cat.scale,
      occupiedFolders: occupiedFolderIDs)
  }

  @discardableResult func startParkour(actor id: String, trigger: ParkourTrigger, now: Double)
    -> Bool
  {
    guard !sessionLifecycle.locked, parkourRuns[id] == nil, let engine, worldSnapshot != nil,
      let cat = visibleCats.first(where: { $0.package.id == id }),
      let actor = actorSnapshots().first(where: { $0.id == id }),
      engine.canRequestParkour(actor: id)
    else { return false }
    let movingMask = lastSprites[id]?.visibleMaskBounds
    let halfWidth =
      movingMask.map {
        max(abs($0.minX - actor.foot.x), abs($0.maxX - actor.foot.x))
      } ?? actor.bodyLength
    let height =
      movingMask.map {
        max(abs($0.minY - actor.foot.y), abs($0.maxY - actor.foot.y))
      } ?? cat.package.body.sittingHeight * cat.scale
    // Planner checks the foot path; expand a held cat by the moving cat's
    // silhouette so an apparently clear foot path cannot cross its body.
    let heldAreas = visibleCats.filter {
      $0.package.id != id && displayMembership.sameDisplay(id, $0.package.id)
        && handlingRuntimes[$0.package.id] != nil
    }.compactMap { lastSprites[$0.package.id]?.visibleMaskBounds }.map {
      WorldRect(
        minX: $0.minX - halfWidth, minY: $0.minY - height,
        maxX: $0.maxX + halfWidth, maxY: $0.maxY + height)
    }
    var params = ParkourParameters()
    if let jump = cat.package.body.jump {
      params.maxHorizontalBodies = jump.forwardBodyLengths
      params.maxUpSittingHeights = jump.upSittingHeights
    }
    let schedule = ParkourScheduleConfig(personality: cat.package.personalityV2 ?? [:])
    if let schedule {
      params.minimumDuration = schedule.durationSeconds.lowerBound
      params.maximumDuration = schedule.durationSeconds.upperBound
    }
    guard
      let plan = ParkourPlanner.plan(
        from: actor.foot, area: cat.bounds, bodyLength: actor.bodyLength,
        sittingHeight: cat.package.body.sittingHeight * cat.scale,
        platforms: parkourPlatforms(for: cat), heldExclusions: heldAreas,
        canJump: actor.capabilities.contains("move.jump"),
        canSkid: actor.capabilities.contains("move.skid"), parameters: params,
        estimate: { candidate in
          do {
            return try cat.mover.estimateParkour(
              candidate.instructions(
                startFacing: actor.facing, canSkid: actor.capabilities.contains("move.skid")))
          } catch {
            self.log("N5 parkour estimate failed actor=\(id) reason=\(error)")
            return nil
          }
        })
    else {
      log("N5 parkour rejected actor=\(id) reason=no safe route")
      return false
    }
    var director = ParkourDirector()
    guard
      director.begin(
        plan: plan, capabilities: actor.capabilities, now: now, trigger: trigger,
        play: actor.needs?.play ?? 0, energy: actor.needs?.energy ?? 0),
      engine.requestParkour(actor: actor, plan: plan, trigger: trigger, at: now)
    else { return false }
    parkourRuns[id] = ParkourRuntime(
      director: director, plan: plan, groundY: actor.foot.y, requestedAt: now)
    if schedule != nil { parkourSchedule.started(actor: id) }
    log(
      "N5 parkour actor=\(id) trigger=\(trigger) seconds=\(plan.estimatedSeconds) route=\(plan.steps)"
    )
    return true
  }

  func considerParkour(now: Double) {
    guard !sessionLifecycle.locked else { return }
    let actors = actorSnapshots()
    for cat in visibleCats {
      guard let actor = actors.first(where: { $0.id == cat.package.id }),
        let config = ParkourScheduleConfig(personality: cat.package.personalityV2 ?? [:]),
        parkourSchedule.due(actor: actor, now: now, config: config)
      else { continue }
      _ = startParkour(actor: actor.id, trigger: .automatic, now: now)
    }
  }

  /// A lock screen has no desktop platforms and cannot start a new parkour.
  func stopParkourForLock(now: Double) {
    guard let engine else { return }
    for id in Array(parkourRuns.keys) {
      guard var run = parkourRuns[id], let cat = cats.first(where: { $0.package.id == id }) else { continue }
      if run.dropping { continue }
      if run.director.occupiedPlatform != nil || run.pendingLanding != nil {
        parkourEmergencyDrop(id: id, reason: "screen locked; platform unavailable", now: now)
        continue
      }
      actionQueue.removeAll { $0.command.actor == id }
      engine.beginParkourRecovery(actor: id, at: now)
      do {
        try cat.mover.stop()
        run.dropping = true
        parkourRuns[id] = run
        log("N5 parkour stopped actor=\(id) reason=screen locked")
      } catch {
        engine.endParkourRecovery(actor: id, at: now)
        parkourRuns.removeValue(forKey: id)
        recoverActor(id, error: error)
      }
    }
  }

  /// Detect the current planned landing before the next scheduler step starts.
  func advanceParkour(now: Double) {
    guard let engine else { return }
    for id in Array(parkourRuns.keys) {
      guard var run = parkourRuns[id], let cat = cats.first(where: { $0.package.id == id }) else {
        parkourRuns[id] = nil
        continue
      }
      let item = actionQueue.first(where: { item in
        guard item.command.actor == id else { return false }
        if case .goWithGait(_, let gait) = item.command.action { return gait == "parkourJump" }
        return false
      })
      let jump: ParkourRuntime.Jump?
      if let item, case .goWithGait(let point, _) = item.command.action {
        jump = .init(token: item.command.token, target: point, started: item.hasStarted)
      } else {
        jump = nil
      }
      let effect = run.advance(
        now: now, actor: id, reservation: engine.reservations[id],
        moving: cat.mover.isMoving, jump: jump, platforms: parkourPlatforms(for: cat))
      parkourRuns[id] = run
      switch effect {
      case .none: break
      case .finished(let recovery):
        finishParkourTimer(actor: id, cat: cat, at: now)
        if recovery { engine.endParkourRecovery(actor: id, at: now) }
        cat.platformFrontmost = false
        parkourRuns[id] = nil
        requestRedraw("parkour_platform")
      case .abandoned:
        log("N5 parkour abandoned actor=\(id) reason=reservation did not start")
        parkourSchedule.abandoned(actor: id, at: now)
        parkourRuns[id] = nil
      case .frontmost(let front):
        if cat.platformFrontmost != front {
          cat.platformFrontmost = front
          requestRedraw("parkour_platform")
        }
      case .emergency(let reason):
        parkourEmergencyDrop(id: id, reason: reason, now: now)
      }
    }
  }

  private func finishParkourTimer(actor: String, cat: CharacterPresentationAdapter, at now: Double)
  {
    if let config = ParkourScheduleConfig(personality: cat.package.personalityV2 ?? [:]) {
      parkourSchedule.finished(actor: actor, at: now, config: config)
      log("N5 parkour finished actor=\(actor) next interval from completion")
    }
  }

  func parkourWorldChanged(now: Double) {
    for id in Array(parkourRuns.keys) {
      guard var run = parkourRuns[id], !run.dropping,
        let cat = cats.first(where: { $0.package.id == id })
      else { continue }
      let platforms = parkourPlatforms(for: cat)
      let result = run.worldChanged(
        foot: cat.mover.foot, platforms: platforms,
        bodyLength: cat.package.body.length * cat.scale, ground: cat.bounds)
      parkourRuns[id] = run
      switch result {
      case .none: break
      case .follow(let foot):
        do {
          try cat.mover.followPlatform(to: foot)
          parkourEmergencyDrop(id: id, reason: "platform moved; end route safely", now: now)
        } catch {
          log("N5 parkour platform follow failed actor=\(id) error=\(error)")
          parkourEmergencyDrop(id: id, reason: "platform follow failed", now: now)
        }
      case .emergency(let reason):
        parkourEmergencyDrop(id: id, reason: reason, now: now)
      }
    }
  }

  private func parkourEmergencyDrop(id: String, reason: String, now: Double) {
    guard var run = parkourRuns[id], let cat = cats.first(where: { $0.package.id == id }),
      let engine
    else { return }
    actionQueue.removeAll { $0.command.actor == id }
    engine.beginParkourRecovery(actor: id, at: now)
    let foot = cat.mover.foot
    let target = run.emergencyTarget(foot: foot, bounds: cat.bounds)
    do {
      try cat.mover.fall(
        to: target,
        maxRise: (cat.package.body.jump?.upSittingHeights ?? 2.5)
          * cat.package.body.sittingHeight * cat.scale, duration: 0.6)
      run.dropping = true
      run.pendingLanding = nil
      run.director.landed(on: nil)
      cat.platformFrontmost = false
      parkourRuns[id] = run
      requestRedraw("parkour_platform")
      log("N5 parkour emergency actor=\(id) reason=\(reason) target=\(target)")
    } catch {
      finishParkourTimer(actor: id, cat: cat, at: now)
      engine.endParkourRecovery(actor: id, at: now)
      cat.platformFrontmost = false
      parkourRuns[id] = nil
      log("N5 ERROR parkour emergency actor=\(id) reason=\(reason) error=\(error)")
    }
  }
}
