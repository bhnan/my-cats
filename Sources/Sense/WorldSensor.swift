import AppKit
import Core
import CoreGraphics
import Foundation

/// Polls positions only; no window title is read and no screenshot is taken.
@MainActor public final class WorldSensor {
  public private(set) var snapshot: WorldSnapshot
  public var onSnapshot: ((WorldSnapshot) -> Void)?, onDiagnostic: ((String) -> Void)?
  private var accumulator: SnapshotAccumulator
  private var timer: Timer?, observer: NSObjectProtocol?, lastWindow = -Double.infinity,
    lastFinder = -Double.infinity
  private var objectsLogThrottle = ObjectsLogThrottle()
  private var finderInFlight = false, foldersEnabled: Bool, denied = false,
    reportedWindowSample = false
  private var sessionLocked = false, suspended = false, sessionEpoch = 0
  private var displaySnapshots: [UInt32: WorldSnapshot] = [:]
  private let displayID: UInt32?
  private let queue = DispatchQueue(label: "local.mycats.finder", qos: .utility)
  public init(available: WorldRect, foldersEnabled: Bool, displayID: UInt32? = nil) {
    accumulator = SnapshotAccumulator(available: available)
    snapshot = accumulator.snapshot
    self.foldersEnabled = foldersEnabled
    self.displayID = displayID
  }
  private var selectedScreen: NSScreen? { DisplaySelector.select(preferred: displayID) }
  /// Other displays share the same window/Finder poll; their usable folders
  /// are filtered against that display's own available rectangle.
  public func snapshot(forDisplay id: UInt32) -> WorldSnapshot? {
    displaySnapshots[id]
  }
  public func start() {
    guard observer == nil else { return }
    observer = NotificationCenter.default.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
    ) { [weak self] _ in
      Task { @MainActor [weak self] in self?.screenChanged() }
    }
    screenChanged()
    poll()
    scheduleTimer()
  }
  private func scheduleTimer() {
    guard timer == nil, !suspended, !sessionLocked else { return }
    timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
      Task { @MainActor [weak self] in self?.poll() }
    }
  }
  public func stop() {
    timer?.invalidate()
    timer = nil
    if let observer { NotificationCenter.default.removeObserver(observer) }
    observer = nil
  }
  /// The last desktop snapshot stays private while locked and while asleep.
  public func setSession(locked: Bool, suspended: Bool) {
    guard sessionLocked != locked || self.suspended != suspended else { return }
    sessionLocked = locked
    self.suspended = suspended
    sessionEpoch += 1
    if suspended {
      timer?.invalidate()
      timer = nil
      return
    }
    if locked {
      timer?.invalidate()
      timer = nil
      screenChanged()
      return
    }
    if observer != nil { scheduleTimer() }
    lastWindow = -Double.infinity
    lastFinder = -Double.infinity
    screenChanged()
    if !locked { poll() }
  }
  /// A user setting can disable Finder immediately without touching TCC.
  public func setFoldersEnabled(_ enabled: Bool) {
    guard foldersEnabled != enabled else { return }
    foldersEnabled = enabled
    if !enabled {
      accumulator.updateFolders(.denied, now: ProcessInfo.processInfo.systemUptime)
      publish()
      onDiagnostic?("folders disabled by setting")
    } else if !denied {
      accumulator.updateFolders(.success([]), now: ProcessInfo.processInfo.systemUptime)
      lastFinder = -Double.infinity
      publish()
      poll()
    }
  }
  private func publish() {
    guard !suspended else { return }
    snapshot = accumulator.snapshot
    var next: [UInt32: WorldSnapshot] = [:]
    for screen in NSScreen.screens {
      guard let id = DisplaySelector.id(screen) else { continue }
      let v = sessionLocked ? screen.frame : screen.visibleFrame
      let scoped = accumulator.snapshot(
        available: WorldRect(minX: v.minX, minY: v.minY, maxX: v.maxX, maxY: v.maxY))
      next[id] = sessionLocked ? LockScreenWorld.snapshot(from: scoped, screen: scoped.available) : scoped
    }
    displaySnapshots = next
    if sessionLocked, let selected = selectedScreen, let id = DisplaySelector.id(selected),
      let locked = next[id]
    { snapshot = locked }
    onSnapshot?(snapshot)
  }
  private func screenChanged() {
    guard !suspended, let screen = selectedScreen else { return }
    let v = sessionLocked ? screen.frame : screen.visibleFrame
    accumulator.updateScreen(WorldRect(minX: v.minX, minY: v.minY, maxX: v.maxX, maxY: v.maxY))
    publish()
    onDiagnostic?("screen updated")
  }
  private func poll() {
    guard !suspended, !sessionLocked else { return }
    let now = ProcessInfo.processInfo.systemUptime
    if objectsLogThrottle.due(at: now) {
      let d = accumulator.folderDiagnostics
      let reasons = d.candidates.filter { !$0.usable }.map { candidate in
        let blockers = candidate.blockers.map { "\($0.ownerPID):\($0.number)" }.joined(
          separator: ",")
        return
          "id=\(candidate.id) covered=\(String(format: "%.3f", candidate.coveredFraction)) outside=\(String(format: "%.3f", candidate.outsideFraction)) windows=[\(blockers)]"
      }.joined(separator: ";")
      onDiagnostic?(
        "objects finder=\(d.finderCount.map(String.init) ?? "unknown") retained=\(d.retainedCount) usable=\(d.usableCount) authorized=\(d.authorized) enabled=\(foldersEnabled) status=\(d.status) unavailable={\(reasons)}"
      )
    }
    if now - lastWindow >= 1 {
      lastWindow = now
      pollWindows()
    }
    if foldersEnabled && !denied && !finderInFlight && now - lastFinder >= 5 {
      lastFinder = now
      finderInFlight = true
      guard let screen = NSScreen.screens.first else {
        finderInFlight = false
        return
      }
      let f = screen.frame
      let frame = WorldRect(minX: f.minX, minY: f.minY, maxX: f.maxX, maxY: f.maxY)
      let epoch = sessionEpoch
      queue.async { [weak self] in
        let result = FinderQuery.fetch(screen: frame)
        Task { @MainActor [weak self] in self?.finderFinished(result, epoch: epoch) }
      }
    }
  }
  private func finderFinished(_ result: Result<[WorldFolder], FinderQueryFailure>, epoch: Int) {
    finderInFlight = false
    guard epoch == sessionEpoch, !sessionLocked, !suspended else {
      if !sessionLocked && !suspended { poll() }
      return
    }
    guard foldersEnabled else { return }
    let now = ProcessInfo.processInfo.systemUptime
    switch result {
    case .success(let folders):
      accumulator.updateFolders(.success(folders), now: now)
    case .failure(let error):
      if error.isDenied {
        denied = true
        accumulator.updateFolders(.denied, now: now)
        onDiagnostic?("Finder authorization denied code=\(error.code)")
      } else {
        accumulator.updateFolders(.failure, now: now)
        onDiagnostic?("Finder query failed code=\(error.code) reason=\(error.message)")
      }
    }
    publish()
  }
  private func pollWindows() {
    guard let screen = NSScreen.screens.first,
      let list = CGWindowListCopyWindowInfo(
        [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
    else { return }
    let own = ProcessInfo.processInfo.processIdentifier
    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
    var windows: [WorldWindow] = []
    for item in list {
      guard (item[kCGWindowLayer as String] as? Int) == 0,
        let pid = (item[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, pid != own,
        let number = (item[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
        let b = item[kCGWindowBounds as String] as? [String: Any],
        let rect = CGRect(dictionaryRepresentation: b as CFDictionary), rect.width > 0,
        rect.height > 0,
        ((item[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1) > 0
      else { continue }
      let f = screen.frame
      let r = WorldRect(
        minX: f.minX + rect.minX, minY: f.maxY - rect.maxY, maxX: f.minX + rect.maxX,
        maxY: f.maxY - rect.minY)
      windows.append(WorldWindow(ownerPID: pid, number: number, bounds: r))
    }
    let foreground = windows.first(where: { $0.ownerPID == front })
    accumulator.updateWindows(front: foreground, occluderWindows: windows)
    publish()
    if !reportedWindowSample {
      reportedWindowSample = true
      if let window = foreground {
        let b = window.bounds
        onDiagnostic?(
          "front window sample pid=\(window.ownerPID) bounds=(\(b.minX),\(b.minY),\(b.maxX),\(b.maxY)) normalWindows=\(windows.count)"
        )
      } else {
        onDiagnostic?("front window sample unavailable normalWindows=\(windows.count)")
      }
    }
  }
}
