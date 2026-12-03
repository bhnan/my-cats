import AppKit
import Core
import Mind
import RuntimeAdapters
import Stage

@MainActor extension AppDelegate {
  func startInterest(actor: String, target: InterestTracker.Target, reason: String) {
    interestTracker.begin(actor: actor, target: target)
    interestEpisodes[actor] = InterestEpisode(target: target)
    log("interest actor=\(actor) target=\(target.rawValue) interested=true reason=\(reason)")
  }

  func declineInterest(actor: String, target: InterestTracker.Target, reason: String, now: Double) {
    guard interestEpisodes[actor] == nil,
      interestTracker.decline(actor: actor, target: target, at: now) else { return }
    log("interest actor=\(actor) target=\(target.rawValue) interested=false reason=\(reason)")
  }

  func updateInterestBubbles(now: Double) {
    for cat in visibleCats {
      let id = cat.package.id
      guard var episode = interestEpisodes[id] else { continue }
      let reservation = engine?.reservations[id] ?? ""
      let ours: Bool
      switch episode.target {
      case .food: ours = reservation.hasPrefix("__food_")
      case .ball: ours = reservation == "toy_ball"
      case .lure: ours = reservation == "toy_lure"
      case .folder: ours = reservation.hasPrefix("folder_")
      }
      if ours { episode.observedReservation = true; interestEpisodes[id] = episode }
      let clip = cat.mover.scheduler.activeClip ?? ""
      let arrived: Bool
      switch episode.target {
      case .food: arrived = clip == "eat_start" || clip == "bat"
      case .ball, .lure: arrived = ["pounce", "bat", "swat", "jump_catch"].contains(clip)
      case .folder: arrived = !cat.mover.isMoving && ["sit_down", "sleep", "lie_down"].contains(clip)
      }
      if arrived && ours {
        interestTracker.arrive(actor: id, at: now)
        interestEpisodes.removeValue(forKey: id)
      } else if episode.observedReservation && !ours {
        interestTracker.abandon(actor: id, at: now)
        interestEpisodes.removeValue(forKey: id)
        log("interest actor=\(id) target=\(episode.target.rawValue) interested=false reason=abandoned")
      }
    }
    var byScreen: [UInt32: [StageInterestBubble]] = [:]
    for cat in visibleCats {
      let id = cat.package.id
      let pose = cat.package.poses.first { $0.name == cat.mover.scheduler.pose }?.purpose
      let suppressed = !preferences.showInterestBubbles || pose == .sleep
        || handlingRuntimes[id] != nil || (quickBar.actor == id && !quickBar.buttons.isEmpty)
      guard let bubble = interestTracker.bubble(actor: id, at: now, suppressed: suppressed),
        let sprite = lastSprites[id], let bounds = sprite.visibleMaskBounds,
        let display = displayMembership.owners[id]
      else { continue }
      let symbol: String
      switch bubble.target {
      case .food: symbol = "🍗"
      case .ball: symbol = "🧶"
      case .lure: symbol = "🪶"
      case .folder: symbol = "📁"
      }
      let x = (bounds.minX + bounds.maxX) / 2 + (cat.mover.facing == .right ? 18 : -18)
      byScreen[display, default: []].append(.init(
        actor: id, symbol: symbol, center: .init(x: x, y: bounds.maxY + 25),
        interested: bubble.interested, opacity: bubble.alpha))
    }
    for (id, surface) in allSurfaces() { surface.setInterestBubbles(byScreen[id] ?? []) }
  }
}

@MainActor extension AppDelegate {
  func updateMovementTraces(now: Double) {
    for cat in visibleCats {
      let id = cat.package.id
      let moving = cat.mover.isMoving
      let clipID = cat.lastPresentation?.frame.clip
      if moving && movementTraces[id] == nil {
        let clip = cat.package.clips.first { $0.id == clipID }
        // A queued move can wait for sniffing or another pre-trip clip. The
        // movement trace starts only when standing up or the gait itself begins.
        guard clipID == "stand_up" || clip?.type == .gait else { continue }
        let script = engine?.reservations[id] ?? "unknown"
        let purpose: String
        if script.hasPrefix("__food_") { purpose = "food" }
        else if script == "toy_ball" { purpose = "ball" }
        else if script == "toy_lure" { purpose = "lure" }
        else if script.hasPrefix("folder_") { purpose = "folder" }
        else { purpose = script }
        movementTraces[id] = MovementTrace(
          start: lastSprites[id]?.foot ?? cat.mover.foot,
          goal: cat.mover.plannedRoute.last, purpose: purpose)
      }
      guard var trace = movementTraces[id] else { continue }
      if moving { movementTraceEndedAt.removeValue(forKey: id) }
      else if movementTraceEndedAt[id] == nil { movementTraceEndedAt[id] = now }
      let activeClip = cat.package.clips.first { $0.id == clipID }
      let turning = cat.mover.turnProgress != nil
        || (activeClip?.capabilities.contains("move.skid") ?? false)
      trace.observe(foot: cat.mover.foot, goal: cat.mover.plannedRoute.last, clip: clipID,
                    now: now, moving: moving, turning: turning)
      let clip = cat.package.clips.first { $0.id == clipID }
      let destinationStarted = !moving && clip != nil && clip?.type != .gait
      if let end = movementTraceEndedAt[id], destinationStarted || now - end >= 1 {
        let stops = trace.pauses.map { String(format: "%.3f", $0) }.joined(separator: ",")
        let windows = trace.pauseWindows.map { String(format: "%.3f-%.3f", $0.lowerBound + engineStart, $0.upperBound + engineStart) }.joined(separator: ",")
        log("move actor=\(id) start=\(trace.start) goal=\(String(describing: trace.goal)) purpose=\(trace.purpose) clips=\(trace.clips.joined(separator: ",")) pauses=\(trace.pauses.count) pauseSec=[\(stops)] pauseUptime=[\(windows)]")
        movementTraces.removeValue(forKey: id)
        movementTraceEndedAt.removeValue(forKey: id)
      } else { movementTraces[id] = trace }
    }
  }
}
