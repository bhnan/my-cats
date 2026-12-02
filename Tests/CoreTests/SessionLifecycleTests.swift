import Testing
@testable import Core

@Test func lockDoesNotPauseAndUnlockRestoresInteractions() {
  var state = SessionLifecycle()
  state.apply(.locked)
  #expect(state.locked && !state.sleeping)
  state.apply(.unlocked)
  #expect(!state.locked && !state.sleeping)
}

@Test func overlappingSleepSourcesDoNotResumePrematurely() {
  var state = SessionLifecycle()
  state.apply(.locked)
  state.apply(.displaySlept)
  state.apply(.systemSlept)
  state.apply(.systemWoke)
  #expect(state.locked && state.sleeping)
  state.apply(.displayWoke)
  #expect(state.locked && !state.sleeping)
  state.apply(.unlocked)
  #expect(!state.locked && !state.sleeping)
}

@Test func fakeNotificationsEmitLifecycleEffectsExactlyOnce() {
  var state = SessionLifecycle()
  #expect(state.apply(.locked) == [.enterLock])
  #expect(state.apply(.locked).isEmpty)
  #expect(state.apply(.displaySlept) == [.pauseForSleep])
  #expect(state.apply(.systemSlept).isEmpty)
  #expect(state.apply(.displayWoke).isEmpty)
  #expect(state.apply(.systemWoke) == [.resumeFromSleep])
  #expect(state.apply(.unlocked) == [.leaveLock])
}

@Test func sessionResignPreservesLockDisplayOnlyOnOwnConsole() {
  #expect(!SessionLifecycle.hideOnResign(onConsole: true))
  #expect(SessionLifecycle.hideOnResign(onConsole: false))
  #expect(SessionLifecycle.hideOnResign(onConsole: nil))
}

@Test func lockedWorldUsesFullScreenWithoutDesktopObjects() {
  let usable = WorldRect(minX: 0, minY: 20, maxX: 100, maxY: 90)
  let screen = WorldRect(minX: 0, minY: 0, maxX: 100, maxY: 100)
  let world = WorldSnapshot(
    available: usable, frontWindow: nil,
    folders: [.init(id: "folder", bounds: usable)], foldersAuthorized: true)
  let locked = LockScreenWorld.snapshot(from: world, screen: screen)
  #expect(locked.available == screen)
  #expect(locked.folders.isEmpty && locked.windows.isEmpty && locked.frontWindow == nil)
  #expect(locked.foldersAuthorized)
}
