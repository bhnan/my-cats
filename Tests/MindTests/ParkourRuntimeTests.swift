import Core
import Testing

@testable import Mind

@Test func parkourRuntimeTracksLandingAndMissingPlatform() {
  let foot = WorldPoint(x: 100, y: 100)
  let end = WorldPoint(x: 150, y: 200)
  let source = ParkourPlatform.Source.folder("test")
  let platform = ParkourPlatform(source: source, minX: 100, maxX: 200, y: 200)
  let plan = ParkourPlan(
    steps: [.jump(from: foot, to: end, platform: source)], estimatedSeconds: 12)
  var run = ParkourRuntime(director: ParkourDirector(), plan: plan, groundY: 100, requestedAt: 0)
  #expect(
    run.advance(
      now: 1, actor: "a", reservation: "__parkour_a", moving: true,
      jump: .init(token: 1, target: end, started: true), platforms: [platform]) == .frontmost(false)
  )
  #expect(!run.landingPlatformMissing([platform]))
  #expect(run.landingPlatformMissing([]))
  #expect(
    run.advance(
      now: 2, actor: "a", reservation: "__parkour_a", moving: false,
      jump: .init(token: 1, target: end, started: true), platforms: [])
      == .emergency("landing platform disappeared"))
}

@Test func parkourRuntimeAbandonsOrFinishesAccordingToReservation() {
  let plan = ParkourPlan(steps: [], estimatedSeconds: 12)
  var late = ParkourRuntime(director: ParkourDirector(), plan: plan, groundY: 0, requestedAt: 0)
  #expect(
    late.advance(
      now: 61, actor: "a", reservation: nil, moving: false,
      jump: nil, platforms: []) == .abandoned)
  var normal = ParkourRuntime(director: ParkourDirector(), plan: plan, groundY: 0, requestedAt: 0)
  #expect(
    normal.advance(
      now: 1, actor: "a", reservation: "__parkour_a", moving: true,
      jump: nil, platforms: []) == .none)
  #expect(
    normal.advance(
      now: 2, actor: "a", reservation: nil, moving: false,
      jump: nil, platforms: []) == .finished(recovery: false))
  normal.dropping = true
  #expect(
    normal.advance(
      now: 3, actor: "a", reservation: nil, moving: false,
      jump: nil, platforms: []) == .finished(recovery: true))
}

@Test func parkourRuntimeRequestsDropWhenOccupiedWindowDisappears() {
  let foot = WorldPoint(x: 150, y: 200)
  let platform = ParkourPlatform(source: .window(2, 2), minX: 100, maxX: 300, y: 200)
  let plan = ParkourPlan(
    steps: [.sprint(from: foot, to: .init(x: 300, y: 200))], estimatedSeconds: 12)
  var director = ParkourDirector()
  let started = director.begin(
    plan: plan, capabilities: ["zoom.in", "move.sprint", "zoom.out"],
    now: 0, trigger: .quickAction, play: 0.5, energy: 0.8)
  #expect(started)
  director.landed(on: platform)
  var runtime = ParkourRuntime(director: director, plan: plan, groundY: 100, requestedAt: 0)
  let area = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800)
  #expect(
    runtime.worldChanged(foot: foot, platforms: [], bodyLength: 100, ground: area)
      == .emergency("platform disappeared"))
  #expect(runtime.emergencyTarget(foot: foot, bounds: area) == .init(x: 150, y: 100))
}
