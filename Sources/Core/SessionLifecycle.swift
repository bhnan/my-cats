import Foundation

/// Lock and sleep are independent: lock keeps the scene live, sleep pauses it.
public struct SessionLifecycle: Sendable, Equatable {
  public enum Event: Sendable { case locked, unlocked, displaySlept, displayWoke, systemSlept, systemWoke }
  public enum Effect: Sendable, Equatable { case enterLock, leaveLock, pauseForSleep, resumeFromSleep }
  public private(set) var locked = false
  public private(set) var displayAsleep = false
  public private(set) var systemAsleep = false
  public init() {}
  public var sleeping: Bool { displayAsleep || systemAsleep }
  /// During a lock the session may resign but remain on the console. Unknown
  /// ownership fails closed so no overlay leaks onto another user's session.
  public static func hideOnResign(onConsole: Bool?) -> Bool { onConsole != true }
  @discardableResult public mutating func apply(_ event: Event) -> [Effect] {
    let wasLocked = locked, wasSleeping = sleeping
    switch event {
    case .locked: locked = true
    case .unlocked: locked = false
    case .displaySlept: displayAsleep = true
    case .displayWoke: displayAsleep = false
    case .systemSlept: systemAsleep = true
    case .systemWoke: systemAsleep = false
    }
    var effects: [Effect] = []
    if wasLocked != locked { effects.append(locked ? .enterLock : .leaveLock) }
    if wasSleeping != sleeping { effects.append(sleeping ? .pauseForSleep : .resumeFromSleep) }
    return effects
  }
}

public enum LockScreenWorld {
  /// Finder and ordinary desktop windows are not present on the lock screen.
  public static func snapshot(from world: WorldSnapshot, screen: WorldRect) -> WorldSnapshot {
    WorldSnapshot(
      available: screen, frontWindow: nil, folders: [],
      foldersAuthorized: world.foldersAuthorized, windows: [])
  }
}
