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
  @objc func showSettings() {
    if settingsWindow == nil {
      let controller = SettingsWindowController(preferences: preferences)
      controller.onChange = { [weak self] in self?.applyPreferences($0) }
      settingsWindow = controller
    }
    settingsWindow?.showWindow(nil)
    settingsWindow?.window?.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }
  func applyPreferences(_ value: AppPreferences) {
    do {
      if value.size != preferences.size {
        for cat in cats {
          if let available = availableForActor(cat.package.id) {
            try cat.updateSize(value.size.sittingHeight, available: available)
          }
        }
      }
      if value.activity != preferences.activity,
        let level = ActivityLevel(rawValue: value.activity.rawValue)
      {
        engine?.setActivity(level, at: ProcessInfo.processInfo.systemUptime - engineStart)
      }
      if value.foldersEnabled != preferences.foldersEnabled {
        worldSensor?.setFoldersEnabled(value.foldersEnabled)
      }
      try preferenceStore.save(value)
      preferences = value
      log(
        "M8 preferences saved size=\(value.size.rawValue) activity=\(value.activity.rawValue) folders=\(value.foldersEnabled)"
      )
    } catch { log("M8 settings error: \(error)") }
  }
  @objc func closeBackground() {
    background?.close()
    background = nil
    log("demo background closed")
  }
  @objc func endSafetyRun() { NSApp.terminate(nil) }
  @objc func toggleDebug(_ sender: NSMenuItem) {
    debug.toggle()
    sender.state = debug ? .on : .off
    stage?.debugEnabled = debug
    for surface in secondaryStages.values { surface.debugEnabled = debug }
  }
  @objc func displayTick(_ link: CADisplayLink) {
    guard pausedAt == nil, !sessionLifecycle.sleeping, link === displayLink else { return }
    let now = ProcessInfo.processInfo.systemUptime
    displayHeartbeat.callback(at: now)
    let elapsed = displayFallback.recover(at: now)
    if let elapsed {
      let sinceChange = lastDisplayEvent.map { String(format: "%.3f", now - $0.time) } ?? "unknown"
      let reason = lastDisplayEvent?.reason ?? "unknown"
      log(String(format: "G3 display fallback recovered fallbackSec=%.3f screenChange=%@ sinceChangeSec=%@",
        elapsed, reason, sinceChange))
    }
    let hadWarning = displayWarning != nil
    if hadWarning { setDisplayWarning(nil) }
    if elapsed != nil || hadWarning { requestRedraw("display_or_pause") }
    tick()
  }
  @objc func testPause() { if pausedAt == nil, let pauseItem { togglePause(pauseItem) } }
  @objc func testResume() { if pausedAt != nil, let pauseItem { togglePause(pauseItem) } }
  @objc func togglePause(_ sender: NSMenuItem) {
    guard !sessionLifecycle.sleeping else {
      log("M4 pause change ignored while displays are asleep")
      return
    }
    let now = ProcessInfo.processInfo.systemUptime
    if let pausedAt {
      let duration = now - pausedAt
      clock.shiftOrigin(by: duration)
      engineStart += duration
      displayHeartbeat.bound(at: now)
      self.pausedAt = nil
      visibleCats.forEach { $0.provider.setPaused(false) }
      pairPlayer?.provider.setPaused(false)
      stage?.setPaused(false)
      activityToken = ProcessInfo.processInfo.beginActivity(
        options: .userInitiated, reason: "MyCats animation")
      displayLink?.isPaused = false
      sender.title = "全部暂停"
      log("M4 resumed activity=on")
    } else {
      for runtime in handlingRuntimes.values {
        do { try runtime.pause() } catch {
          log("N4 handling pause failed actor=\(runtime.actor): \(error)")
        }
        engine?.endHandling(
          actor: runtime.actor, lifted: runtime.mode == .lift, at: now - engineStart)
      }
      if !handlingRuntimes.isEmpty { requestRedraw("display_or_pause") }
      handlingRuntimes.removeAll()
      pendingHandling = nil
      manualHoldActors.removeAll()
      if let press = quickPress, let id = press.draggedTreat { _ = food?.store.drop(id) }
      quickPress = nil
      stage?.setQuickActionButtons([])
      handlingPressActor = nil
      handlingWaitsForChain = false
      _ = handlingGesture.pause(
        point: .init(x: NSEvent.mouseLocation.x, y: NSEvent.mouseLocation.y))
      pausedAt = now
      displayLink?.isPaused = true
      cats.forEach { $0.provider.setPaused(true) }
      pairPlayer?.provider.setPaused(true)
      stage?.setPaused(true)
      if let token = activityToken {
        ProcessInfo.processInfo.endActivity(token)
        activityToken = nil
      }
      sender.title = "恢复"
      log("M4 paused activity=off")
    }
  }
}
