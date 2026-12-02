import AppKit
import Core
import CoreGraphics
import Foundation
import Mind
import RuntimeAdapters
import Sense
import Stage

@MainActor struct DisplayGeometry: Equatable {
  let id: UInt32
  let frame: CGRect
  let visible: CGRect
  let scale: CGFloat
  init?(screen: NSScreen) {
    guard let id = DisplaySelector.id(screen) else { return nil }
    self.id = id
    frame = screen.frame
    visible = screen.visibleFrame
    scale = screen.backingScaleFactor
  }
}

@MainActor extension AppDelegate {
  func surface(forDisplay id: UInt32) -> StageWindow? {
    id == displayGeometry?.id ? stage : secondaryStages[id]
  }

  func allSurfaces() -> [UInt32: StageWindow] {
    var result = secondaryStages
    if let stage, let id = displayGeometry?.id { result[id] = stage }
    return result
  }

  func availableForActor(_ actor: String) -> WorldRect? {
    guard let id = displayMembership.owners[actor] else { return stage?.available }
    return desktopLayout().display(id: id)?.available
  }

  func worldForActor(_ actor: String) -> WorldSnapshot? {
    guard let id = displayMembership.owners[actor] else { return worldSnapshot }
    return worldSensor?.snapshot(forDisplay: id) ?? worldSnapshot
  }

  func actorsOnDisplay(_ id: UInt32, from actors: [MindActor]) -> [MindActor] {
    actors.filter { displayMembership.owners[$0.id] == id }
  }

  func objectCoordinator(forDisplay id: UInt32) -> ObjectCoordinator? {
    if let existing = objectCoordinators[id] { return existing }
    guard let config = objectCoordinatorConfig else { return nil }
    let created = ObjectCoordinator(interval: config.interval, seed: config.seed)
    created.onDiagnostic = { [weak self] message in self?.log("M7 " + message) }
    objectCoordinators[id] = created
    return created
  }

  func releaseFolder(actor: String) {
    for coordinator in objectCoordinators.values { _ = coordinator.release(actor: actor) }
  }

  var occupiedFolderIDs: Set<String> {
    objectCoordinators.values.reduce(into: Set<String>()) { $0.formUnion($1.occupiedFolderIDs) }
  }

  func desktopLayout() -> DisplayLayout {
    cachedDisplayLayout ?? readDesktopLayout()
  }

  func readDesktopLayout() -> DisplayLayout {
    let displays = NSScreen.screens.compactMap { screen -> DisplayArea? in
      guard let g = DisplayGeometry(screen: screen) else { return nil }
      return DisplayArea(
        id: g.id,
        frame: WorldRect(
          minX: g.frame.minX, minY: g.frame.minY, maxX: g.frame.maxX, maxY: g.frame.maxY),
        available: WorldRect(
          minX: sessionLifecycle.locked ? g.frame.minX : g.visible.minX,
          minY: sessionLifecycle.locked ? g.frame.minY : g.visible.minY,
          maxX: sessionLifecycle.locked ? g.frame.maxX : g.visible.maxX,
          maxY: sessionLifecycle.locked ? g.frame.maxY : g.visible.maxY),
        scale: g.scale)
    }
    return DisplayLayout(displays: displays, mainID: CGMainDisplayID())
  }

  func routeStageEvent(_ event: StageEvent, from id: UInt32, bridge: StageBridge?) {
    guard !sessionLifecycle.locked, !sessionLifecycle.sleeping else { return }
    switch event {
    case .pointerDown:
      guard pointerCaptureDisplayID == nil else { return }
      pointerCaptureDisplayID = id
    case .pointerUp(_, let point, let time):
      guard pointerCaptureDisplayID == nil || pointerCaptureDisplayID == id else { return }
      if let actor = handlingPressActor, handlingRuntimes[actor] != nil {
        migrateHeldActor(actor, pointer: point)
        do { _ = try handlingRuntimes[actor]?.move(pointer: point, at: time) } catch {
          log("N4 final pointer update failed actor=\(actor): \(error)")
        }
      }
      if toys?.isDraggingBall == true { migrateDraggedBall(pointer: point) }
    case .pointerMove(_, let point, _):
      if let captured = pointerCaptureDisplayID {
        guard captured == id else { return }
      } else {
        guard desktopLayout().display(at: point)?.id == id else { return }
      }
      if let actor = handlingPressActor, handlingRuntimes[actor] != nil {
        migrateHeldActor(actor, pointer: point)
      }
      if toys?.isDraggingBall == true { migrateDraggedBall(pointer: point) }
    case .hover:
      if let captured = pointerCaptureDisplayID, captured != id { return }
    default:
      break
    }
    bridge?.handle(event)
    if case .pointerUp = event { pointerCaptureDisplayID = nil }
  }

  func migrateDraggedBall(pointer: WorldPoint) {
    guard let toys else { return }
    let layout = desktopLayout()
    guard let change = displayMembership.drag("toy.ball", pointer: pointer, layout: layout),
      let destination = layout.display(id: change.to)
    else { return }
    do {
      try toys.updateGroundBounds(destination.available)
      engine?.cancelToy(named: "ball", at: ProcessInfo.processInfo.systemUptime - engineStart)
      pumpEngine()
      requestRedraw("display_drag")
      log("screen changed entity=toy.ball from=\(change.from) to=\(change.to) via=drag")
    } catch {
      displayMembership.assign("toy.ball", to: change.from)
      log("ERROR screen migration entity=toy.ball from=\(change.from) to=\(change.to): \(error)")
    }
  }

  /// Called after display topology changes, not for every animation tick.
  func reconcileDisplayOwnership(_ layout: DisplayLayout) throws {
    let pointer = NSEvent.mouseLocation
    var held = Set(handlingRuntimes.filter { !$0.value.isReleased }.map(\.key))
    if toys?.isDraggingBall == true { held.insert("toy.ball") }
    if toys?.wandOut == true { held.insert("toy.wand") }
    if let id = quickPress?.draggedTreat { held.insert("food.\(id)") }
    if let id = draggedPlacedTreat?.id { held.insert("food.\(id)") }
    let changes = displayMembership.reconcile(
      layout: layout, held: held, pointer: .init(x: pointer.x, y: pointer.y))
    let changedEntities = Set(changes.map(\.entity))
    for change in changes {
      log("screen changed entity=\(change.entity) from=\(change.from) to=\(change.to) via=unplug")
      if change.entity.hasPrefix("food."),
        let treatID = Int(change.entity.dropFirst("food.".count)), let food,
        let destination = layout.display(id: change.to)
      {
        if let owner = food.store.treats.first(where: { $0.id == treatID })?.owner {
          engine?.cancelFood(
            actor: owner, at: ProcessInfo.processInfo.systemUptime - engineStart,
            reason: "display removed")
          _ = food.store.release(actor: owner)
        }
        if held.contains(change.entity) {
          _ = food.store.drag(
            treatID, to: .init(x: pointer.x, y: pointer.y), bounds: destination.available)
        } else {
          _ = food.store.rehome(treatID, bounds: destination.available)
        }
      }
    }
    for cat in cats {
      guard let id = displayMembership.owners[cat.package.id],
        let area = layout.display(id: id),
        changedEntities.contains(cat.package.id) || priorDisplayAreas[id] != area
      else { continue }
      try cat.updateSize(preferences.size.sittingHeight, available: area.available)
      handlingRuntimes[cat.package.id]?.updateBounds(area.available)
    }
    if let id = displayMembership.owners["toy.ball"], let area = layout.display(id: id),
      changedEntities.contains("toy.ball") || priorDisplayAreas[id] != area
    {
      if toys?.isDraggingBall == true {
        try toys?.updateGroundBounds(area.available)
      } else {
        try toys?.rehomeBall(in: area.available)
      }
    }
    if let captured = pointerCaptureDisplayID, layout.display(id: captured) == nil {
      pointerCaptureDisplayID = nil
    }
    priorDisplayAreas = Dictionary(uniqueKeysWithValues: layout.displays.map { ($0.id, $0) })
    if !changes.isEmpty { requestRedraw("display_unplug") }
  }

  func migrateHeldActor(_ actor: String, pointer: WorldPoint) {
    guard let runtime = handlingRuntimes[actor], !runtime.isReleased,
      let cat = cats.first(where: { $0.package.id == actor })
    else { return }
    let layout = desktopLayout()
    guard let change = displayMembership.drag(actor, pointer: pointer, layout: layout),
      let destination = layout.display(id: change.to)
    else { return }
    do {
      try cat.updateSize(preferences.size.sittingHeight, available: destination.available)
      runtime.updateBounds(destination.available)
      requestRedraw("display_drag")
      log("screen changed entity=\(actor) from=\(change.from) to=\(change.to) via=drag")
    } catch {
      displayMembership.assign(actor, to: change.from)
      log("ERROR screen migration entity=\(actor) from=\(change.from) to=\(change.to): \(error)")
    }
  }

  /// Reconcile passive secondary surfaces without creating additional clocks.
  func reconcileSecondaryStages(primaryID: UInt32) throws {
    let screens = NSScreen.screens.compactMap { screen -> (UInt32, NSScreen)? in
      guard let id = DisplaySelector.id(screen), id != primaryID else { return nil }
      return (id, screen)
    }
    let current = Set(screens.map(\.0))
    for id in Array(secondaryStages.keys) where !current.contains(id) {
      secondaryStages.removeValue(forKey: id)?.close()
    }
    for (id, screen) in screens {
      if let surface = secondaryStages[id] {
        surface.updateScreen(screen)
      } else {
        let surface = try StageWindow(screen: screen)
        if args.contains("--debug") && args.contains("--handling-trace") {
          surface.onInputTrace = { [weak self] message in
            self?.log("N4 input-trace display=\(id) " + message)
          }
        }
        surface.onEvent = { [weak self] event in
          guard let self else { return }
          self.routeStageEvent(event, from: id, bridge: self.bridge)
        }
        let wandHeld = toys?.wandOut == true
        surface.setWandClickCapture(wandHeld)
        surface.setLocked(sessionLifecycle.locked)
        surface.show(monitorInput: wandHeld)
        secondaryStages[id] = surface
      }
    }
  }
  func setDisplayWarning(_ warning: String?) {
    guard displayWarning != warning else { return }
    displayWarning = warning
    let name = warning == nil ? "pawprint.fill" : "exclamationmark.triangle.fill"
    statusItem?.button?.image = NSImage(
      systemSymbolName: name, accessibilityDescription: warning ?? "我家的猫")
    statusItem?.button?.toolTip = warning
    rebuildStatusMenu()
    log(warning.map { "G3 ERROR \($0)" } ?? "G3 displayLink recovered")
  }

  func bindDisplay(_ screen: NSScreen, reason: String) {
    guard let geometry = DisplayGeometry(screen: screen), geometry.frame.width > 0,
      geometry.frame.height > 0, geometry.visible.width > 0, geometry.visible.height > 0
    else {
      setDisplayWarning("显示器区域不可用，使用后备时钟")
      return
    }
    do {
      try reconcileSecondaryStages(primaryID: geometry.id)
      if displayGeometry != geometry {
        stage?.updateScreen(screen)
        displayGeometry = geometry
        requestRedraw("screen_rebind")
        log(
          "G3 screen rebound id=\(geometry.id) kind=\(DisplaySelector.kind(screen)) frame=\(geometry.frame) visible=\(geometry.visible) reason=\(reason)"
        )
      }
      let layout = readDesktopLayout()
      cachedDisplayLayout = layout
      try reconcileDisplayOwnership(layout)
      displayLink?.invalidate()
      let link = screen.displayLink(target: self, selector: #selector(displayTick(_:)))
      link.add(to: .main, forMode: .common)
      link.isPaused = pausedAt != nil || sessionLifecycle.sleeping
      displayLink = link
      displayHeartbeat.bound(at: ProcessInfo.processInfo.systemUptime)
      log("G3 displayLink bound id=\(geometry.id) reason=\(reason)")
      if sessionLifecycle.locked && !sessionLifecycle.sleeping { reassertLockScreen() }
    } catch {
      setDisplayWarning("显示器恢复失败：\(error)")
    }
  }

  func rebindDisplay(reason: String) {
    displayHeartbeat.attempted(at: ProcessInfo.processInfo.systemUptime)
    let current = displayGeometry.flatMap { geometry in
      NSScreen.screens.first { DisplaySelector.id($0) == geometry.id }
    }
    let selected =
      current
      ?? DisplaySelector.select(
        preferred: displayGeometry == nil ? preferences.preferredDisplayID : nil)
    guard let screen = selected else {
      setDisplayWarning("没有可用显示器，使用后备时钟")
      return
    }
    bindDisplay(screen, reason: reason)
  }

  func startDisplayRecovery(screen: NSScreen) {
    bindDisplay(screen, reason: "startup")
    let screenToken = NotificationCenter.default.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
    ) { [weak self] _ in
      Task { @MainActor [weak self] in
        guard let self else { return }
        self.lastDisplayEvent = ("screen_configuration", ProcessInfo.processInfo.systemUptime)
        self.rebindDisplay(reason: "screen configuration")
      }
    }
    screenObservers.append(screenToken)
    for name in [
      NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
      NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidBecomeActiveNotification,
      NSWorkspace.sessionDidResignActiveNotification,
    ] {
      let token = NSWorkspace.shared.notificationCenter.addObserver(
        forName: name, object: nil, queue: .main
      ) { [weak self] _ in
        Task { @MainActor [weak self] in
          guard let self else { return }
          self.lastDisplayEvent = (name.rawValue, ProcessInfo.processInfo.systemUptime)
          self.rebindDisplay(reason: name.rawValue)
        }
      }
      workspaceObservers.append(token)
    }
    let timer = Timer(
      timeInterval: 1.0 / 24, target: self, selector: #selector(displayWatchdogFired),
      userInfo: nil, repeats: true)
    RunLoop.main.add(timer, forMode: .common)
    displayWatchdog = timer
  }

  @objc func displayWatchdogFired() {
    let now = ProcessInfo.processInfo.systemUptime
    guard !sessionLifecycle.sleeping, pausedAt == nil else {
      _ = displayFallback.recover(at: now)
      lastWatchdogTime = nil
      return
    }
    let watchdogGap = lastWatchdogTime.map { now - $0 }
    lastWatchdogTime = now
    if displayFallback.shouldReportError(at: now) {
      setDisplayWarning("显示时钟超过 10 秒未恢复，正在使用后备时钟")
    }
    guard displayHeartbeat.needsFallback(at: now, paused: pausedAt != nil) else { return }
    displayFallback.begin(at: now)
    if displayHeartbeat.shouldRebind(at: now, paused: false) {
      let event = lastDisplayEvent.map { "\($0.reason):age=\(String(format: "%.3f", now - $0.time))" } ?? "none"
      log(String(format: "G3 display fallback diagnostic callbackGap=%.3f watchdogGap=%.3f lastBindAge=%.3f event=%@",
        now - displayHeartbeat.lastCallback, watchdogGap ?? -1, now - displayHeartbeat.lastBind, event))
      rebindDisplay(reason: "watchdog")
    }
    // Never wait on a drawable while the display is absent or asleep.
    tick(render: false)
  }
}
