import AppKit
import Body
import Core
import Foundation
import Mind
import RuntimeAdapters

@MainActor extension AppDelegate {
  func recoverActor(_ actor: String, error: Error) {
    guard let cat = cats.first(where: { $0.package.id == actor }) else { return }
    let script = engine?.reservations[actor] ?? "none"
    let pose = cat.mover.scheduler.pose
    let clip = cat.mover.scheduler.activeClip ?? "none"
    log("ERROR actor=\(actor) script=\(script) pose=\(pose) clip=\(clip) reason=\(error)")
    handlingRuntimes.removeValue(forKey: actor)
    actionQueue.removeAll { $0.command.actor == actor }
    if parkourRuns.removeValue(forKey: actor) != nil {
      parkourSchedule.abandoned(
        actor: actor, at: ProcessInfo.processInfo.systemUptime - engineStart)
      cat.platformFrontmost = false
      log("N5 parkour interrupted by handling actor=\(actor)")
    }
    toyCoordinator.cancel(actor: actor, sink: toys)
    releaseFolder(actor: actor)
    _ = food?.store.release(actor: actor)
    engine?.resetFailedActor(actor, at: ProcessInfo.processInfo.systemUptime - engineStart)
    do {
      try cat.mover.recoverToRest()
      cat.setHandlingVisual(nil, sway: false)
      requestRedraw("actor_error_recovery")
    } catch { log("ERROR actor=\(actor) recovery failed: \(error)") }
  }
  /// The pointer is sampled while captured even outside the cat. A missing up
  /// event is recovered from the real mouse button state.
  func updateHandlingGesture(
    actor: String, point: WorldPoint, time: Double, buttonDown: Bool
  ) -> [GestureEvent] {
    guard let cat = visibleCats.first(where: { $0.package.id == actor }), engine != nil else {
      pendingHandling = nil
      return []
    }
    let canHold: Bool
    switch HandlingClipSelector.select(
      character: cat.package, pose: cat.mover.scheduler.pose, mode: .hold)
    {
    case .animated: canHold = true
    default: canHold = false
    }
    let events = handlingGesture.update(
      point: point, time: time, buttonDown: buttonDown,
      jointPlaying: joint != nil, supportsHold: canHold, finishingJointChain: handlingWaitsForChain)
    var reactions: [GestureEvent] = []
    for event in events {
      switch event {
      case .tap(let id): reactions.append(.tap(id))
      case .began(let id, let mode): pendingHandling = (id, mode)
      case .moved(_, _, let pointer):
        do {
          // The next shared 24 Hz character tick renders the updated visual;
          // forcing a display-link redraw here would resubmit the stale sprite.
          try handlingRuntimes[actor]?.move(pointer: pointer, at: time)
        } catch { log("N4 handling movement failed actor=\(actor): \(error)") }
      case .ended:
        if args.contains("--debug") && args.contains("--handling-trace") {
          log("N4 handling-chain actor=\(actor) gestureEnded eventTime=\(time)")
        }
        pendingHandling = nil
        do {
          try handlingRuntimes[actor]?.release(at: time)
          requestRedraw("handling")
        } catch { log("N4 handling release failed actor=\(actor): \(error)") }
      case .cancelled: pendingHandling = nil
      }
    }
    if buttonDown, let pending = pendingHandling {
      if startHandling(actor: pending.actor, mode: pending.mode, point: point, time: time) {
        pendingHandling = nil
      }
    }
    return reactions
  }
  /// Returns false only when a social cleanup must finish before reservation.
  @discardableResult func startHandling(
    actor: String, mode: HandlingGesture.Kind, point: WorldPoint, time: Double
  ) -> Bool {
    guard let engine, let area = availableForActor(actor),
      let cat = visibleCats.first(where: { $0.package.id == actor })
    else { return true }
    if let current = handlingRuntimes[actor], !current.isReleased {
      return true  // Other input cannot interrupt a cat already in hand.
    }
    let previous = cat.lastPresentation?.frame
    let previousPose = cat.mover.scheduler.pose
    let previousActive = cat.mover.scheduler.activeClip ?? "none"
    guard engine.beginHandling(actor: actor, at: time - engineStart) else { return false }
    #if MYCATS_TEST_DRIVER
      if debugHarness.handlingProbe?.actor == actor { debugHarness.handlingProbeArmed = false }
    #endif
    actionQueue.removeAll { $0.command.actor == actor }
    if parkourRuns.removeValue(forKey: actor) != nil {
      parkourSchedule.abandoned(actor: actor, at: time - engineStart)
      cat.platformFrontmost = false
      log("N5 parkour interrupted by handling actor=\(actor)")
    }
    toyCoordinator.cancel(actor: actor, sink: toys)
    releaseFolder(actor: actor)
    _ = food?.store.release(actor: actor)
    petting.remove(actor)
    do {
      handlingRuntimes[actor] = try HandlingRuntime(
        cat: cat, mode: mode, pointer: point,
        at: time, bounds: area, parameters: handlingParameters, requirePresentation: true,
        trace: { [weak self] message in
          if self?.args.contains("--handling-trace") == true {
            self?.log("N4 handling-chain actor=\(actor) \(message)")
          }
        })
      log(
        "N4 handling started actor=\(actor) kind=\(mode.rawValue) previousPose=\(previousPose) previousClip=\(previous?.clip ?? "none") previousFrame=\(previous?.frame ?? -1) previousActive=\(previousActive)"
      )
      requestRedraw("handling")
    } catch {
      engine.endHandling(actor: actor, lifted: false, at: time - engineStart)
      manualHoldActors.remove(actor)
      log("N4 handling start failed actor=\(actor): \(error)")
    }
    return true
  }

}
