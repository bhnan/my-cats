import AppKit
import Body
import Core
import CoreVideo
import Darwin
import Foundation
import Mind
import PetPackKit
import Physics
import RuntimeAdapters
import Sense
import Stage

@MainActor extension AppDelegate {
  func tick(render: Bool = true) {
    guard !sessionLifecycle.sleeping else { return }
    var reasons: Set<String> = []
    defer {
      recordRenderDiagnostics(
        at: ProcessInfo.processInfo.systemUptime, reasons: reasons,
        displayCallback: render)
    }
    do {
      let monotonic = ProcessInfo.processInfo.systemUptime
      #if MYCATS_TEST_DRIVER
      sampleSafetyIconsIfRequested(now: monotonic)
      #endif
      for id in Array(pendingHiddenCharacters)
      where joint?.actors.contains(id) != true && engine?.canForgetActor(id) != false {
        setCharacterHidden(id, hide: true)
      }
      if !pendingPackageReloads.isEmpty, monotonic - lastPackageRetry >= 1, let stage {
        lastPackageRetry = monotonic
        do { try applyPendingPackages(stage: stage) } catch {
          log("M8 pending package error: \(error)")
        }
      }
      let steps = clock.advance(at: monotonic)
      var changed = forceRedraw
      if forceRedraw {
        if redrawReasons.isEmpty { reasons.insert("forced:unspecified") }
        for reason in redrawReasons { reasons.insert("forced:" + reason) }
      }
      forceRedraw = false
      redrawReasons.removeAll()
      if engine != nil && clock.tick % 12 < UInt64(max(steps, 1)) {
        pumpEngine()
      } else if processHostActions() {
        pumpEngine()
      }
      let pointer = NSEvent.mouseLocation
      let pointerPoint = WorldPoint(x: pointer.x, y: pointer.y)
      // A removed screen destroys its NSPanel and may take mouseUp with it.
      if pointerCaptureDisplayID == nil,
        handlingPressActor != nil || toys?.isDraggingBall == true || quickPress != nil || draggedPlacedTreat != nil,
        NSEvent.pressedMouseButtons & 1 == 0
      {
        if let actor = handlingPressActor {
          do { _ = try handlingRuntimes[actor]?.move(pointer: pointerPoint, at: monotonic) } catch {
            log("N4 final pointer update after display change failed actor=\(actor): \(error)")
          }
          _ = updateHandlingGesture(
            actor: actor, point: pointerPoint, time: monotonic, buttonDown: false)
          handlingPressActor = nil
          handlingWaitsForChain = false
        }
        if toys?.isDraggingBall == true {
          do {
            migrateDraggedBall(pointer: pointerPoint)
            try toys?.pointerMove(point: pointerPoint, time: monotonic)
            _ = try toys?.pointerUp(point: pointerPoint, time: monotonic)
          } catch {
            log("M6 release after display change failed: \(error)")
          }
        }
        if quickPress != nil {
          _ = handleQuickEvent(.pointerUp(character: nil, point: pointerPoint, time: monotonic))
        }
        if draggedPlacedTreat != nil {
          handleEvent(.pointerUp(character: nil, point: pointerPoint, time: monotonic))
        }
      }
      for runtime in Array(handlingRuntimes.values) {
        migrateHeldActor(runtime.actor, pointer: pointerPoint)
        do { _ = try runtime.move(pointer: pointerPoint, at: monotonic) } catch {
          recoverActor(runtime.actor, error: error)
        }
      }
      if toys?.isDraggingBall == true, pointerCaptureDisplayID == nil {
        do { try toys?.pointerMove(point: pointerPoint, time: monotonic) } catch {
          log("M6 dragged ball after display change failed: \(error)")
        }
      }
      let frozen = (joint?.startTick != nil) ? (joint?.actors ?? []) : []
      for cat in visibleCats where !frozen.contains(cat.package.id) {
        do {
          if let sprite = try cat.tick(steps: steps) {
            let previous = lastSprites[cat.package.id]
            if previous?.reference != sprite.reference || previous?.blend != sprite.blend
              || previous?.turnProgress != sprite.turnProgress
            {
              reasons.insert("character_frame_or_fade")
            }
            if previous?.foot != sprite.foot || previous?.facing != sprite.facing
              || previous?.rotation != sprite.rotation || previous?.groundFoot != sprite.groundFoot
            {
              reasons.insert("character_position_or_orientation")
            }
            if let previous, previous.hasSameRenderState(as: sprite) {
              // Keep the latest presentation for Body/Stage matching but do not
              // submit an identical held frame solely because the clock ticked.
              lastSprites[cat.package.id] = sprite
            } else {
              if previous != nil && previous?.reference == sprite.reference
                && previous?.blend == sprite.blend && previous?.turnProgress == sprite.turnProgress
                && previous?.foot == sprite.foot && previous?.facing == sprite.facing
                && previous?.rotation == sprite.rotation
                && previous?.groundFoot == sprite.groundFoot
              {
                reasons.insert("character_other_render_state")
              }
              lastSprites[cat.package.id] = sprite
              changed = true
            }
          }
        } catch { recoverActor(cat.package.id, error: error) }
      }
      if steps > 0 {
        for cat in visibleCats {
          let id = cat.package.id
          let purpose = cat.package.poses.first(where: { $0.name == cat.mover.scheduler.pose })?.purpose
          let stillStanding = purpose == .move && !cat.mover.isMoving
            && cat.mover.scheduler.activeClip == nil && handlingRuntimes[id] == nil
            && joint?.actors.contains(id) != true
          if standingWait.observe(actor: id, stillStanding: stillStanding, now: monotonic - engineStart) {
            do { try cat.mover.play("idle"); log("N132 standing wait actor=\(id) action=sit") }
            catch { recoverActor(id, error: error) }
          }
        }
        updateMovementTraces(now: monotonic - engineStart)
      }
      updateInterestBubbles(now: monotonic - engineStart)
      advanceParkour(now: monotonic - engineStart)
      for handlingRuntime in Array(handlingRuntimes.values) {
        do {
          try handlingRuntime.advance()
          if handlingRuntime.finished {
            let actor = handlingRuntime.actor
            if let outro = handlingRuntime.completedOutro,
              let cat = visibleCats.first(where: { $0.package.id == actor })
            {
              guard cat.handlingTerminalDisplayed(clip: outro) else { continue }
              if let frame = cat.lastPresentation?.frame {
                pendingHandlingTerminalFrames[actor] = frame
              }
            }
            handlingRuntimes.removeValue(forKey: actor)
            engine?.endHandling(
              actor: actor, lifted: handlingRuntime.mode == .lift,
              at: monotonic - engineStart)
            if handlingRuntime.mode == .lift {
              let mouse = NSEvent.mouseLocation
              _ = triggerFear(
                actor: actor, threat: .lifted(point: .init(x: mouse.x, y: mouse.y)),
                now: monotonic - engineStart)
            }
            if handlingRuntime.escaped,
              let snapshot = actorSnapshots().first(where: { $0.id == actor })
            {
              let mouse = NSEvent.mouseLocation
              let accepted =
                engine?.requestEscapeRun(
                  actor: snapshot,
                  from: .init(x: mouse.x, y: mouse.y), at: monotonic - engineStart) ?? false
              log("N5 hold escape actor=\(actor) runQueued=\(accepted)")
            }
            manualHoldActors.remove(actor)
            requestRedraw("handling_end")
            log("N4 handling ended actor=\(actor)")
            pumpEngine()
          }
        } catch { recoverActor(handlingRuntime.actor, error: error) }
      }
      let hadJoint = joint != nil
      if PairTimeline.shouldAdvance(sharedClockSteps: steps) {
        if let coordinator = socialCoordinator, let player = pairPlayer {
          cachedPairDisplay = try jointRenderer.advance(
            coordinator: coordinator, player: player, tick: clock.tick, cats: cats,
            lastSprites: &lastSprites, engine: engine, log: log)
        } else {
          cachedPairDisplay = nil
        }
      }
      let pairDisplay = cachedPairDisplay
      if hadJoint && PairTimeline.shouldAdvance(sharedClockSteps: steps) {
        changed = true
        reasons.insert("pair_frame")
      }
      let now = ProcessInfo.processInfo.systemUptime
      frameCount += 1
      if let stage, let toys,
        try toys.update(
          now: now, cats: visibleCats, stage: stage, screens: allSurfaces(),
          layout: desktopLayout(), membership: displayMembership)
      {
        changed = true
        reasons.insert("toy_physics_or_drag")
      }
      if let toys, toys.wandOut {
        let layout = desktopLayout()
        if displayMembership.owners["toy.wand"] == nil,
          let id = layout.display(at: pointerPoint)?.id
        {
          displayMembership.assign("toy.wand", to: id)
        } else if let change = displayMembership.drag(
          "toy.wand", pointer: pointerPoint, layout: layout)
        {
          log("screen changed entity=toy.wand from=\(change.from) to=\(change.to) via=drag")
        }
        let lureScreen = toys.target("lure").flatMap { layout.display(at: $0.position)?.id }
        if let previous = previousLureDisplayID, let lureScreen, previous != lureScreen {
          engine?.cancelToy(named: "lure", at: now - engineStart)
          pumpEngine()
        }
        previousLureDisplayID = lureScreen
      } else {
        displayMembership.remove("toy.wand")
        previousLureDisplayID = nil
      }
      observeFearWorld(now: now - engineStart)
      if args.contains("--m6-trace"), now - lastToyTrace >= 1, let toys {
        lastToyTrace = now
        for cat in cats {
          log(
            "M6 TRACE actor=\(cat.package.id) foot=(\(cat.mover.foot.x),\(cat.mover.foot.y)) facing=\(cat.mover.facing) pose=\(cat.mover.scheduler.pose) clip=\(cat.mover.scheduler.activeClip ?? "none")"
          )
        }
        for name in ["ball", "lure"] {
          if let t = toys.target(name) {
            log(
              "M6 TRACE toy=\(name) pos=(\(t.position.x),\(t.position.y)) velocity=(\(t.velocity.x),\(t.velocity.y)) radius=\(t.radius)"
            )
          }
        }
      }
      if now - lastSample >= 1 {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        let current =
          Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(
            usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
        lastCPU = (current - lastCPUTime) / (now - lastSample) * 100
        lastCPUTime = current
        lastSample = now
        lastFPS = frameCount
        frameCount = 0
        if debug {
          changed = true
          reasons.insert("debug_stats")
        }
      }
      if args.contains("--hittest-selftest") && !selftestDone && lastSprites.count == cats.count {
        var total = 0
        var failures = 0
        for cat in cats {
          guard let sprite = lastSprites[cat.package.id] else { continue }
          for item in HitTestSelfCheck.run(sprite, sittingHeight: cat.package.body.sittingHeight) {
            total += 1
            if item.expected != item.actual { failures += 1 }
            log(
              "HITTEST role=\(item.role) facing=\(item.facing) case=\(item.name) point=(\(item.point.x),\(item.point.y)) expected=\(item.expected) actual=\(item.actual)"
            )
          }
        }
        selftestDone = true
        log("HITTEST SUMMARY total=\(total) failures=\(failures)")
      }
      // Effect starts, expirations and held-state changes are visual changes
      // even if the current cat image is deliberately frozen.
      let effectTime = ProcessInfo.processInfo.systemUptime - engineStart
      var heldHearts = Set<String>()
      var heldZzz = Set<String>()
      for handlingRuntime in handlingRuntimes.values where handlingRuntime.isBeingHeld {
        guard let cat = visibleCats.first(where: { $0.package.id == handlingRuntime.actor }) else {
          continue
        }
        switch HeldEffect.resolve(cat.package.personalityV2) {
        case .hearts: heldHearts.insert(cat.package.id)
        case .zzz: heldZzz.insert(cat.package.id)
        case nil: break
        }
      }
      let nextHearts = petting.union(heartUntil.filter { $0.value > effectTime }.map(\.key))
        .union(heldHearts)
      var nextSleeping = Set(
        visibleCats.filter { $0.mover.scheduler.activeClip == "sleep" }.map { $0.package.id }
      ).union(zzzUntil.filter { $0.value > effectTime }.map(\.key))
      if let run = joint, run.timeline.scaleGroup == "cuddle", let id = pairPlayer?.package.id {
        nextSleeping.insert(id)
      }
      nextSleeping.formUnion(heldZzz)
      if let stage, stage.hearts != nextHearts || stage.sleeping != nextSleeping {
        changed = true
        reasons.insert("effects_changed")
      }
      if changed && !render {
        forceRedraw = true
        redrawReasons.formUnion(reasons)
        redrawReasons.insert("watchdog_deferred")
      }
      if changed && render {
        if let food {
          let lengths = visibleCats.map { $0.package.body.length * $0.scale }
          let average = lengths.isEmpty ? 100 : lengths.reduce(0, +) / Double(lengths.count)
          let sprites = food.sprites(bodyLength: average)
          #if MYCATS_TEST_DRIVER
            if args.contains("--debug") && args.contains("--multiscreen-trace") {
              for sprite in sprites {
                guard let r = sprite.visibleMaskBounds, lastTracedFoodBounds[sprite.id] != r else { continue }
                lastTracedFoodBounds[sprite.id] = r
                var hit: WorldPoint?
                for y in 0..<32 where hit == nil {
                  for x in 0..<32 {
                    let p = WorldPoint(x: r.minX + (Double(x) + 0.5) * (r.maxX - r.minX) / 32,
                                       y: r.minY + (Double(y) + 0.5) * (r.maxY - r.minY) / 32)
                    if sprite.hit(p) { hit = p; break }
                  }
                }
                if let hit {
                  log("SCREEN_FOOD id=\(sprite.id) hitX=\(hit.x) hitY=\(hit.y) groundX=\(sprite.foot.x) groundY=\(sprite.foot.y)")
                }
              }
            }
          #endif
          for (id, surface) in allSurfaces() {
            surface.setFoodSprites(
              sprites.filter {
                (displayMembership.owners[$0.id] ?? displayGeometry?.id) == id
              })
          }
        } else {
          for surface in allSurfaces().values { surface.setFoodSprites([]) }
        }
        for (id, surface) in allSurfaces() {
          surface.hearts = nextHearts.filter {
            (displayMembership.owners[$0] ?? displayGeometry?.id) == id
          }
          surface.sleeping = nextSleeping.filter {
            (displayMembership.owners[$0] ?? displayGeometry?.id) == id
          }
        }
        if debug {
          let scriptInfo = visibleCats.map { cat -> String in
            let id = cat.package.id
            let script = engine?.reservations[id] ?? "无"
            let step =
              actionQueue.first(where: { $0.command.actor == id }).map {
                String(describing: $0.command.action)
              } ?? "等待"
            return "\(preferences.displayNames[id] ?? cat.package.name)：\(script) / \(step)"
          }
          stage?.debugSummary =
            ([String(format: "%d fps  CPU %.1f%%", lastFPS, lastCPU)] + scriptInfo).joined(
              separator: "\n")
          let routes = visibleCats.map { [$0.mover.foot] + $0.mover.plannedRoute }
          let collisions = visibleCats.compactMap { cat -> [WorldPoint]? in
            guard
              let pose = cat.package.poses.first(where: { $0.name == cat.mover.scheduler.pose }),
              let points = pose.collision.points
            else { return nil }
            let axis = pose.mirrorAxisX ?? pose.foot.x
            return points.map { p in
              let x = cat.mover.facing == .left ? 2 * axis - p.x - pose.foot.x : p.x - pose.foot.x
              return WorldPoint(
                x: cat.mover.foot.x + x * cat.scale,
                y: cat.mover.foot.y + (pose.foot.y - p.y) * cat.scale)
            }
          }
          stage?.setDebugGeometry(
            candidates: debugLandingCandidates.values.flatMap { $0 }, routes: routes,
            collisions: collisions)
        }
        if let id = displayGeometry?.id {
          bridge?.configureDisplays(
            primaryID: id, others: secondaryStages, actorDisplays: displayMembership.owners)
        }
        bridge?.prepare(
          Array(lastSprites.values), hidden: pairDisplay?.hidden ?? [],
          transition: pairDisplay?.transition, pair: pairDisplay?.pair)
        do {
          try publisher?.publish(visibleCats.compactMap(\.lastPresentation))
        } catch {
          log("G3 render failed: \(error)")
          setDisplayWarning("画面恢复失败，正在使用后备时钟")
          displayLink?.invalidate()
          displayLink = nil
          displayHeartbeat.lost(at: monotonic)
          requestRedraw("render_recovery")
          return
        }
        if args.contains("--debug") && args.contains("--multiscreen-trace"),
          monotonic - lastScreenHitTrace >= 0.4
        {
          lastScreenHitTrace = monotonic
          for cat in visibleCats {
            guard let sprite = lastSprites[cat.package.id], let bounds = sprite.visibleMaskBounds,
              let display = displayMembership.owners[cat.package.id]
            else { continue }
            let cx = (bounds.minX + bounds.maxX) / 2
            let cy = (bounds.minY + bounds.maxY) / 2
            var best: WorldPoint?
            var bestDistance = Double.infinity
            for y in 0..<21 {
              for x in 0..<21 {
                let p = WorldPoint(
                  x: bounds.minX + (Double(x) + 0.5) * (bounds.maxX - bounds.minX) / 21,
                  y: bounds.minY + (Double(y) + 0.5) * (bounds.maxY - bounds.minY) / 21)
                let distance = hypot(p.x - cx, p.y - cy)
                if distance < bestDistance && sprite.hit(p) {
                  best = p
                  bestDistance = distance
                }
              }
            }
            if let best {
              log(
                "SCREEN_HITBOX actor=\(cat.package.id) display=\(display) x=\(best.x) y=\(best.y)")
            }
          }
        }
        if args.contains("--debug") && args.contains("--handling-trace") {
          for (actor, ref) in pendingHandlingTerminalFrames {
            log("N4 handling-terminal-published actor=\(actor) clip=\(ref.clip) frame=\(ref.frame)")
          }
          let pointer = NSEvent.mouseLocation
          for runtime in handlingRuntimes.values {
            let grip = runtime.gripPosition
            let sprite = lastSprites[runtime.actor]
            let ref = sprite?.reference
            log(
              String(
                format:
                  "N4 handling-trace actor=%@ clip=%@ frame=%d gripDistance=%.3f spriteX=%.3f spriteY=%.3f",
                runtime.actor,
                ref?.clip ?? "none", ref?.frame ?? -1,
                hypot(grip.x - pointer.x, grip.y - pointer.y), sprite?.foot.x ?? 0,
                sprite?.foot.y ?? 0
              ))
          }
        }
        pendingHandlingTerminalFrames.removeAll()
        #if MYCATS_TEST_DRIVER
          if let probe = debugHarness.handlingProbe, !debugHarness.handlingProbeReported,
            let sprite = lastSprites[probe.actor], let ref = sprite.reference,
            let cat = cats.first(where: { $0.package.id == probe.actor })
          {
            let matches: Bool
            switch probe.state {
            case "idle": matches = ref.clip == "idle"
            case "sleep": matches = ref.clip == "sleep"
            case "walk": matches = ref.clip == "walk" && cat.mover.isMoving
            case "startle":
              matches =
                cat.package.clips.first(where: { $0.id == ref.clip })?.capabilities.contains(
                  "fear.startle") == true
            case "strike":
              matches =
                cat.package.clips.first(where: { $0.id == ref.clip })?.capabilities.contains(
                  "play.strike.forward") == true
            default: matches = false
            }
            if matches, let bounds = sprite.visibleMaskBounds {
              let centerX: Double = (bounds.minX + bounds.maxX) / 2
              let centerY: Double = (bounds.minY + bounds.maxY) / 2
              let stepX: Double = (bounds.maxX - bounds.minX) / 21
              let stepY: Double = (bounds.maxY - bounds.minY) / 21
              var best: WorldPoint?
              var bestDistance = Double.infinity
              for y in 0..<21 {
                for x in 0..<21 {
                  let point = WorldPoint(
                    x: bounds.minX + (Double(x) + 0.5) * stepX,
                    y: bounds.minY + (Double(y) + 0.5) * stepY)
                  let distance = hypot(point.x - centerX, point.y - centerY)
                  if distance < bestDistance && sprite.hit(point) {
                    best = point
                    bestDistance = distance
                  }
                }
              }
              if let point = best {
                debugHarness.handlingProbeReported = true
                let activeScript = engine?.reservations[probe.actor] ?? "none"
                log(
                  "N4 PROBE REPORT actor=\(probe.actor) state=\(probe.state) script=\(activeScript) clip=\(ref.clip) frame=\(ref.frame) hitX=\(point.x) hitY=\(point.y) spriteX=\(sprite.foot.x) spriteY=\(sprite.foot.y)"
                )
              }
            }
          }
        #endif
        for cat in cats {
          guard let ref = cat.lastPresentation?.frame else { continue }
          let previous = publishedRefs[cat.package.id]
          if previous?.clip != ref.clip || previous?.segment != ref.segment {
            log("PRESENT \(cat.package.id) \(ref.clip)/\(ref.segment)/\(ref.frame)")
          }
          publishedRefs[cat.package.id] = ref
        }
      }
    } catch {
      log("ERROR shared tick failed without terminating app: \(error)")
    }
  }
}
