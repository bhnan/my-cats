import AppKit
import Body
import Core
import Foundation
import Mind
import RuntimeAdapters
import Stage

@MainActor extension AppDelegate {
  /// Keep disabled quick actions visibly grey while a critical interaction owns the cat.
  private func quickInteractionBlocked(actor id: String) -> Bool {
    QuickInteractionPolicy.blocked(
      handling: handlingRuntimes[id] != nil, pendingHandling: pendingHandling?.actor == id,
      joint: joint != nil, paused: pausedAt != nil, draggingBall: toys?.isDraggingBall == true,
      parkour: parkourRuns[id] != nil, startled: engine?.isStartlePendingOrActive(actor: id) == true
    )
  }

  /// Drives the pure quick-bar state from the same binary-mask hit used by Stage.
  func updateQuickBar(hit: String?, point: WorldPoint, time: Double) {
    let speed: Double
    if let previous = quickLastPointer, time > previous.time {
      speed = hypot(point.x - previous.point.x, point.y - previous.point.y) / (time - previous.time)
    } else {
      speed = 0
    }
    quickLastPointer = (point, time)
    let hitCat = visibleCats.first { $0.package.id == hit }
    let actor = quickBar.actor.flatMap { id in visibleCats.first { $0.package.id == id } } ?? hitCat
    let clip = actor.flatMap { cat in
      cat.package.clips.first { $0.id == cat.mover.scheduler.activeClip }
    }
    let suppressed = quickPress != nil
    let blocked = QuickInteractionPolicy.displayBlocked(
      interactionBlocked: actor.map { quickInteractionBlocked(actor: $0.package.id) } ?? false,
      clipCapabilities: clip?.capabilities ?? [])
    let canHold: Bool
    if let actor {
      if case .animated = HandlingClipSelector.select(
        character: actor.package, pose: actor.mover.scheduler.pose, mode: .hold)
      {
        canHold = true
      } else {
        canHold = false
      }
    } else {
      canHold = false
    }
    quickBar.update(
      now: time, pointer: point, speed: speed, hitActor: hitCat?.package.id,
      actorBounds: actor.flatMap { lastSprites[$0.package.id]?.visibleMaskBounds },
      symbols: actor?.package.quickActions ?? [], enabled: preferences.showQuickActions,
      suppressed: suppressed, treatCount: food?.store.treats.count ?? 0,
      hasBall: toys != nil, hasWand: toys != nil, canHold: canHold, hasFood: food != nil,
      canParkour: actor.map { cat in
        let caps = Set(cat.package.clips.flatMap(\.capabilities))
        return ["zoom.in", "move.sprint", "zoom.out"].allSatisfy(caps.contains)
      } ?? false,
      interactionBlocked: blocked,
      parkourAvailable: actor.map {
        cat in
        QuickInteractionPolicy.parkourAvailable(
          engineAccepts: engine?.canRequestParkour(actor: cat.package.id) ?? false,
          eating: food?.store.isEating(actor: cat.package.id) == true,
          sleeping: cat.package.poses.first(where: { $0.name == cat.mover.scheduler.pose })?.purpose
            == .sleep)
      } ?? false, ballOut: toys?.ballOut == true, wandOut: toys?.wandOut == true)
    let buttons = quickBar.buttons.compactMap { button -> StageQuickButton? in
      guard let actor = quickBar.actor else { return nil }
      let label = ToyQuickToggle.label(
        button.symbol, ballOut: toys?.ballOut == true, wandOut: toys?.wandOut == true)
      return StageQuickButton(
        actor: actor, symbol: label, frame: button.frame,
        enabled: button.enabled)
    }
    if args.contains("--debug") && args.contains("--multiscreen-trace"),
      buttons != lastTracedQuickButtons
    {
      lastTracedQuickButtons = buttons
      let details = buttons.map { button in
        "\(button.symbol):\((button.frame.minX + button.frame.maxX) / 2):\((button.frame.minY + button.frame.maxY) / 2):\(button.enabled)"
      }.joined(separator: ",")
      log("SCREEN_QUICK actor=\(quickBar.actor ?? "none") buttons=\(details)")
    }
    let target = quickBar.actor.flatMap { displayMembership.owners[$0] } ?? displayGeometry?.id
    stage?.setQuickActionButtons(target == displayGeometry?.id ? buttons : [])
    for (id, surface) in secondaryStages {
      surface.setQuickActionButtons(target == id ? buttons : [])
    }
  }

  /// Returns true only when this event belongs to a quick action or a latched
  /// no-button hold; ordinary cat and toy events continue through their path.
  func handleQuickEvent(_ event: StageEvent) -> Bool {
    switch event {
    case .pointerDown(let id, let point, let time):
      if manualHoldActors.contains(id), let runtime = handlingRuntimes[id] {
        do { try runtime.release(at: time) } catch {
          log("N4 manual hold release failed actor=\(id): \(error)")
        }
        manualHoldActors.remove(id)
        requestRedraw("quick_interaction")
        return true
      }
      guard id.hasPrefix("quick:"), let actor = quickBar.actor,
        let symbol = quickBar.hit(point)
      else { return id.hasPrefix("quick:") }
      let dismiss = ToyQuickToggle.isDismiss(
        symbol, ballOut: toys?.ballOut == true, wandOut: toys?.wandOut == true)
      guard dismiss || !quickInteractionBlocked(actor: actor) else {
        log("N4 quick ignored while disabled actor=\(actor) action=\(symbol)")
        return true
      }
      quickPress = QuickPress(actor: actor, symbol: symbol, start: point)
      return true
    case .pointerMove(let id, let point, let time):
      if !manualHoldActors.isEmpty && handlingPressActor == nil {
        if let pending = pendingHandling,
          startHandling(actor: pending.actor, mode: pending.mode, point: point, time: time)
        {
          pendingHandling = nil
        }
        do {
          // The next shared 24 Hz character tick renders the updated visual;
          // forcing a display-link redraw here would resubmit the stale sprite.
          for actor in manualHoldActors {
            try handlingRuntimes[actor]?.move(pointer: point, at: time)
          }
        } catch { log("N4 manual hold movement failed: \(error)") }
        updateQuickBar(hit: nil, point: point, time: time)
        return true
      }
      if var press = quickPress {
        if press.symbol != "🍗" && hypot(point.x - press.start.x, point.y - press.start.y) > 5 {
          press.dragged = true
        }
        if press.symbol == "🍗", let food, let stage,
          let cat = visibleCats.first(where: { $0.package.id == press.actor })
        {
          let layout = desktopLayout()
          let screen = layout.display(at: point, retaining: displayMembership.owners[press.actor])
          let bounds = screen?.available ?? stage.available
          if !press.dragged && hypot(point.x - press.start.x, point.y - press.start.y) > 5 {
            press.dragged = true
            if case .placed(let id, _) = food.store.place(
              point, bounds: bounds,
              bodyLength: cat.package.body.length * cat.scale, dragging: true)
            {
              press.draggedTreat = id
              if let displayID = screen?.id {
                displayMembership.assign("food.\(id)", to: displayID)
              }
              requestRedraw("quick_interaction")
            }
          }
          if let id = press.draggedTreat {
            if let change = displayMembership.drag("food.\(id)", pointer: point, layout: layout) {
              log("screen changed entity=food.\(id) from=\(change.from) to=\(change.to) via=drag")
            }
            let before = food.store.treats.first(where: { $0.id == id })?.ground
            _ = food.store.drag(id, to: point, bounds: bounds)
            if food.store.treats.first(where: { $0.id == id })?.ground != before {
              requestRedraw("quick_interaction")
            }
          }
        }
        quickPress = press
        updateQuickBar(hit: nil, point: point, time: time)
        return true
      }
      updateQuickBar(hit: id, point: point, time: time)
      return false
    case .pointerUp(_, let point, let time):
      guard let press = quickPress else { return false }
      quickPress = nil
      let dismiss = ToyQuickToggle.isDismiss(
        press.symbol, ballOut: toys?.ballOut == true, wandOut: toys?.wandOut == true)
      if !dismiss && quickInteractionBlocked(actor: press.actor), press.draggedTreat == nil {
        log("N4 quick disabled before release actor=\(press.actor) action=\(press.symbol)")
        return true
      }
      if let id = press.draggedTreat {
        _ = food?.store.drop(id)
        requestRedraw("quick_interaction")
        log("N4 quick treat dropped id=\(id)")
      } else if !press.dragged {
        performQuickAction(press.symbol, actor: press.actor, point: point, time: time)
      }
      rebuildStatusMenu()
      return true
    default: return false
    }
  }

  func performQuickAction(_ symbol: String, actor id: String, point: WorldPoint, time: Double) {
    guard let cat = visibleCats.first(where: { $0.package.id == id }), let stage else { return }
    let length = cat.package.body.length * cat.scale
    let bounds = availableForActor(id) ?? stage.available
    do {
      log("N4 quick actor=\(id) action=\(symbol)")
      switch symbol {
      case "🍗":
        guard
          let p = QuickActionBar.foodPoint(
            foot: cat.mover.foot, facing: cat.mover.facing,
            bodyLength: length, bounds: bounds)
        else { return }
        if let event = food?.store.place(p, bounds: bounds, bodyLength: length) {
          if case .placed(let treatID, _) = event, let screen = displayMembership.owners[id] {
            displayMembership.assign("food.\(treatID)", to: screen)
          }
          log("N4 quick treat \(event)")
          requestRedraw("quick_interaction")
        }
      case "🧶":
        switch ToyQuickToggle.ballAction(isOut: toys?.ballOut == true) {
        case .putAway: dismissBall(via: "quick")
        case .roll:
          if let displayID = displayMembership.owners[id],
            let area = desktopLayout().display(id: displayID)?.available
          {
            try toys?.updateGroundBounds(area)
            displayMembership.assign("toy.ball", to: displayID)
          }
          try toys?.rollBall(toward: cat)
        }
      case "🪶":
        if toys?.wandOut == true {
          dismissWand(via: "quick")
        } else {
          try toys?.takeWand(mouse: point)
          for surface in allSurfaces().values {
            surface.setWandClickCapture(toys?.wandOut == true)
            if toys?.wandOut == true { surface.setInputMonitoring(true) }
          }
        }
      case "🤗":
        manualHoldActors.insert(id)
        if !startHandling(actor: id, mode: .hold, point: point, time: time) {
          pendingHandling = (actor: id, mode: .hold)
        }
      case "⚡":
        if !startParkour(actor: id, trigger: .quickAction, now: time - engineStart) {
          log("N4 quick could not start actor=\(id) action=⚡")
        }
      default: break
      }
    } catch { log("N4 quick action failed actor=\(id) action=\(symbol): \(error)") }
  }
}
