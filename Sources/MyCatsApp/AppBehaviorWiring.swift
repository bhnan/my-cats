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
  func restingFootprint(_ cat: CharacterPresentationAdapter) -> WorldRect {
    CharacterFootBounds.restingCollisionFootprint(
      package: cat.package, scale: cat.scale, facing: cat.mover.facing)
  }
  func applyWorldSnapshot(_ snapshot: WorldSnapshot) {
    worldSnapshot = snapshot
    engine?.updateWorldSnapshot(snapshot)
    for (id, surface) in allSurfaces() {
      guard let scoped = worldSensor?.snapshot(forDisplay: id) else { continue }
      surface.setFolders(scoped.folders)
    }
    parkourWorldChanged(now: ProcessInfo.processInfo.systemUptime - engineStart)
    for (id, coordinator) in Array(objectCoordinators) {
      let scoped = worldSensor?.snapshot(forDisplay: id)
      let current =
        scoped
        ?? WorldSnapshot(
          available: snapshot.available, frontWindow: nil, folders: [],
          foldersAuthorized: snapshot.foldersAuthorized)
      for claim in coordinator.reconcile(
        snapshot: current, engine: engine,
        now: ProcessInfo.processInfo.systemUptime - engineStart)
      {
        log("M7 folder invalidated actor=\(claim.actor) place=\(claim.place.rawValue)")
      }
      if scoped == nil { objectCoordinators.removeValue(forKey: id) }
    }
  }
  func considerFolders(now: Double, engine: ScriptEngine) {
    guard !sessionLifecycle.locked, objectCoordinatorConfig != nil, worldSnapshot != nil,
      !args.contains("--reaction-test"), joint == nil
    else { return }
    let actors = actorSnapshots()
    for screen in desktopLayout().displays.sorted(by: { $0.id < $1.id }) {
      guard let coordinator = objectCoordinator(forDisplay: screen.id) else { continue }
      coordinator.cleanup(engine: engine, now: now)
      let group = actorsOnDisplay(screen.id, from: actors)
      guard !group.isEmpty, let snapshot = worldSensor?.snapshot(forDisplay: screen.id) else {
        continue
      }
      var eligible = Set(group.filter { engine.canRequestObject(actor: $0.id) }.map(\.id))
      var scripts = objectScripts
      var selectedSnapshot = snapshot
      if let probe = debugHarness.objectProbeID {
        guard !debugHarness.objectProbeFired, let i = args.firstIndex(of: "--folder-center"),
          i + 2 < args.count, let x = Double(args[i + 1]), let y = Double(args[i + 2])
        else { return }
        let chosen = snapshot.folders.filter { $0.bounds.contains(WorldPoint(x: x, y: y)) }
        selectedSnapshot = WorldSnapshot(
          available: snapshot.available, frontWindow: snapshot.frontWindow, folders: chosen,
          foldersAuthorized: snapshot.foldersAuthorized, windows: snapshot.windows)
        scripts = scripts.filter { $0.id == probe }
        if let j = args.firstIndex(of: "--folder-actor"), j + 1 < args.count {
          eligible.formIntersection([args[j + 1]])
        }
      }
      let groupIDs = Set(group.map(\.id))
      let choices: [Set<String>]
      if debugHarness.objectProbeID != nil {
        choices = [eligible]
      } else {
        choices = group.filter { eligible.contains($0.id) && engine.shouldConsiderFolderDestination(actor: $0, at: now) }
          .map { Set([$0.id]) }
      }
      for choice in choices {
        if let assignment = coordinator.selectAndReserve(
          now: now, engine: engine, scripts: scripts, actors: group, eligible: choice,
          characters: cats.filter { groupIDs.contains($0.package.id) }, snapshot: selectedSnapshot,
          forRelocation: debugHarness.objectProbeID == nil)
        {
          let claim = assignment.claim
          if let cat = cats.first(where: { $0.package.id == claim.actor }),
            !cat.bounds.contains(claim.foot)
          {
            do {
              try cat.controller.beginFolderTransit(
                available: selectedSnapshot.available, sleeping: claim.script == "folder_nap")
            } catch {
              engine.cancelObject(actor: claim.actor, scriptID: claim.script, at: now,
                reason: "folder transit preparation failed: \(error)")
              _ = coordinator.release(actor: claim.actor)
              log("ERROR M7 folder transit actor=\(claim.actor) reason=\(error)")
              continue
            }
          }
          if debugHarness.objectProbeID != nil { debugHarness.objectProbeFired = true }
          startInterest(actor: claim.actor, target: .folder, reason: "folder_destination")
          log(String(format:
            "M7 folder assigned actor=%@ script=%@ place=%@ foot=(%.1f,%.1f) estimate=%.1f timeout=%.1f",
            claim.actor, claim.script, claim.place.rawValue, claim.foot.x, claim.foot.y,
            assignment.estimatedSeconds, assignment.timeoutSeconds))
        }
      }
    }
  }
  func actorSnapshots() -> [MindActor] {
    visibleCats.map { cat in
      let purpose = cat.package.poses.first(where: { $0.name == cat.mover.scheduler.pose })?.purpose
      let state = purpose == .sleep ? "sleep" : (cat.mover.isMoving ? "moving" : "idle")
      var flags: Set<String> = (purpose == .rest && !cat.mover.isMoving) ? ["sitting"] : []
      if parkourRuns[cat.package.id] != nil { flags.insert("parkour") }
      if handlingRuntimes[cat.package.id] != nil { flags.insert("held") }
      if food?.store.isEating(actor: cat.package.id) == true { flags.insert("eating") }
      if joint?.actors.contains(cat.package.id) == true { flags.insert("joint") }
      if engine?.reservations[cat.package.id]?.hasPrefix("__startle_") == true {
        flags.insert("startled")
        if cat.mover.scheduler.activeClip?.contains("cower") == true { flags.insert("hiding") }
      }
      return MindActor(
        id: cat.package.id, tags: Set(cat.package.tags),
        capabilities: Set(cat.package.clips.flatMap(\.capabilities)), state: state,
        stateFlags: flags, foot: cat.mover.foot, bodyLength: cat.package.body.length * cat.scale,
        personality: cat.package.personality, movementBounds: cat.bounds,
        footprint: restingFootprint(cat), facing: cat.mover.facing,
        folderFootprints: cat.folderFootprints, needs: engine?.needsState(actor: cat.package.id),
        cursor: sessionLifecycle.locked ? nil : WorldPoint(x: NSEvent.mouseLocation.x, y: NSEvent.mouseLocation.y),
        claimedFood: food?.store.treats.first(where: { $0.owner == cat.package.id }).map {
          ClaimedFood(
            id: $0.id, point: $0.ground,
            duration: foodBehavior.eatingSeconds[cat.package.id]
              ?? foodBehavior.defaultEatingSeconds)
        })
    }
  }
  func handleEvent(_ event: StageEvent) {
    guard !sessionLifecycle.locked, !sessionLifecycle.sleeping else { return }
    if case .pointerDown(let id, _, _) = event, id == "__wand_click__" {
      dismissWand(via: "click")
      return
    }
    if case .doubleClick(let id) = event, id == "toy.ball" {
      dismissBall(via: "double-click")
      return
    }
    switch event {
    case .pointerDown(let id, let point, let time) where id.hasPrefix("food."):
      guard let food, let treatID = Int(id.dropFirst("food.".count)),
        let treat = food.store.treats.first(where: { $0.id == treatID }) else { return }
      let result = food.store.beginDrag(treatID)
      guard result.started else { log("N4 treat drag rejected id=\(treatID) reason=eating"); return }
      draggedPlacedTreat = (treatID, .init(x: treat.ground.x - point.x, y: treat.ground.y - point.y))
      if let actor = result.previousOwner {
        log("N4 treat drag retained id=\(treatID) actor=\(actor)")
      }
      log("N4 placed treat drag started id=\(treatID)")
      requestRedraw("food_change")
      return
    case .pointerMove(_, let point, _):
      if draggedPlacedTreat != nil { movePlacedTreat(pointer: point); return }
    case .pointerUp(_, let point, _):
      if let drag = draggedPlacedTreat {
        movePlacedTreat(pointer: point)
        _ = food?.store.drop(drag.id)
        draggedPlacedTreat = nil
        log("N4 placed treat dropped id=\(drag.id)")
        requestRedraw("food_change")
        return
      }
    default: break
    }
    observeFearMouse(event)
    if handleQuickEvent(event) { return }
    if args.contains("--m6-trace"), case .hover(let id, let inside) = event {
      log("M6 hover id=\(id) inside=\(inside)")
    }
    do {
      switch event {
      case .pointerDown(let id, let p, let t):
        if try toys?.pointerDown(id: id, point: p, time: t) == true { return }
      case .pointerMove(_, let p, let t): try toys?.pointerMove(point: p, time: t)
      case .pointerUp(_, let p, let t): if try toys?.pointerUp(point: p, time: t) == true { return }
      default: break
      }
    } catch { log("M6 pointer error \(error)") }
    guard let engine else {
      if case .hover = event { log("stage event \(event)") }
      return
    }
    let events: [GestureEvent]
    switch event {
    case .pointerDown(let id, let point, let time):
      let actor: String
      let pairHit = id == pairPlayer?.package.id && joint != nil
      if pairHit, let joint {
        guard
          let cat = visibleCats.filter({ joint.actors.contains($0.package.id) }).min(by: {
            hypot($0.mover.foot.x - point.x, $0.mover.foot.y - point.y)
              < hypot($1.mover.foot.x - point.x, $1.mover.foot.y - point.y)
          })
        else { return }
        actor = cat.package.id
        handlingWaitsForChain = socialCoordinator?.requestHandlingExit(tick: clock.tick) ?? false
        if handlingWaitsForChain { log("N4 joint handling: finish chain at authored exit") }
      } else {
        guard visibleCats.contains(where: { $0.package.id == id }) else { return }
        actor = id
        handlingWaitsForChain = false
      }
      for event in gesture.stopPetting() {
        if case .petEnd(let actor) = event { petting.remove(actor) }
        engine.react(event, at: time - engineStart, actors: actorSnapshots())
      }
      handlingPressActor = actor
      handlingGesture.begin(actor: actor, point: point, time: time, jointPlaying: pairHit)
      return
    case .pointerUp(_, let point, let time):
      guard let id = handlingPressActor else { return }
      events = updateHandlingGesture(actor: id, point: point, time: time, buttonDown: false)
      handlingPressActor = nil
      handlingWaitsForChain = false
    case .pointerMove(let id, let point, let time):
      if let pressed = handlingPressActor {
        let down = NSEvent.pressedMouseButtons & 1 != 0
        events = updateHandlingGesture(actor: pressed, point: point, time: time, buttonDown: down)
        if !down {
          handlingPressActor = nil
          handlingWaitsForChain = false
        }
      } else {
        let length =
          cats.first(where: { $0.package.id == id }).map {
            $0.package.body.length * $0.scale
          } ?? 1
        // N4 petting is explicitly a no-button gesture.
        guard NSEvent.pressedMouseButtons == 0 else { return }
        let hitCat = visibleCats.contains(where: { $0.package.id == id }) ? id : nil
        events = gesture.sample(id: hitCat, point: point, time: time, bodyLength: length)
      }
    default: return
    }
    for event in events {
      log("M4 gesture \(event)")
      switch event {
      case .petStart(let id):
        if (engine.needsState(actor: id)?.fear ?? 0) > 0.5 {
          let mouse = NSEvent.mouseLocation
          _ = triggerFear(
            actor: id, threat: .touchWhileAfraid(point: .init(x: mouse.x, y: mouse.y)),
            now: ProcessInfo.processInfo.systemUptime - engineStart)
          // Even during startle cooldown a frightened cat does not accept petting.
          _ = gesture.stopPetting()
          continue
        }
        petting.insert(id)
        if actorSnapshots().first(where: { $0.id == id })?.state == "sleep" {
          actionQueue.removeAll { $0.command.actor == id }
        }
      case .petEnd(let id): petting.remove(id)
      case .tap: break
      }
      engine.react(
        event, at: ProcessInfo.processInfo.systemUptime - engineStart, actors: actorSnapshots())
      pumpEngine()
    }
  }
  func movePlacedTreat(pointer: WorldPoint) {
    guard let drag = draggedPlacedTreat, let food else { return }
    let layout = desktopLayout()
    guard let screen = layout.display(at: pointer, retaining: displayMembership.owners["food.\(drag.id)"])
    else { return }
    if let change = displayMembership.drag("food.\(drag.id)", pointer: pointer, layout: layout) {
      log("screen changed entity=food.\(drag.id) from=\(change.from) to=\(change.to) via=drag")
    }
    let point = WorldPoint(x: pointer.x + drag.offset.x, y: pointer.y + drag.offset.y)
    if food.store.drag(drag.id, to: point, bounds: screen.available) { requestRedraw("food_change") }
  }
  @objc func feedTreat() {
    guard let food, let stage else {
      log("N4 food unavailable, feeding disabled")
      return
    }
    let b = stage.available
    let point = WorldPoint(x: (b.minX + b.maxX) / 2, y: (b.minY + b.maxY) / 2)
    if let event = food.store.place(point, bounds: b) {
      if case .placed(let id, _) = event, let screen = displayGeometry?.id {
        displayMembership.assign("food.\(id)", to: screen)
      }
      log("N4 treat \(event)")
      requestRedraw("food_change")
    } else {
      log("N4 treat placement ignored: maximum reached")
    }
    rebuildStatusMenu()
  }
  @objc func releaseBall() {
    do {
      let wasOut = toys?.ballOut == true
      if !wasOut, let area = stage?.available { try toys?.updateGroundBounds(area) }
      try toys?.releaseBall(cats: visibleCats, sittingHeight: preferences.size.sittingHeight)
      if !wasOut, toys?.ballOut == true, let id = displayGeometry?.id {
        displayMembership.assign("toy.ball", to: id)
      }
    } catch { log("M6 ball error \(error)") }
  }
  func dismissBall(via: String) {
    guard toys?.ballOut == true else { return }
    do {
      try toys?.putBallAway()
      engine?.cancelToy(named: "ball", at: ProcessInfo.processInfo.systemUptime - engineStart)
      pumpEngine()
      requestRedraw("ball_removed")
      log("M6 ball put away via=\(via)")
    } catch { log("M6 ball error \(error)") }
  }
  @objc func putBallAway() { dismissBall(via: "menu") }
  @objc func takeWand() {
    do {
      let p = NSEvent.mouseLocation
      try toys?.takeWand(mouse: WorldPoint(x: p.x, y: p.y))
      for surface in allSurfaces().values {
        surface.setWandClickCapture(toys?.wandOut == true)
        if toys?.wandOut == true { surface.setInputMonitoring(true) }
      }
    } catch { log("M6 wand error \(error)") }
  }
  func dismissWand(via: String) {
    guard toys?.wandOut == true else { return }
    do {
      try toys?.putWandAway()
      for surface in allSurfaces().values { surface.setWandClickCapture(false) }
      engine?.cancelToy(named: "lure", at: ProcessInfo.processInfo.systemUptime - engineStart)
      pumpEngine()
      requestRedraw("wand_removed")
      log("M6 wand put away via=\(via)")
    } catch { log("M6 wand error \(error)") }
  }
  @objc func putWandAway() { dismissWand(via: "menu") }
  func pumpEngine() {
    // Resolve immediate cleanup/pose/effect steps within the same UI event,
    // without adding 0.5 s polling latency to a user reaction.
    for _ in 0..<5 {
      advanceEngine()
      _ = processHostActions()
    }
  }
  func updateNeeds(now: Double, engine: ScriptEngine) {
    let mouse = NSEvent.mouseLocation
    if let previous = previousNeedsMouse,
      hypot(mouse.x - previous.x, mouse.y - previous.y) > 1
    {
      needsMouseMovedAt = now
    }
    previousNeedsMouse = mouse
    let snapshots = actorSnapshots()
    for cat in visibleCats {
      let id = cat.package.id
      if !needsConfigAttempted.contains(id) {
        needsConfigAttempted.insert(id)
        do {
          engine.registerNeeds(
            actor: id,
            parameters: try NeedsParameters.fromPersonality(
              cat.package.personalityV2 ?? [:], defaults: defaultNeedsPersonality), at: now)
        } catch { log("N3 personality error actor=\(id): \(error)") }
      }
      guard engine.needsState(actor: id) != nil,
        let actor = snapshots.first(where: { $0.id == id })
      else { continue }
      if let snapshot = worldForActor(id), let screen = displayMembership.owners[id] {
        engine.updateActorWorldSnapshot(
          snapshot, actor: id,
          visibleActorIDs: Set(actorsOnDisplay(screen, from: snapshots).map(\.id)))
      }
      let observedToys = ["ball", "lure"].compactMap { name -> WorldPoint? in
        guard let target = toys?.observedToy(name) else { return nil }
        let position = target.groundPosition ?? target.position
        let screen =
          name == "ball"
          ? displayMembership.owners["toy.ball"]
          : desktopLayout().display(at: target.position)?.id
        guard screen == displayMembership.owners[id] else { return nil }
        return position
      }
      engine.observeNeeds(
        actor: id, at: now,
        observation: NeedsObservationPolicy.make(
          actor: actor,
          others: snapshots.filter {
            $0.id != id && displayMembership.sameDisplay(id, $0.id)
          }, toyPositions: observedToys,
          cursor: WorldPoint(x: mouse.x, y: mouse.y),
          cursorRecentlyMoved: !sessionLifecycle.locked && now - needsMouseMovedAt <= 1
            && desktopLayout().display(at: .init(x: mouse.x, y: mouse.y))?.id
              == displayMembership.owners[id],
          aloneDistanceBodies: aloneDistanceBodies, parkour: parkourRuns[id] != nil,
          reservation: engine.reservations[id], activeClip: cat.mover.scheduler.activeClip ?? ""))
      if let state = engine.needsState(actor: id), now - lastNeedsLog[id, default: -60] >= 60 {
        lastNeedsLog[id] = now
        log(
          String(
            format: "N3 drives actor=%@ energy=%.3f play=%.3f hunger=%.3f social=%.3f fear=%.3f",
            id, state.energy, state.play, state.hunger, state.social, state.fear))
      }
    }
  }
  func advanceEngine() {
    #if MYCATS_TEST_DRIVER
      if debugHarness.handlingProbeArmed { return }
    #endif
    guard let engine else { return }
    let now = ProcessInfo.processInfo.systemUptime - engineStart
    for cat in cats where cat.controller.isUsingFolderTransitBounds {
      let id = cat.package.id
      let folderScheduled = ["folder_perch", "folder_beside", "folder_nap"].contains {
        engine.isScheduled(actor: id, scriptID: $0)
      }
      if !folderScheduled && handlingRuntimes[id] == nil {
        do {
          if try !cat.controller.finishFolderTransitIfSafe(), !cat.mover.isMoving,
            let actor = actorSnapshots().first(where: { $0.id == id }) {
            let normal = cat.controller.normalBounds, foot = cat.mover.foot
            let safe = WorldPoint(x: min(normal.maxX, max(normal.minX, foot.x)),
                                  y: min(normal.maxY, max(normal.minY, foot.y)))
            _ = engine.requestFolderSafetyRetreat(actor: actor, destination: safe, at: now)
          }
        }
        catch { log("ERROR M7 restore folder transit actor=\(id) reason=\(error)") }
      }
    }
    updateNeeds(now: now, engine: engine)
    if debugHarness.relocationProbeCount > 0 {
      for actor in actorSnapshots()
      where debugHarness.relocationRequests[actor.id, default: 0]
        < debugHarness.relocationProbeCount
      {
        if engine.requestRelocation(actor: actor.id) {
          debugHarness.relocationRequests[actor.id, default: 0] += 1
        }
      }
    } else if debugHarness.objectProbeID != nil {
      considerFolders(now: now, engine: engine)
    } else {
      considerParkour(now: now)
      considerFood(now: now, engine: engine)
      considerSocial(now: now, engine: engine)
      considerAttention(now: now, engine: engine)
      let actors = actorSnapshots()
      for actor in actors where (actor.needs?.social ?? 0) >= 0.6 {
        if let companion = actors.filter({
          $0.id != actor.id && displayMembership.sameDisplay(actor.id, $0.id)
        }).min(by: {
          hypot($0.foot.x - actor.foot.x, $0.foot.y - actor.foot.y)
            < hypot($1.foot.x - actor.foot.x, $1.foot.y - actor.foot.y)
        }) {
          _ = engine.requestCompanion(actor: actor, companion: companion, at: now)
        }
      }
      if !sessionLifecycle.locked {
        let cursor = NSEvent.mouseLocation
        cursorStalkCoordinator.observe(pointer: .init(x: cursor.x, y: cursor.y), at: now)
        let cursorScreen = desktopLayout().display(at: .init(x: cursor.x, y: cursor.y))?.id
        for actor in actorSnapshots() {
          guard displayMembership.owners[actor.id] == cursorScreen,
            let target = cursorStalkCoordinator.target(for: actor, at: now)
          else { continue }
          if engine.requestCursorStalk(actor: actor, target: target, at: now) {
            cursorStalkCoordinator.committed(actor: actor.id, at: now)
            log("N5 cursor stalk actor=\(actor.id) target=\(target)")
          }
        }
      }
      considerToys(now: now, engine: engine)
      considerFolders(now: now, engine: engine)
    }
    let commands = engine.tick(at: now, actors: actorSnapshots())
    for command in commands {
      if command.action == .cancel || command.action == .cancelPreservingPose {
        HostActionRunner.discardPendingActions(for: command.actor, queue: &actionQueue)
        if command.action == .cancelPreservingPose { continue }
        toyCoordinator.cancel(actor: command.actor, sink: toys)
        if let event = food?.store.release(actor: command.actor) {
          log("N4 treat \(event)")
        }
        if let cat = cats.first(where: { $0.package.id == command.actor }) {
          CancellationReporting.attempt(
            actor: command.actor,
            action: "cancel/stop clip=\(cat.mover.scheduler.activeClip ?? "none")", log: log
          ) { try cat.mover.stopAtGaitPose() }
        }
      } else {
        actionQueue.append(HostAction(command: command))
      }
    }
    handleSocial(engine.tickSocial(at: now, actors: actorSnapshots()), now: now, engine: engine)
    if engineLogIndex < engine.history.count {
      for record in engine.history[engineLogIndex...] {
        log(
          String(
            format: "M4 time=%.1f actor=%@ script=%@ event=%@", record.time, record.actor,
            record.script, record.event))
      }
      engineLogIndex = engine.history.count
    }
  }
  func considerAttention(now: Double, engine: ScriptEngine) {
    let actors = actorSnapshots().filter { $0.needs != nil }
    let mouse = NSEvent.mouseLocation
    let cursor = WorldPoint(x: mouse.x, y: mouse.y)
    let layout = desktopLayout()
    let cursorScreen = sessionLifecycle.locked ? nil : layout.display(at: cursor)?.id
    let ball = toys?.observedToy("ball")
    let rollingBall = ball.flatMap {
      hypot($0.velocity.x, $0.velocity.y) > 12 ? ($0.groundPosition ?? $0.position) : nil
    }
    let kinds = Dictionary(uniqueKeysWithValues: engine.scripts.map { ($0.id, $0.kind) })
    var critical = Set(
      engine.reservations.compactMap { id, script in
        [.autonomous, .object].contains(kinds[script]) ? nil : id
      })
    for cat in visibleCats {
      let active = cat.mover.scheduler.activeClip ?? ""
      let script = engine.reservations[cat.package.id] ?? ""
      if ["sleep", "lie_down", "groom", "eat"].contains(where: {
        active.contains($0) || script.contains($0)
      }) || food?.store.isEating(actor: cat.package.id) == true {
        critical.insert(cat.package.id)
      }
    }
    for screen in layout.displays {
      let group = actorsOnDisplay(screen.id, from: actors)
      guard !group.isEmpty else { continue }
      var coordinator = attentionCoordinators[screen.id] ?? AttentionCoordinator()
      coordinator.observePointer(cursor)
      let events = coordinator.detect(
        actors: group, cursor: cursorScreen == screen.id ? cursor : nil,
        rollingBall: displayMembership.owners["toy.ball"] == screen.id ? rollingBall : nil,
        frontWindow: worldSensor?.snapshot(forDisplay: screen.id)?.frontWindow, now: now)
        .filter { !sessionLifecycle.locked || $0.source != .window }
      for intent in coordinator.candidates(
        now: now, actors: group, events: events, critical: critical)
      {
        if intent.event.source == .cursor && coordinator.cursorConsumedForStillness { continue }
        guard let actor = group.first(where: { $0.id == intent.actor }) else { continue }
        let wantsApproach =
          [.cursor, .ball].contains(intent.event.source)
          && (actor.needs?.play ?? 0) >= 0.6 && (actor.personality["toy_ball"] ?? 1) > 1
        if engine.requestAttention(
          actor: actor, target: intent.event.point, source: intent.event.source.rawValue,
          at: now, approach: wantsApproach)
        {
          coordinator.committed(actor: actor.id, at: now, source: intent.event.source)
        }
      }
      attentionCoordinators[screen.id] = coordinator
    }
  }
  func considerFood(now: Double, engine: ScriptEngine) {
    guard let food else { return }
    let actors = actorSnapshots()
    let candidates: [FoodActor] = actors.compactMap { actor in
      guard let cat = visibleCats.first(where: { $0.package.id == actor.id }) else { return nil }
      var gaitSpeeds: [String: Double] = [:]
      for clip in cat.package.clips where clip.type == .gait {
        for capability in clip.capabilities where capability.hasPrefix("move.") {
          if let speed = clip.gaitSpeed { gaitSpeeds[String(capability.dropFirst(5))] = speed }
        }
      }
      let result = FoodActor.candidate(
        actor: actor, personality: cat.package.personalityV2 ?? [:],
        gaitSpeeds: gaitSpeeds)
      if result == nil && (actor.needs?.hunger ?? 0) >= 0.15 {
        log("N4 food skipped actor=\(actor.id) reason=missing or invalid gait speed")
      }
      return result
    }
    let mouse = NSEvent.mouseLocation
    let cursor = WorldPoint(x: mouse.x, y: mouse.y)
    let cursorScreen = desktopLayout().display(at: cursor)?.id
    foodCoordinator.observePointer(now: now, mouse: cursor)
    let localCandidates = candidates.filter { displayMembership.owners[$0.id] == cursorScreen }
    let localFoodExists = food.store.treats.contains {
      displayMembership.owners["food.\($0.id)"] == cursorScreen
    }
    if !sessionLifecycle.locked, !localFoodExists,
      let id = foodCoordinator.observeBeg(now: now, mouse: cursor, actors: localCandidates),
      let actor = actors.first(where: { $0.id == id }),
      engine.requestBeg(actor: actor, cursor: cursor, at: now)
    {
      foodCoordinator.committedBeg(actor: id, at: now)
      log("N4 begging actor=\(id)")
    }
    let visibleTreats = Dictionary(
      uniqueKeysWithValues: candidates.map { actor in
        (
          actor.id,
          Set(
            food.store.treats.filter {
              displayMembership.sameDisplay(actor.id, "food.\($0.id)")
            }.map(\.id))
        )
      })
    for actor in candidates where !actor.sleeping {
      if let claimed = food.store.treats.first(where: { treat in
        treat.owner != nil && treat.owner != actor.id && !treat.beingDragged
          && (visibleTreats[actor.id]?.contains(treat.id) == true)
          && (actor.smellRadiusBodies.map { radius in
            hypot(actor.foot.x - treat.ground.x, actor.foot.y - treat.ground.y)
              <= radius * actor.bodyLength
          } ?? true)
      }) {
        declineInterest(actor: actor.id, target: .food, reason: "claimed_by_other", now: now)
        _ = claimed
      }
    }
    for choice in foodCoordinator.assign(
      actors: candidates, store: &food.store, visibleTreats: visibleTreats)
    {
      guard let actor = actors.first(where: { $0.id == choice.actor }) else { continue }
      let bounds =
        actor.movementBounds ?? worldSnapshot?.available
        ?? WorldRect(minX: 0, minY: 0, maxX: 0, maxY: 0)
      let approach = FoodApproach(
        foot: actor.foot, bodyLength: actor.bodyLength,
        ground: choice.ground, bounds: bounds, offsetBodies: foodBehavior.approachOffsetBodies)
      let duration = foodBehavior.eatingSeconds[actor.id] ?? foodBehavior.defaultEatingSeconds
      let personality =
        visibleCats.first(where: { $0.package.id == actor.id })?.package.personalityV2 ?? [:]
      let chance = FoodParameters.fromPersonality(personality).batTreatChance
      let bat =
        actor.capabilities.contains("play.strike.forward") && engine.rollFoodBat(chance: chance)
      if engine.requestFood(
        actor: actor, treat: choice.treat, target: approach.target,
        gait: choice.gait, facing: approach.facing, duration: duration, batBefore: bat,
        targetAfterBat: approach.targetAfterBat, at: now)
      {
        startInterest(actor: choice.actor, target: .food, reason: "food_claimed")
        log("N4 treat claimed id=\(choice.treat) actor=\(choice.actor) ground=\(choice.ground)")
      } else {
        _ = food.store.release(actor: choice.actor)
      }
    }
  }
  func considerToys(now: Double, engine: ScriptEngine) {
    guard let toys, joint == nil else { return }
    let display = toys.displayConfig
    let policy = ToyCoordinator.InterestPolicy(
      movingThreshold: display.movingThresholdPointsPerSecond,
      activeSeconds: display.activeInterestSeconds, idleSeconds: display.idleInterestSeconds)
    let actors = actorSnapshots()
    let layout = desktopLayout()
    let lureScreen = toys.observedToy("lure").flatMap { layout.display(at: $0.position)?.id }
    for screen in layout.displays {
      var allowed: Set<String> = []
      if displayMembership.owners["toy.ball"] == screen.id { allowed.insert("ball") }
      if lureScreen == screen.id { allowed.insert("lure") }
      let source = ScopedToyObservation(source: toys, allowed: allowed)
      for choice in toyCoordinator.consider(
        now: now, engine: engine, actors: actorsOnDisplay(screen.id, from: actors), source: source,
        config: toys.interaction, policy: policy,
        onDeclined: { actor, toy, reason in
          self.declineInterest(actor: actor, target: toy == "ball" ? .ball : .lure,
            reason: reason, now: now)
        })
      {
        startInterest(actor: choice.actor, target: choice.toy == "ball" ? .ball : .lure, reason: "toy_selected")
        log("M6 toy selected actor=\(choice.actor) toy=\(choice.toy) direct=\(choice.direct)")
      }
    }
  }
  func considerSocial(now: Double, engine: ScriptEngine) {
    guard let coordinator = socialCoordinator, !args.contains("--reaction-test"),
      coordinator.activePlan == nil
    else { return }
    let trigger: String?
    let requested = debugHarness.requestedTriggers
    if !requested.isEmpty {
      guard debugHarness.triggerIndex < requested.count, now >= debugHarness.nextTriggerTime else {
        return
      }
      trigger = requested[debugHarness.triggerIndex]
      debugHarness.triggerIndex += 1
    } else {
      trigger = nil
    }
    let actors = actorSnapshots()
    var found = false
    for screen in desktopLayout().displays.sorted(by: { $0.id < $1.id }) {
      let group = actorsOnDisplay(screen.id, from: actors)
      guard group.count >= 2 else { continue }
      let groupIDs = Set(group.map(\.id))
      if let selected = coordinator.selectAndReserve(
        now: now, engine: engine, scripts: socialScripts, actors: group,
        characters: cats.filter { groupIDs.contains($0.package.id) }, pair: pairPlayer?.package,
        bounds: screen.available, trigger: trigger)
      {
        found = true
        log(
          "M5 selected \(selected.selection.scriptID) cast=\(selected.selection.cast) estimateSec=\(selected.estimates) timeoutSec=\(SocialTiming.arrivalTimeout(estimates:selected.estimates) ?? 0)"
        )
        break
      }
    }
    if !found, let trigger {
      log("M5 trigger rejected \(trigger): prerequisites, actors or placement unavailable")
    }
  }
  func handleSocial(_ commands: [SocialCommand], now: Double, engine: ScriptEngine) {
    guard let coordinator = socialCoordinator else { return }
    let directives = coordinator.handle(
      commands, engine: engine, scripts: socialScripts,
      characters: cats, pair: pairPlayer?.package,
      cursor: WorldPoint(x: NSEvent.mouseLocation.x, y: NSEvent.mouseLocation.y),
      foodClaims: Dictionary(
        uniqueKeysWithValues: actorSnapshots().compactMap { actor in
          actor.claimedFood.map { (actor.id, $0) }
        }),
      cuddleLoops: { Int.random(in: 3...6) })
    for directive in directives {
      switch directive {
      case .cancel(let actors):
        for id in actors {
          actionQueue.removeAll { $0.command.actor == id }
          if let event = food?.store.release(actor: id) { log("N4 treat \(event)") }
          if let cat = cats.first(where: { $0.package.id == id }) {
            CancellationReporting.attempt(
              actor: id,
              action: "social-cancel/stop clip=\(cat.mover.scheduler.activeClip ?? "none")",
              log: log
            ) { try cat.mover.stopAtGaitPose() }
          }
        }
      case .command(let command):
        switch command.action {
        case .go, .goWithGait: log("N3 move purpose=companion actor=\(command.actor)")
        default: break
        }
        actionQueue.append(HostAction(command: command, isSocial: true))
      case .effect(let effect, let actors):
        for id in actors {
          if effect == "hearts" {
            heartUntil[id] = now + 1.5
          } else if effect == "zzz" {
            zzzUntil[id] = now + 1.5
          }
        }
      case .jointPrewarm(let capability):
        jointRenderer.reset()
        log("M5 joint prewarm \(capability)")
      case .diagnostic(let message):
        log(message)
      case .planCleared:
        debugHarness.nextTriggerTime = now + 1
      }
    }
  }
  @discardableResult func processHostActions() -> Bool {
    // Validate a newly issued landing against the latest snapshot before
    // starting Body's jump; a vanished platform must not be jumped toward.
    if actionQueue.contains(where: { item in
      guard !item.hasStarted else { return false }
      if case .goWithGait(_, let gait) = item.command.action { return gait == "parkourJump" }
      return false
    }) {
      let now = ProcessInfo.processInfo.systemUptime - engineStart
      advanceParkour(now: now)
      parkourWorldChanged(now: now)
    }
    let before = food?.store.treats.count
    var actorErrors: [(String, Error)] = []
    let didAdvance = HostActionRunner.process(
      queue: &actionQueue, engine: engine,
      now: ProcessInfo.processInfo.systemUptime - engineStart,
      cats: cats, toys: toys, food: food, foodBounds: stage?.available,
      foodBoundsForActor: { [weak self] actor in self?.availableForActor(actor) },
      foodSlideSeconds: foodBehavior.slideDurationSeconds,
      foodApproachOffsetBodies: foodBehavior.approachOffsetBodies, toyCoordinator: toyCoordinator,
      visibleActors: { [weak self] actor in
        guard let self else { return [] }
        return Set(
          self.cats.filter { self.displayMembership.sameDisplay(actor, $0.package.id) }
            .map { $0.package.id })
      },
      toyVisible: { [weak self] actor, name in
        guard let self, let screen = self.displayMembership.owners[actor] else { return false }
        if name == "ball" { return self.displayMembership.owners["toy.ball"] == screen }
        if name == "lure", let lure = self.toys?.observedToy("lure") {
          return self.desktopLayout().display(at: lure.position)?.id == screen
        }
        return false
      },
      petting: petting,
      hearts: &heartUntil, zzz: &zzzUntil, trace: args.contains("--m6-trace"),
      onRelocation: { [weak self] cat in
        guard let self else { return }
        let complete = self.debugHarness.recordRelocation(
          actor: cat.package.id, foot: cat.mover.foot, footprint: self.restingFootprint(cat),
          bounds: cat.bounds, source: self.engine?.takeRelocationSource(actor: cat.package.id) ?? "unknown",
          snapshot: self.worldSnapshot,
          allActors: self.cats.map { $0.package.id }, log: self.log)
        if complete {
          self.log("M7 relocation probe complete")
          DispatchQueue.main.async { NSApp.terminate(nil) }
        }
      }, log: log, onActorError: { actor, error in actorErrors.append((actor, error)) })
    for (actor, error) in actorErrors { recoverActor(actor, error: error) }
    if before != food?.store.treats.count {
      requestRedraw("food_change")
      rebuildStatusMenu()
    }
    return didAdvance
  }
}
