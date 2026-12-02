import AppKit
import Core
import CoreGraphics
import Foundation
import Stage

@MainActor extension AppDelegate {
  /// The distributed notifications are a hint: only the system session state
  /// is trusted before creating an overlay above the lock screen.
  func startSessionEvents() {
    let center = DistributedNotificationCenter.default()
    for name in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
      let token = center.addObserver(forName: .init(name), object: nil, queue: .main) { [weak self] _ in
        Task { @MainActor [weak self] in
          self?.reconcileSessionLock()
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.reconcileSessionLock()
          }
        }
      }
      distributedSessionObservers.append(token)
    }
    let workspace = NSWorkspace.shared.notificationCenter
    let events: [(Notification.Name, SessionLifecycle.Event)] = [
      (NSWorkspace.willSleepNotification, .systemSlept),
      (NSWorkspace.didWakeNotification, .systemWoke),
      (NSWorkspace.screensDidSleepNotification, .displaySlept),
      (NSWorkspace.screensDidWakeNotification, .displayWoke),
    ]
    for (name, event) in events {
      let token = workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.applySessionEvent(event) }
      }
      workspaceObservers.append(token)
    }
    for (name, active) in [
      (NSWorkspace.sessionDidResignActiveNotification, false),
      (NSWorkspace.sessionDidBecomeActiveNotification, true),
    ] {
      let token = workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
        Task { @MainActor [weak self] in
          guard let self, self.sessionLifecycle.locked else { return }
          if active {
            for surface in self.allSurfaces().values { surface.show(monitorInput: false) }
            self.reassertLockScreen()
          } else {
            // A lock can resign the session while it is still on this console.
            // Hide only when switching users or when console ownership is unknown.
            let info = CGSessionCopyCurrentDictionary() as? [String: Any]
            if SessionLifecycle.hideOnResign(onConsole: info?["kCGSSessionOnConsoleKey"] as? Bool) {
              for surface in self.allSurfaces().values { surface.hideForInactiveSession() }
            }
          }
        }
      }
      workspaceObservers.append(token)
    }
    sessionPollTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
      Task { @MainActor [weak self] in self?.reconcileSessionLock() }
    }
    reconcileSessionLock()
    if CGDisplayIsAsleep(CGMainDisplayID()) != 0 { applySessionEvent(.displaySlept) }
  }

  func reconcileSessionLock() {
    #if MYCATS_TEST_DRIVER
      if sessionTestOverride { return }
    #endif
    guard let info = CGSessionCopyCurrentDictionary() as? [String: Any] else { return }
    let locked = (info["CGSSessionScreenIsLocked"] as? Bool) ?? false
    if !locked && !sessionLifecycle.locked && !sessionLifecycle.sleeping && retiredLockWindows.isEmpty {
      var baseline: [UInt32: [UInt32: Bool]] = [:]
      for (id, surface) in allSurfaces() {
        baseline[id] = WindowStackInspector.baseline(own: surface.windowNumber, display: id)
      }
      desktopOrderBaseline = baseline
    }
    applySessionEvent(locked ? .locked : .unlocked)
  }

  /// This entry point also accepts in-process fake notifications in tests; it
  /// never posts a system-wide lock notification.
  func applySessionEvent(_ event: SessionLifecycle.Event) {
    for effect in sessionLifecycle.apply(event) {
      switch effect {
      case .enterLock:
        log("SESSION locked")
        enterLockedSession()
      case .leaveLock:
        log("SESSION unlocked")
        leaveLockedSession()
      case .pauseForSleep:
        enterSessionSleep()
      case .resumeFromSleep:
        leaveSessionSleep()
      }
    }
  }

  func enterSessionSleep() {
    let now = ProcessInfo.processInfo.systemUptime
    sleepPauseStarted = now
    worldSensor?.setSession(locked: sessionLifecycle.locked, suspended: true)
    displayLink?.isPaused = true
    cats.forEach { $0.provider.setPaused(true) }
    pairPlayer?.provider.setPaused(true)
    for surface in allSurfaces().values { surface.setPaused(true) }
    if let activityToken {
      ProcessInfo.processInfo.endActivity(activityToken)
      self.activityToken = nil
    }
    log("SESSION sleep paused scene=1 decode=1 sense=1")
  }

  func leaveSessionSleep() {
    let now = ProcessInfo.processInfo.systemUptime
    if let start = sleepPauseStarted, pausedAt == nil {
      let elapsed = max(0, now - start)
      clock.shiftOrigin(by: elapsed)
      engineStart += elapsed
    }
    sleepPauseStarted = nil
    toys?.resetClock()
    worldSensor?.setSession(locked: sessionLifecycle.locked, suspended: false)
    if pausedAt == nil {
      cats.forEach { $0.provider.setPaused(false) }
      pairPlayer?.provider.setPaused(false)
      for surface in allSurfaces().values { surface.setPaused(false) }
      activityToken = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "MyCats animation")
      rebindDisplay(reason: "session wake")
    }
    log("SESSION wake restored scene=\(pausedAt == nil ? 1 : 0) decode=\(pausedAt == nil ? 1 : 0) sense=1")
  }
}
