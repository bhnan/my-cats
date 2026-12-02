import Core
import Foundation
import PetPackKit
import Testing

@testable import Mind

private func foodActor(
  _ id: String, x: Double, speed: Double, sleeping: Bool = false,
  eat: Bool = true, hunger: Double = 0.8
) -> FoodActor {
  FoodActor(
    id: id, foot: .init(x: x, y: 10), bodyLength: 100, sleeping: sleeping,
    canEat: eat, canBeg: true, smellRadiusBodies: 6, gait: speed > 100 ? "run" : "walk",
    speedPointsPerSecond: speed, hunger: hunger)
}
@Test func foodClaimsAreExclusiveAndRespectArrivalTime() {
  var store = TreatStore()
  let b = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 500)
  _ = store.place(.init(x: 300, y: 10), bounds: b)
  _ = store.place(.init(x: 400, y: 10), bounds: b)
  var c = FoodCoordinator()
  let result = c.assign(
    actors: [foodActor("fast", x: 100, speed: 200), foodActor("slow", x: 100, speed: 50)],
    store: &store)
  #expect(result.count == 2)
  #expect(result[0].actor == "fast" && result[0].treat == 1 && result[0].gait == "run")
  #expect(result[1].actor == "slow" && result[1].treat == 2)
  #expect(c.assign(actors: [foodActor("other", x: 100, speed: 100)], store: &store).isEmpty)
}
@Test func sleepingCatsAndCatsWithoutEatNeverClaimFood() {
  var store = TreatStore()
  _ = store.place(.init(x: 100, y: 10), bounds: .init(minX: 0, minY: 0, maxX: 500, maxY: 500))
  var c = FoodCoordinator()
  #expect(
    c.assign(
      actors: [
        foodActor("sleep", x: 100, speed: 100, sleeping: true),
        foodActor("missing", x: 100, speed: 100, eat: false),
      ], store: &store
    ).isEmpty)
  #expect(store.treats.first?.owner == nil)
}
@Test func beggingRequiresStillCursorAndHasCooldown() {
  var c = FoodCoordinator()
  let p = WorldPoint(x: 100, y: 10)
  let actors = [foodActor("a", x: 100, speed: 100)]
  #expect(c.observeBeg(now: 0, mouse: p, actors: actors) == nil)
  #expect(c.observeBeg(now: 1.9, mouse: p, actors: actors) == nil)
  #expect(c.observeBeg(now: 2, mouse: p, actors: actors) == "a")
  c.committedBeg(actor: "a", at: 2)
  #expect(c.observeBeg(now: 121.9, mouse: p, actors: actors) == nil)
  #expect(c.observeBeg(now: 122, mouse: p, actors: actors) == nil)
  let moved = WorldPoint(x: 101, y: 10)
  #expect(c.observeBeg(now: 123, mouse: moved, actors: actors) == nil)
  #expect(c.observeBeg(now: 125, mouse: moved, actors: actors) == "a")
}

@Test func consumeWaitsForAnimationsShrinksThenCompletesOnce() {
  var store = TreatStore()
  var c = FoodCoordinator()
  _ = store.place(.init(x: 100, y: 10), bounds: .init(minX: 0, minY: 0, maxX: 500, maxY: 500))
  _ = store.claim(1, actor: "a")
  #expect(
    c.beginConsume(actor: "a", treat: 1, duration: 2, store: store)
      == .play(actor: "a", capability: "eat.in", duration: nil))
  #expect(c.advanceConsumption(now: 10, store: &store).isEmpty)
  #expect(
    c.animationFinished(actor: "a", capability: "eat.in", now: 10, store: &store)
      == .play(actor: "a", capability: "eat.loop", duration: 2))
  #expect(c.advanceConsumption(now: 11, store: &store).isEmpty)
  #expect(store.treats.first?.scale == 0.5)
  #expect(
    c.advanceConsumption(now: 12, store: &store) == [
      .ate(actor: "a", treat: 1), .play(actor: "a", capability: "eat.out", duration: nil),
    ])
  #expect(c.advanceConsumption(now: 13, store: &store).isEmpty)
  #expect(
    c.animationFinished(actor: "a", capability: "eat.out", now: 13, store: &store)
      == .finished(actor: "a"))
}

@Test func liftingWhileEatingReleasesClaimAndLeavesTreat() {
  var store = TreatStore()
  var c = FoodCoordinator()
  _ = store.place(.init(x: 100, y: 10), bounds: .init(minX: 0, minY: 0, maxX: 500, maxY: 500))
  _ = store.claim(1, actor: "a")
  _ = c.beginConsume(actor: "a", treat: 1, duration: 2, store: store)
  _ = c.animationFinished(actor: "a", capability: "eat.in", now: 0, store: &store)
  _ = c.advanceConsumption(now: 1, store: &store)
  c.cancelConsumption(actor: "a", store: &store)
  #expect(store.treats.count == 1 && store.treats[0].owner == nil)
  #expect(c.advanceConsumption(now: 3, store: &store).isEmpty)
}

@Test func foodBehaviorConfigContainsTunableDurationsAndApproach() throws {
  let url = URL(fileURLWithPath: "Resources/config/food.json")
  let config = try JSONDecoder().decode(FoodBehaviorConfig.self, from: Data(contentsOf: url))
  #expect(config.validate())
  #expect(config.eatingSeconds["xiashu"] == 3)
  #expect(config.eatingSeconds["xiaodongxi"] == 2)
  #expect(config.approachOffsetBodies == 0.3)
}

@Test func draggedTreatCannotBeClaimedUntilDropped() {
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 500, maxY: 500)
  var store = TreatStore()
  let placed = store.place(.init(x: 100, y: 100), bounds: bounds, bodyLength: 120, dragging: true)
  #expect(placed != nil)
  var coordinator = FoodCoordinator()
  #expect(coordinator.assign(actors: [foodActor("a", x: 100, speed: 100)], store: &store).isEmpty)
  let moved = store.drag(1, to: .init(x: 700, y: 80), bounds: bounds)
  #expect(moved)
  #expect(store.treats[0].ground == .init(x: 500, y: 80))
  #expect(store.treats[0].bodyLength == 120)
  let dropped = store.drop(1)
  #expect(dropped)
  #expect(!coordinator.assign(actors: [foodActor("a", x: 100, speed: 100)], store: &store).isEmpty)
}

@Test func placedTreatCanBePickedUpAndClaimIsReleasedButEatingCannot() throws {
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 500, maxY: 500)
  var store = TreatStore()
  _ = store.place(.init(x: 100, y: 100), bounds: bounds)
  _ = store.claim(1, actor: "a")
  let drag = store.beginDrag(1)
  #expect(drag.started && drag.previousOwner == "a")
  #expect(store.treats[0].owner == nil && store.treats[0].beingDragged)
  #expect(store.claim(1, actor: "b") == nil)
  let moved = store.drag(1, to: .init(x: 800, y: 400), bounds: bounds)
  #expect(moved)
  #expect(store.treats[0].ground == .init(x: 500, y: 400))
  let dropped = store.drop(1)
  #expect(dropped)
  #expect(store.claim(1, actor: "b") != nil)
  _ = store.beginEatingIntro(actor: "b")
  #expect(!store.beginDrag(1).started)
  #expect(store.startEating(1, actor: "b", at: 0, duration: 3) != nil)
  #expect(!store.beginDrag(1).started)
  #expect(store.treats[0].owner == "b" && !store.treats[0].beingDragged)
}

@Test func foodContestUsesArrivalTimeIndependentlyOfActorOrder() {
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 500)
  func winner(_ actors: [FoodActor]) -> String? {
    var store = TreatStore()
    _ = store.place(.init(x: 500, y: 10), bounds: bounds)
    var coordinator = FoodCoordinator()
    return coordinator.assign(actors: actors, store: &store).first?.actor
  }
  let fast = foodActor("z-runner", x: 300, speed: 200)
  let slow = foodActor("a-walker", x: 300, speed: 50)
  let third = foodActor("m-default", x: 300, speed: 75)
  #expect(winner([slow, third, fast]) == "z-runner")
  #expect(winner([fast, third, slow]) == "z-runner")
  let close = foodActor("a-walker", x: 490, speed: 50)
  #expect(winner([fast, third, close]) == "a-walker")
  #expect(winner([close, fast, third]) == "a-walker")
}

@Test func foodPersonalityDefaultsAndApproachAreIndependentOfHost() {
  let defaults = FoodParameters.fromPersonality([:])
  #expect(defaults.smellRadiusBodies == 6 && defaults.preferredGait == "walk")
  #expect(defaults.batTreatChance == 0)
  let configured = FoodParameters.fromPersonality([
    "foodGait": .string("run"), "smellRadiusBodies": .string("screen"),
    "batTreatChance": .number(0.3),
  ])
  #expect(configured.smellRadiusBodies == nil && configured.preferredGait == "run")
  #expect(configured.batTreatChance == 0.3)
  let approach = FoodApproach(
    foot: .init(x: 100, y: 10), bodyLength: 100,
    ground: .init(x: 300, y: 10), bounds: .init(minX: 0, minY: 0, maxX: 500, maxY: 500),
    offsetBodies: 0.3)
  #expect(approach.facing == .right && approach.target.x == 270)
  #expect(approach.targetAfterBat.x == 320)
}

@Test func foodActorWithoutPersonalityUsesRealWalkSpeed() throws {
  let data = try Data(contentsOf: URL(fileURLWithPath: "Resources/config/needs-default.json"))
  let parameters = try JSONDecoder().decode(NeedsParameters.self, from: data)
  let needs = NeedsState(parameters: parameters)
  let actor = MindActor(
    id: "third", capabilities: ["move.walk", "eat.in", "eat.loop", "eat.out"],
    foot: .init(x: 100, y: 10), bodyLength: 120, needs: needs)
  let candidate = FoodActor.candidate(actor: actor, personality: [:], gaitSpeeds: ["walk": 0.5])
  #expect(candidate?.gait == "walk" && candidate?.speedPointsPerSecond == 60)
  #expect(candidate?.smellRadiusBodies == 6 && candidate?.canEat == true)
}

@Test func foodAssignmentsRespectHostVisibleItems() {
  var store = TreatStore()
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 500)
  _ = store.place(.init(x: 100, y: 10), bounds: bounds)
  _ = store.place(.init(x: 300, y: 10), bounds: bounds)
  var coordinator = FoodCoordinator()
  let result = coordinator.assign(
    actors: [foodActor("left", x: 100, speed: 100), foodActor("right", x: 300, speed: 100)],
    store: &store, visibleTreats: ["left": [2], "right": [1]])
  #expect(result.count == 2)
  #expect(result.first(where: { $0.actor == "left" })?.treat == 2)
  #expect(result.first(where: { $0.actor == "right" })?.treat == 1)
}
