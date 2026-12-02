import Core
import Testing

@testable import Mind

@Test func quickBarAppearsAboveCatAndHidesAfterExit() throws {
  var bar = QuickActionBar()
  let bounds = WorldRect(minX: 100, minY: 100, maxX: 200, maxY: 200)
  let p = WorldPoint(x: 150, y: 150)
  func update(_ t: Double, _ p: WorldPoint, _ id: String?, _ speed: Double = 0, _ count: Int = 0) {
    bar.update(
      now: t, pointer: p, speed: speed, hitActor: id, actorBounds: bounds,
      symbols: ["🍗", "🧶", "🪶", "🤗", "⚡"], enabled: true, suppressed: false, treatCount: count,
      hasBall: true, hasWand: false, canHold: true)
  }
  update(0, p, "a")
  update(0.49, p, "a")
  #expect(bar.buttons.isEmpty)
  update(0.5, p, "a", 0, 3)
  #expect(bar.buttons.map(\.symbol) == ["🍗", "🧶", "🤗"])
  #expect(bar.buttons.allSatisfy { $0.frame.minY == 208 })
  let first = try #require(bar.buttons.first)
  #expect(!first.enabled)
  let firstPoint = WorldPoint(x: first.frame.minX + 14, y: first.frame.minY + 14)
  #expect(bar.hit(firstPoint) == nil)
  update(1, firstPoint, nil, 0, 2)
  #expect(bar.hit(firstPoint) == "🍗")
  update(2.5, firstPoint, nil, 0, 3)
  #expect(bar.hit(firstPoint) == nil)
  #expect(bar.actor == "a")
  let far = WorldPoint(x: 500, y: 500)
  update(3, far, nil)
  update(4, far, nil)
  #expect(bar.actor == nil)
}

@Test func quickBarRequiresSlowContinuousHoverAndRespectsSwitch() {
  var bar = QuickActionBar()
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 100, maxY: 100)
  let p = WorldPoint(x: 50, y: 50)
  func update(_ t: Double, speed: Double, enabled: Bool) {
    bar.update(
      now: t, pointer: p, speed: speed, hitActor: "a", actorBounds: bounds, symbols: ["🍗"],
      enabled: enabled, suppressed: false, treatCount: 0, hasBall: false, hasWand: false,
      canHold: false)
  }
  update(0, speed: 29, enabled: true)
  update(0.4, speed: 30, enabled: true)
  update(0.8, speed: 0, enabled: true)
  update(1.2, speed: 0, enabled: true)
  #expect(bar.actor == nil)
  update(1.31, speed: 0, enabled: true)
  #expect(bar.actor == "a")
  update(1.4, speed: 0, enabled: false)
  #expect(bar.actor == nil)
}

@Test func quickBarNeverShowsFoodWithoutAPackage() {
  var bar = QuickActionBar()
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 100, maxY: 100)
  let point = WorldPoint(x: 50, y: 50)
  func update(_ time: Double, hasFood: Bool) {
    bar.update(
      now: time, pointer: point, speed: 0, hitActor: "a", actorBounds: bounds,
      symbols: ["🍗", "🧶"], enabled: true, suppressed: false, treatCount: 0,
      hasBall: true, hasWand: false, canHold: false, hasFood: hasFood)
  }
  update(0, hasFood: false)
  update(0.6, hasFood: false)
  #expect(bar.buttons.map(\.symbol) == ["🧶"])
  update(1, hasFood: false)
  #expect(!bar.buttons.contains { $0.symbol == "🍗" })
}

@Test func quickBarTracksVisibleCatWhenItMoves() throws {
  var bar = QuickActionBar()
  let p = WorldPoint(x: 50, y: 50)
  let first = WorldRect(minX: 0, minY: 0, maxX: 100, maxY: 100)
  let moved = WorldRect(minX: 20, minY: 10, maxX: 120, maxY: 110)
  for time in [0.0, 0.6] {
    bar.update(
      now: time, pointer: p, speed: 0, hitActor: "a", actorBounds: first,
      symbols: ["🍗"], enabled: true, suppressed: false, treatCount: 0,
      hasBall: false, hasWand: false, canHold: false)
  }
  let old = try #require(bar.buttons.first?.frame)
  bar.update(
    now: 0.7, pointer: p, speed: 0, hitActor: "a", actorBounds: moved,
    symbols: ["🍗"], enabled: true, suppressed: false, treatCount: 0,
    hasBall: false, hasWand: false, canHold: false)
  let now = try #require(bar.buttons.first?.frame)
  #expect(now.minX - old.minX == 20 && now.minY - old.minY == 10)
}

@Test func quickFoodPlacementUsesFacingAndBounds() {
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 500, maxY: 500)
  let foot = WorldPoint(x: 100, y: 200)
  #expect(
    QuickActionBar.foodPoint(foot: foot, facing: .right, bodyLength: 100, bounds: bounds)
      == .init(x: 180, y: 200))
  #expect(
    QuickActionBar.foodPoint(foot: foot, facing: .left, bodyLength: 100, bounds: bounds)
      == .init(x: 20, y: 200))
  #expect(
    QuickActionBar.foodPoint(foot: foot, facing: .left, bodyLength: 200, bounds: bounds)
      == .init(x: 0, y: 200))
  #expect(
    QuickActionBar.foodPoint(foot: foot, facing: .right, bodyLength: 0, bounds: bounds) == nil)
}

@Test func lightningRequiresParkourCapabilities() {
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 100, maxY: 100)
  let point = WorldPoint(x: 50, y: 50)
  func visible(_ enabled: Bool) -> [String] {
    var bar = QuickActionBar()
    for time in [0.0, 0.6] {
      bar.update(
        now: time, pointer: point, speed: 0, hitActor: "a", actorBounds: bounds,
        symbols: ["⚡"], enabled: true, suppressed: false, treatCount: 0,
        hasBall: false, hasWand: false, canHold: false, canParkour: enabled)
    }
    return bar.buttons.map(\.symbol)
  }
  #expect(visible(true) == ["⚡"])
  #expect(visible(false).isEmpty)
}

@Test func criticalInteractionsGreyEveryQuickActionAndRestoreAfterwards() throws {
  var bar = QuickActionBar()
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 100, maxY: 100)
  let p = WorldPoint(x: 50, y: 50)
  func update(_ t: Double, blocked: Bool, parkour: Bool = true) {
    bar.update(
      now: t, pointer: p, speed: 0, hitActor: "cat", actorBounds: bounds,
      symbols: ["🍗", "🧶", "🪶", "🤗", "⚡"], enabled: true, suppressed: false,
      treatCount: 0, hasBall: true, hasWand: true, canHold: true, canParkour: true,
      interactionBlocked: blocked, parkourAvailable: parkour)
  }
  update(0, blocked: false)
  update(0.6, blocked: false)
  #expect(bar.buttons.count == 5 && bar.buttons.allSatisfy { $0.enabled })
  update(0.7, blocked: true)  // held, pair playback and fear are passed through this gate
  #expect(bar.buttons.count == 5 && bar.buttons.allSatisfy { !$0.enabled })
  let first = try #require(bar.buttons.first)
  #expect(bar.hit(.init(x: first.frame.minX + 14, y: first.frame.minY + 14)) == nil)
  update(0.8, blocked: false, parkour: false)
  #expect(bar.buttons.first(where: { $0.symbol == "⚡" })?.enabled == false)
  #expect(bar.buttons.filter { $0.symbol != "⚡" }.allSatisfy { $0.enabled })
  update(0.9, blocked: false)
  #expect(bar.buttons.allSatisfy { $0.enabled })
}

@Test func lightningPreemptsAttentionWithoutLosingTheRequest() {
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 600)
  let engine = ScriptEngine(
    library: .init(scripts: [], issues: []), bounds: bounds, automatic: false)
  let point = WorldPoint(x: 500, y: 100)
  let actor = MindActor(
    id: "cat", capabilities: ["zoom.in", "move.sprint", "zoom.out"],
    stateFlags: ["sitting"], foot: point, bodyLength: 100)
  #expect(
    engine.requestAttention(actor: actor, target: .init(x: 600, y: 100), source: "cursor", at: 0))
  _ = engine.tick(at: 0, actors: [actor])
  #expect(engine.reservations["cat"] == "__attention_cat")
  #expect(engine.canRequestParkour(actor: "cat"))
  let steps: [ParkourStep] = [
    .sprint(from: point, to: .init(x: 100, y: 100)),
    .sprint(from: .init(x: 100, y: 100), to: .init(x: 900, y: 100)),
    .sprint(from: .init(x: 900, y: 100), to: .init(x: 100, y: 100)),
    .sprint(from: .init(x: 100, y: 100), to: .init(x: 900, y: 100)),
  ]
  let plan = ParkourPlan(steps: steps, estimatedSeconds: 20)
  #expect(engine.requestParkour(actor: actor, plan: plan, trigger: .quickAction, at: 0.1))
}

@Test func lightningMayReplaceAttentionStillWaitingToStart() {
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 600)
  let engine = ScriptEngine(
    library: .init(scripts: [], issues: []), bounds: bounds, automatic: false)
  let point = WorldPoint(x: 500, y: 100)
  let actor = MindActor(
    id: "cat", capabilities: ["zoom.in", "move.sprint", "zoom.out"],
    stateFlags: ["sitting"], foot: point, bodyLength: 100)
  #expect(
    engine.requestAttention(actor: actor, target: .init(x: 600, y: 100), source: "cursor", at: 0))
  #expect(engine.canRequestParkour(actor: "cat"))
  let steps: [ParkourStep] = [
    .sprint(from: point, to: .init(x: 100, y: 100)),
    .sprint(from: .init(x: 100, y: 100), to: .init(x: 900, y: 100)),
    .sprint(from: .init(x: 900, y: 100), to: .init(x: 100, y: 100)),
    .sprint(from: .init(x: 100, y: 100), to: .init(x: 900, y: 100)),
  ]
  #expect(
    engine.requestParkour(
      actor: actor, plan: .init(steps: steps, estimatedSeconds: 20),
      trigger: .quickAction, at: 0.01))
  _ = engine.tick(at: 0.02, actors: [actor])
  #expect(engine.reservations["cat"] == "__parkour_cat")
}

@Test func quickInteractionPolicyBlocksEachCriticalState() {
  func blocked(_ i: Int) -> Bool {
    QuickInteractionPolicy.blocked(
      handling: i == 0, pendingHandling: i == 1, joint: i == 2,
      paused: i == 3, draggingBall: i == 4, parkour: i == 5, startled: i == 6)
  }
  for i in 0..<7 { #expect(blocked(i)) }
  #expect(!blocked(7))
}

@Test func quickPolicyDisablesCriticalClipsAndUnavailableParkour() {
  #expect(
    QuickInteractionPolicy.displayBlocked(
      interactionBlocked: false, clipCapabilities: ["fear.startle"]))
  #expect(
    QuickInteractionPolicy.displayBlocked(interactionBlocked: false, clipCapabilities: ["zoom.in"]))
  #expect(
    !QuickInteractionPolicy.displayBlocked(interactionBlocked: false, clipCapabilities: ["attend"]))
  #expect(
    QuickInteractionPolicy.parkourAvailable(engineAccepts: true, eating: false, sleeping: false))
  #expect(
    !QuickInteractionPolicy.parkourAvailable(engineAccepts: true, eating: true, sleeping: false))
  #expect(
    !QuickInteractionPolicy.parkourAvailable(engineAccepts: true, eating: false, sleeping: true))
}
