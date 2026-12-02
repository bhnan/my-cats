import AppKit
import Core
import CoreGraphics
import Foundation
import Sense
import Stage

@MainActor extension AppDelegate {
  func enterLockedSession() {
    // Use the last snapshot made while unlocked: the lock notification can
    // arrive after loginwindow has already changed the window order.
    if desktopOrderBaseline.isEmpty { log("SESSION desktop order baseline unavailable") }
    desktopRestoreGeneration += 1
    for surface in retiredLockWindows.values { surface.close() }
    retiredLockWindows.removeAll()
    pendingDesktopFrames.removeAll()
    let now = ProcessInfo.processInfo.systemUptime
    let cursor = NSEvent.mouseLocation
    let point = WorldPoint(x: cursor.x, y: cursor.y)
    for runtime in handlingRuntimes.values {
      do { try runtime.release(at: now) }
      catch { log("ERROR lock release actor=\(runtime.actor) reason=\(error)") }
    }
    if toys?.isDraggingBall == true {
      do { _ = try toys?.pointerUp(point: point, time: now) }
      catch { log("ERROR lock release ball reason=\(error)") }
    }
    if let press = quickPress, let id = press.draggedTreat { _ = food?.store.drop(id) }
    if let id = draggedPlacedTreat?.id { _ = food?.store.drop(id) }
    draggedPlacedTreat = nil
    quickPress = nil
    pendingHandling = nil
    handlingPressActor = nil
    handlingWaitsForChain = false
    pointerCaptureDisplayID = nil
    _ = handlingGesture.pause(point: point)
    dismissWand(via: "lock")
    for surface in allSurfaces().values { surface.setLocked(true) }

    cachedDisplayLayout = nil
    let layout = readDesktopLayout()
    cachedDisplayLayout = layout
    do { try reconcileDisplayOwnership(layout) }
    catch { log("ERROR lock area update reason=\(error)") }
    worldSensor?.setSession(locked: true, suspended: sessionLifecycle.sleeping)
    if let snapshot = worldSnapshot {
      log("SESSION lock world folders=\(snapshot.folders.count) windows=\(snapshot.windows.count) front=\(snapshot.frontWindow == nil ? "none" : "present") area=\(snapshot.available)")
    }
    stopParkourForLock(now: now - engineStart)
    requestRedraw("lock")
    reassertLockScreen()
  }

  func reassertLockScreen() {
    guard sessionLifecycle.locked, !sessionLifecycle.sleeping else { return }
    guard let info = CGSessionCopyCurrentDictionary() as? [String: Any],
      (info["kCGSSessionOnConsoleKey"] as? Bool) == true
    else {
      log("SESSION lock attach visibility unverified reason=session not on console")
      return
    }
    do {
      if lockScreenLayer == nil { lockScreenLayer = try LockScreenLayer() }
      guard let layer = lockScreenLayer else { return }
      layer.show()
      for (id, surface) in allSurfaces() {
        surface.setLocked(true)
        try layer.attach(surface)
        log("SESSION lock attach issued display=\(id) window=\(surface.windowNumber)")
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
        guard let self, self.sessionLifecycle.locked, !self.sessionLifecycle.sleeping else { return }
        #if MYCATS_TEST_DRIVER
          if self.sessionTestOverride {
            self.log("SESSION lock attach visibility unverified reason=simulated lock")
            return
          }
        #endif
        for (id, surface) in self.allSurfaces() {
          switch WindowStackInspector.lockScreenOrder(own: surface.windowNumber, display: id) {
          case .above: self.log("SESSION lock attach confirmed above loginwindow display=\(id)")
          case .below: self.log("ERROR SESSION lock attach below loginwindow display=\(id)")
          case .unavailable(let reason):
            self.log("SESSION lock attach visibility unverified display=\(id) reason=\(reason)")
          }
        }
      }
    } catch { log("ERROR SESSION lock attach reason=\(error)") }
  }

  func leaveLockedSession() {
    worldSensor?.setSession(locked: false, suspended: sessionLifecycle.sleeping)
    cachedDisplayLayout = nil
    let layout = readDesktopLayout()
    cachedDisplayLayout = layout
    do { try reconcileDisplayOwnership(layout) }
    catch { log("ERROR unlock area update reason=\(error)") }
    restoreDesktopWindows()
  }

  /// Fresh windows never enter the special lock-screen Space. They are drawn
  /// behind the old surfaces first, then old surfaces are retired.
  func restoreDesktopWindows() {
    if let id = displayGeometry?.id,
      !NSScreen.screens.contains(where: { DisplaySelector.id($0) == id })
    {
      rebindDisplay(reason: "unlock primary display removed")
    }
    guard let primaryID = displayGeometry?.id, let bridge else {
      log("ERROR SESSION unlock restore reason=primary display unavailable")
      return
    }
    let old = allSurfaces()
    guard let primaryScreen = NSScreen.screens.first(where: { DisplaySelector.id($0) == primaryID }) else {
      log("ERROR SESSION unlock restore reason=primary screen unavailable")
      for surface in old.values { surface.close() }
      return
    }
    do {
      let replacement = try StageWindow(screen: primaryScreen)
      replacement.onEvent = { [weak self] event in
        guard let self, let id = self.displayGeometry?.id else { return }
        self.routeStageEvent(event, from: id, bridge: self.bridge)
      }
      replacement.debugEnabled = debug
      replacement.show(monitorInput: false)
      if pausedAt != nil || sessionLifecycle.sleeping { replacement.setPaused(true) }
      var others: [UInt32: StageWindow] = [:]
      for screen in NSScreen.screens {
        guard let id = DisplaySelector.id(screen), id != primaryID else { continue }
        let surface = try StageWindow(screen: screen)
        surface.debugEnabled = debug
        surface.onEvent = { [weak self] event in self?.routeStageEvent(event, from: id, bridge: self?.bridge) }
        surface.show(monitorInput: false)
        if pausedAt != nil || sessionLifecycle.sleeping { surface.setPaused(true) }
        others[id] = surface
      }
      stage = replacement
      secondaryStages = others
      bridge.replacePrimaryWindow(replacement)
      desktopRestoreGeneration += 1
      let generation = desktopRestoreGeneration
      retiredLockWindows = old
      pendingDesktopFrames = []
      let replacements = allSurfaces()
      for (id, surface) in replacements {
        let hasCat = visibleCats.contains { displayMembership.owners[$0.package.id] == id }
        let hasBall = toys?.ballOut == true && displayMembership.owners["toy.ball"] == id
        let hasFood = food?.store.treats.contains {
          displayMembership.owners["food.\($0.id)"] == id
        } ?? false
        guard hasCat || hasBall || hasFood else { continue }
        pendingDesktopFrames.insert(id)
        surface.afterNextFrameCompleted { [weak self] success in
          Task { @MainActor [weak self] in self?.desktopFrameReady(id: id, generation: generation, success: success) }
        }
      }
      requestRedraw("unlock_restore")
      if !sessionLifecycle.sleeping && pausedAt == nil { tick() }
      if !sessionLifecycle.sleeping && pausedAt != nil {
        try renderPausedDesktopFrame(old: old, primaryID: primaryID)
      }
      if sessionLifecycle.sleeping {
        // The display is black; never leave a high-space window alive through wake.
        finishDesktopRestore(generation: generation, forced: false)
      } else if pendingDesktopFrames.isEmpty {
        finishDesktopRestore(generation: generation, forced: false)
      } else {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
          self?.finishDesktopRestore(generation: generation, forced: true)
        }
      }
    } catch {
      for surface in old.values { surface.close() }
      log("ERROR SESSION unlock restore reason=\(error)")
    }
  }

  /// Recreate the last frame without advancing Body or Mind when the user had
  /// already chosen “pause” before locking the screen.
  func renderPausedDesktopFrame(old: [UInt32: StageWindow], primaryID: UInt32) throws {
    guard let stage, let bridge else { return }
    let surfaces = allSurfaces()
    for (id, surface) in surfaces {
      surface.hearts = old[id]?.hearts ?? []
      surface.sleeping = old[id]?.sleeping ?? []
    }
    if let toys {
      toys.resetClock()
      _ = try toys.update(
        now: ProcessInfo.processInfo.systemUptime, cats: visibleCats, stage: stage,
        screens: surfaces, layout: desktopLayout(), membership: displayMembership)
    }
    if let food {
      let lengths = visibleCats.map { $0.package.body.length * $0.scale }
      let sprites = food.sprites(bodyLength: lengths.isEmpty ? 100 : lengths.reduce(0, +) / Double(lengths.count))
      for (id, surface) in surfaces {
        surface.setFoodSprites(sprites.filter { (displayMembership.owners[$0.id] ?? primaryID) == id })
      }
    }
    bridge.configureDisplays(primaryID: primaryID, others: secondaryStages, actorDisplays: displayMembership.owners)
    bridge.prepare(
      Array(lastSprites.values), hidden: cachedPairDisplay?.hidden ?? [],
      transition: cachedPairDisplay?.transition, pair: cachedPairDisplay?.pair)
    try publisher?.publish(visibleCats.compactMap(\.lastPresentation))
  }

  func desktopFrameReady(id: UInt32, generation: Int, success: Bool) {
    guard generation == desktopRestoreGeneration else { return }
    guard success else {
      log("ERROR SESSION unlock replacement GPU failed display=\(id)")
      return
    }
    pendingDesktopFrames.remove(id)
    log("SESSION unlock replacement frame presented display=\(id)")
    if pendingDesktopFrames.isEmpty {
      DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60.0) { [weak self] in
        self?.finishDesktopRestore(generation: generation, forced: false)
      }
    }
  }

  func finishDesktopRestore(generation: Int, forced: Bool) {
    guard generation == desktopRestoreGeneration, !retiredLockWindows.isEmpty else { return }
    if forced && !pendingDesktopFrames.isEmpty {
      log("ERROR SESSION unlock restore timed out waiting for frames displays=\(pendingDesktopFrames.sorted())")
    }
    for surface in retiredLockWindows.values { surface.close() }
    retiredLockWindows.removeAll()
    pendingDesktopFrames.removeAll()
    guard !sessionLifecycle.locked else { reassertLockScreen(); return }
    for (id, surface) in allSurfaces() {
      guard let screen = NSScreen.screens.first(where: { DisplaySelector.id($0) == id }) else { continue }
      if sessionLifecycle.sleeping {
        log("SESSION unlock order unverified display=\(id) reason=display asleep")
        continue
      }
      WindowStackInspector.normalDesktopOrder(own: surface.windowNumber, on: screen) { [weak self] result in
        guard let self, !self.sessionLifecycle.locked else { return }
        switch result {
        case .below: self.log("SESSION unlock screen-saver reference above app display=\(id) level=\(surface.windowLevel)")
        case .above: self.log("ERROR SESSION unlock window above screen-saver reference display=\(id)")
        case .unavailable(let reason): self.log("ERROR SESSION unlock order unverified display=\(id) reason=\(reason)")
        }
        guard let baseline = self.desktopOrderBaseline[id] else {
          self.log("SESSION unlock baseline order unverified display=\(id) reason=no pre-lock snapshot")
          return
        }
        switch WindowStackInspector.compareBaseline(own: surface.windowNumber, baseline: baseline) {
        case .below: self.log("SESSION unlock baseline order verified display=\(id) references=\(baseline.count)")
        case .above: self.log("ERROR SESSION unlock baseline order changed display=\(id)")
        case .unavailable(let reason): self.log("SESSION unlock baseline order unverified display=\(id) reason=\(reason)")
        }
      }
    }
  }
}
