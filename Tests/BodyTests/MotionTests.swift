import Core
import Foundation
import PetPackKit
import Testing

@testable import Body

private func fixture() throws -> CharacterPackage {
  let data = """
    {"format":"mycats.character/1","id":"cat","name":"cat","tags":[],"canvas":{"width":640,"height":640},"poses":[{"name":"front","purpose":"rest","image":"p","foot":{"x":0,"y":0},"collision":{"kind":"polygon","points":[]}},{"name":"side","purpose":"move","image":"p","foot":{"x":0,"y":0},"collision":{"kind":"polygon","points":[]}},{"name":"sleep","purpose":"sleep","image":"p","foot":{"x":0,"y":0},"collision":{"kind":"polygon","points":[]}}],"masks":[],"body":{"length":100,"sittingHeight":100},"personality":{},"clips":[
     {"id":"idle","type":"loop","fromPose":"front","toPose":"front","capabilities":[],"segments":[{"name":"loop","file":"idle.mov","frames":3}],"transitions":[],"interruptible":true},
     {"id":"sleep","type":"loop","fromPose":"sleep","toPose":"sleep","capabilities":[],"segments":[{"name":"loop","file":"sleep.mov","frames":3}],"transitions":[],"interruptible":true},
     {"id":"wake_up","type":"once","fromPose":"sleep","toPose":"front","capabilities":["pose.change"],"segments":[{"name":"once","file":"wake.mov","frames":2}],"transitions":[],"interruptible":false},
     {"id":"stand_up","type":"once","fromPose":"front","toPose":"side","capabilities":["pose.change"],"segments":[{"name":"once","file":"stand.mov","frames":2}],"transitions":[],"interruptible":false},
     {"id":"sit_down","type":"once","fromPose":"side","toPose":"front","capabilities":["pose.change"],"segments":[{"name":"once","file":"sit.mov","frames":2}],"transitions":[],"interruptible":false},
     {"id":"walk","type":"gait","fromPose":"side","toPose":"side","capabilities":[],"segments":[{"name":"intro","file":"i.mov","frames":2},{"name":"loop","file":"l.mov","frames":3},{"name":"outro","file":"o.mov","frames":2}],"transitions":[{"from":"loop","to":"loop","crossfadeFrames":2}],"interruptible":false,"gaitSpeed":0.5}
    ]}
    """.data(using: .utf8)!
  return try JSONDecoder().decode(CharacterPackage.self, from: data)
}
@Test func shortestPosePathWakesAndStandsBeforeWalking() throws {
  #expect(
    try ActionGraph(character: fixture()).path(from: "sleep", toClip: "walk") == [
      "wake_up", "stand_up", "walk",
    ])
}
@Test func interruptibleIdleMaySwitchImmediately() throws {
  var player = PlaybackScheduler(character: try fixture(), pose: "front")
  try player.request("idle")
  #expect(try player.tick()?.current.clip == "idle")
  try player.request("stand_up")
  #expect(try player.tick()?.current.clip == "stand_up")
}
@Test func gaitFinishesLoopAndOutroBeforeSwitching() throws {
  var player = PlaybackScheduler(character: try fixture(), pose: "side")
  try player.request("walk")
  #expect(try player.tick()?.current.segment == "intro")
  try player.request("idle")
  var frames: [String] = []
  for _ in 0..<7 {
    if let f = try player.tick() { frames.append(f.current.clip + ":" + f.current.segment) }
  }
  #expect(
    frames == [
      "walk:intro", "walk:loop", "walk:loop", "walk:loop", "walk:outro", "walk:outro",
      "sit_down:once",
    ])
}
@Test func routeLegsStayInBoundsAndMeetSlope() throws {
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 600)
  let a = WorldPoint(x: 500, y: 100)
  let b = WorldPoint(x: 500, y: 300)
  let path = try #require(WalkRoute.plan(from: a, to: b, within: bounds))
  #expect(path.count == 2)
  var current = a
  for next in path {
    #expect(bounds.contains(next))
    #expect(abs(next.y - current.y) <= abs(next.x - current.x) * 0.5)
    current = next
  }
  #expect(current == b)
  #expect(WalkRoute.plan(from: a, to: WorldPoint(x: 2000, y: 3), within: bounds) == nil)
}
@Test func gaitSpeedHasZeroEndpointsAndStationaryClips() {
  #expect(WalkSpeed.factor(segment: "intro", frame: 0, count: 5) == 0)
  #expect(WalkSpeed.factor(segment: "intro", frame: 4, count: 5) == 1)
  #expect(WalkSpeed.factor(segment: "outro", frame: 0, count: 5) == 1)
  #expect(WalkSpeed.factor(segment: "outro", frame: 4, count: 5) == 0)
  #expect(
    WalkSpeed.step(bodyLength: 200, gaitSpeed: 0.5, segment: "once", frame: 0, count: 10) == 0)
}
@Test func turningIsAllowedOnlyAtRestAndOneClockDrivesBoth() throws {
  #expect(TurnRule.canTurn(purpose: "rest"))
  #expect(!TurnRule.canTurn(purpose: "move"))
  #expect(!TurnRule.canTurn(purpose: "sleep"))
  let c = try fixture()
  var a = PlaybackScheduler(character: c, pose: "front")
  var b = PlaybackScheduler(character: c, pose: "front")
  var clock = SharedFrameClock()
  try a.request("idle")
  try b.request("idle")
  for _ in 0..<9 {
    _ = clock.advance()
    #expect(try a.tick()?.current.frame == b.tick()?.current.frame)
  }
  #expect(clock.tick == 9)
}

@Test func moverTurnsAtSideAndMovesOnlyOnGaitFrames() throws {
  let c = try fixture()
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 600)
  var mover = CharacterMover(
    character: c, pose: "front", foot: WorldPoint(x: 500, y: 100), facing: .right, displayScale: 1,
    bounds: bounds)
  try mover.play("idle")
  _ = try mover.tick()
  try mover.move(to: WorldPoint(x: 500, y: 150))
  var turns = 0
  var steps = 0
  for _ in 0..<1000 {
    let before = mover.foot
    let oldFacing = mover.facing
    let frame = try mover.tick()
    if mover.facing != oldFacing {
      turns += 1
      #expect(mover.scheduler.pose == "side")
    }
    if mover.foot != before {
      steps += 1
      #expect(frame?.current.clip == "walk")
    }
    if !mover.isMoving { break }
  }
  #expect(!mover.isMoving)
  #expect(turns == 1)
  #expect(steps > 0)
  #expect(abs(mover.foot.x - 500) < 1e-6 && abs(mover.foot.y - 150) < 1e-6)
}
@Test func gaitLoopCrossfadeUsesAuthoredFrames() throws {
  var p = PlaybackScheduler(character: try fixture(), pose: "side")
  try p.request("walk")
  for _ in 0..<5 { _ = try p.tick() }
  let first = try #require(try p.tick())
  let second = try #require(try p.tick())
  #expect(first.current.segment == "loop" && first.current.frame == 0)
  #expect(first.outgoing?.frame == 2 && first.opacity == 0.5)
  #expect(second.current.frame == 1 && second.opacity == 1)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_BODY_PACKAGE"] != nil))
func optionalRealCharacterDemoWalkCompletes() throws {
  let root = URL(
    fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MYCATS_BODY_PACKAGE"]))
  let c = try PackCodec.readCharacter(
    Data(contentsOf: root.appendingPathComponent("character.json"))
  ).value
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1900, maxY: 1000)
  let origin = WorldPoint(x: 700, y: 300)
  let dest = WorldPoint(x: 700, y: 550)
  var mover = CharacterMover(
    character: c, pose: "front", foot: origin, facing: .right,
    displayScale: 160 / c.body.sittingHeight, bounds: bounds)
  try mover.play("idle")
  _ = try mover.tick()
  try mover.move(to: dest)
  var turns = 0
  var steps = 0
  var ticks = 0
  var loopStarts = 0
  while mover.isMoving && ticks < 5000 {
    let old = mover.foot
    let direction = mover.facing
    let frame = try mover.tick()
    ticks += 1
    if mover.facing != direction {
      turns += 1
      #expect(mover.scheduler.pose == "side")
    }
    if frame?.current.clip == "walk" && frame?.current.segment == "loop"
      && frame?.current.frame == 0
    {
      loopStarts += 1
    }
    if old != mover.foot {
      steps += 1
      #expect(frame?.current.clip == "walk")
    }
    #expect(bounds.contains(mover.foot))
  }
  #expect(!mover.isMoving)
  #expect(turns == 1)
  #expect(steps > 0)
  #expect(loopStarts >= 4)
  #expect(abs(mover.foot.x - dest.x) < 0.0001 && abs(mover.foot.y - dest.y) < 0.0001)
  print(
    "REAL MOVER \(c.id): ticks=\(ticks), turns=\(turns), movingFrames=\(steps), loopStarts=\(loopStarts), completed=\(!mover.isMoving)"
  )
}

@MainActor private final class RecordingStage: StageSurface {
  var received: [[CharacterPresentation]] = []
  func present(_ characters: [CharacterPresentation]) throws { received.append(characters) }
  func handle(_ event: StageEvent) {}
}
@Test @MainActor func bodyPublishesBothRolesThroughCoreStageProtocol() throws {
  let stage = RecordingStage()
  let publisher = FramePublisher(stage: stage)
  let frame = FrameReference(clip: "idle", segment: "loop", frame: 1, maskFrame: 1)
  let a = CharacterPresentation(id: "a", foot: WorldPoint(x: 1, y: 2), facing: .right, frame: frame)
  let b = CharacterPresentation(id: "b", foot: WorldPoint(x: 3, y: 4), facing: .left, frame: frame)
  try publisher.publish([a, b])
  #expect(stage.received == [[a, b]])
}

@Test func turnHoldsRestFrameForFourTicksBeforeWalking() throws {
  let c = try fixture()
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 600)
  var mover = CharacterMover(
    character: c, pose: "front", foot: WorldPoint(x: 500, y: 100), facing: .right, displayScale: 1,
    bounds: bounds)
  try mover.play("idle")
  let idle = try #require(try mover.tick())
  try mover.move(to: WorldPoint(x: 400, y: 100))
  for _ in 0..<4 {
    let frame = try #require(try mover.tick())
    #expect(mover.facing == .left)
    #expect(mover.scheduler.pose == "front")
    #expect(frame == idle)
    #expect(mover.foot == WorldPoint(x: 500, y: 100))
  }
  #expect(try mover.tick()?.current.clip == "stand_up")
}

@Test func legacyLoopInterruptsImmediatelyUsingEightFrameFade() throws {
  var p = PlaybackScheduler(character: try fixture(), pose: "front")
  try p.request("idle")
  _ = try p.tick()
  try p.request("stand_up")
  let frame = try #require(try p.tick())
  #expect(frame.current.clip == "stand_up")
  #expect(frame.outgoing?.clip == "idle")
  #expect(frame.opacity == 0.125)
}
@Test func declaredExitFrameStartsFourFrameFadeWithinTwelveTicks() throws {
  var c = try fixture()
  let i = try #require(c.clips.firstIndex(where: { $0.id == "idle" }))
  let data = Data("[{\"start\":2,\"end\":3}]".utf8)
  c.clips[i].exitRanges = try JSONDecoder().decode([PackFrameRange].self, from: data)
  var p = PlaybackScheduler(character: c, pose: "front")
  try p.request("idle")
  _ = try p.tick()
  try p.request("stand_up")
  var seen: PlaybackScheduler.Frame?
  var ticks = 0
  while ticks < 13 {
    ticks += 1
    let frame = try p.tick()
    if frame?.current.clip == "stand_up" {
      seen = frame
      break
    }
  }
  #expect(ticks <= 12)
  #expect(seen?.outgoing?.frame == 2)
  #expect(seen?.opacity == 0.25)
}
@Test func noExitWithinTwelveFramesUsesImmediateEightFrameFade() throws {
  var c = try fixture()
  let i = try #require(c.clips.firstIndex(where: { $0.id == "idle" }))
  c.clips[i].exitRanges = []
  var p = PlaybackScheduler(character: c, pose: "front")
  try p.request("idle")
  _ = try p.tick()
  try p.request("stand_up")
  let frame = try #require(try p.tick())
  #expect(frame.current.clip == "stand_up")
  #expect(frame.opacity == 0.125)
}

@Test func exitAtTwelfthNextFrameStartsFadeWithoutExtraTick() throws {
  var c = try fixture()
  let i = try #require(c.clips.firstIndex(where: { $0.id == "idle" }))
  c.clips[i].segments[0].frames = 20
  c.clips[i].exitRanges = try JSONDecoder().decode(
    [PackFrameRange].self, from: Data("[{\"start\":12,\"end\":13}]".utf8))
  var p = PlaybackScheduler(character: c, pose: "front")
  try p.request("idle")
  _ = try p.tick()
  try p.request("stand_up")
  for tick in 1...12 {
    let frame = try #require(try p.tick())
    if tick < 12 {
      #expect(frame.current.clip == "idle")
    } else {
      #expect(frame.current.clip == "stand_up")
      #expect(frame.outgoing?.frame == 12)
      #expect(frame.opacity == 0.25)
    }
  }
}

@Test func lateClockTicksSkipRenderingWithoutSlowingTimeline() throws {
  var clock = SharedFrameClock()
  var scheduler = PlaybackScheduler(character: try fixture(), pose: "front")
  try scheduler.request("idle")
  let samples = [100.0, 100.01, 100.05, 100.20, 100.49, 100.90, 101.10, 102.0]
  var rendered: PlaybackScheduler.Frame?
  for time in samples {
    let count = clock.advance(at: time)
    for _ in 0..<count { rendered = try scheduler.tick() }
    let expected = Int(((time - 100) * 24).rounded(.down)) % 3
    #expect(rendered?.current.frame == expected)
  }
}

@Test func pauseDoesNotAdvanceGlobalTimeline() {
  var clock = SharedFrameClock()
  #expect(clock.advance(at: 100) == 1)
  #expect(clock.advance(at: 101) == 24)
  clock.shiftOrigin(by: 30)
  #expect(clock.advance(at: 131) == 0)
  #expect(clock.advance(at: 132) == 24)
}

@Test func irregularTimeAcrossIntroAndGaitLoopMatchesRealTimeline() throws {
  var clock = SharedFrameClock()
  var scheduler = PlaybackScheduler(character: try fixture(), pose: "side")
  try scheduler.request("walk")
  var rendered: PlaybackScheduler.Frame?
  for elapsed in [0.0, 0.04, 0.09, 0.17, 0.45, 1.03, 1.87, 3.22] {
    for _ in 0..<clock.advance(at: elapsed) { rendered = try scheduler.tick() }
    let frame = Int((elapsed * 24).rounded(.down))
    if frame < 2 {
      #expect(rendered?.current.segment == "intro")
      #expect(rendered?.current.frame == frame)
    } else {
      #expect(rendered?.current.segment == "loop")
      #expect(rendered?.current.frame == (frame - 2) % 3)
    }
  }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_STAGE_PACKAGE"] != nil))
func pairExitRestorationRejectsOutOfBounds() throws {
  let root = URL(
    fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MYCATS_STAGE_PACKAGE"]))
  let pkg = try PackCodec.readCharacter(
    Data(contentsOf: root.appendingPathComponent("character.json"))
  ).value
  var mover = CharacterMover(
    character: pkg, pose: "front", foot: WorldPoint(x: 100, y: 100), facing: .right,
    displayScale: 1, bounds: WorldRect(minX: 0, minY: 0, maxX: 500, maxY: 500))
  try mover.restoreFromPair(foot: WorldPoint(x: 150, y: 120), facing: .left)
  #expect(mover.foot == WorldPoint(x: 150, y: 120))
  #expect(mover.facing == .left)
  #expect(throws: (any Error).self) {
    try mover.restoreFromPair(foot: WorldPoint(x: -1, y: 0), facing: .right)
  }
  #expect(mover.foot == WorldPoint(x: 150, y: 120))
}

@Test func arrivalEstimateIncludesSleepTransitionsWalkingAndTurns() throws {
  let pkg = try fixture()
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 600)
  let mover = CharacterMover(
    character: pkg, pose: "sleep", foot: WorldPoint(x: 500, y: 100), facing: .right,
    displayScale: 1, bounds: bounds)
  let forward = try mover.estimateArrival(to: WorldPoint(x: 600, y: 100))
  let backward = try mover.estimateArrival(to: WorldPoint(x: 400, y: 100))
  #expect(forward.distancePoints == 100)
  #expect(forward.transitionSeconds > 0)
  #expect(forward.walkSeconds > 0)
  #expect(backward.turnSeconds == 4.0 / 24.0)
  let vertical = try mover.estimateArrival(to: WorldPoint(x: 500, y: 300))
  #expect(vertical.distancePoints > 200)
  #expect(vertical.turnSeconds >= 4.0 / 24.0)
  #expect(throws: (any Error).self) { try mover.estimateArrival(to: WorldPoint(x: 2000, y: 0)) }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_STAGE_PACKAGE"] != nil))
func realSleepingCatArrivalEstimateIncludesPoseGraphAndGait() throws {
  let root = URL(
    fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MYCATS_STAGE_PACKAGE"]))
  let pkg = try PackCodec.readCharacter(
    Data(contentsOf: root.appendingPathComponent("character.json"))
  ).value
  let scale = 160 / pkg.body.sittingHeight
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1800, maxY: 1000)
  let mover = CharacterMover(
    character: pkg, pose: "sleep", foot: WorldPoint(x: 700, y: 300), facing: .right,
    displayScale: scale, bounds: bounds)
  let estimate = try mover.estimateArrival(to: WorldPoint(x: 900, y: 300))
  let graph = try ActionGraph(character: pkg).path(from: "sleep", toClip: "walk")
  #expect(graph == ["wake_up", "stand_up", "walk"])
  #expect(estimate.transitionSeconds > 0)
  var executed = mover
  try executed.move(to: WorldPoint(x: 900, y: 300))
  var ticks = 0
  while executed.isMoving && ticks < 24 * 120 {
    _ = try executed.tick()
    ticks += 1
  }
  #expect(!executed.isMoving)
  #expect(abs(estimate.totalSeconds - Double(ticks) / 24) <= 1.0 / 24)
  print(
    "ARRIVAL role=\(pkg.id) path=\(graph) transitions=\(estimate.transitionSeconds) walk=\(estimate.walkSeconds) turn=\(estimate.turnSeconds) total=\(estimate.totalSeconds)"
  )
}

@Test func footBoundaryUsesVisibleMaskNotTransparentCanvas() throws {
  var alpha = [UInt8](repeating: 0, count: 64 * 64)
  alpha[20 * 64 + 12] = 255
  alpha[30 * 64 + 12] = 255
  let mask = AlphaMask(width: 64, height: 64, alpha: alpha)
  // Fixture foot is y=0. Last opaque mask row 30 ends at canvas y=310;
  // at half scale the lowest visible pixel extends 155 points below the foot.
  #expect(
    CharacterFootBounds.bottomPadding(character: try fixture(), masks: ["idle": [mask]], scale: 0.5)
      == 155)
}

@Test func chaseRetargetsWhileMovingAndReversesAtSide() throws {
  let c = try fixture()
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 600)
  var mover = CharacterMover(
    character: c, pose: "front", foot: WorldPoint(x: 500, y: 200), facing: .right, displayScale: 1,
    bounds: bounds)
  try mover.move(to: WorldPoint(x: 800, y: 200))
  for _ in 0..<100 {
    _ = try mover.tick()
    if mover.foot.x > 510 { break }
  }
  let before = mover.foot.x
  try mover.retarget(to: WorldPoint(x: 900, y: 200))
  for _ in 0..<12 { _ = try mover.tick() }
  #expect(mover.foot.x > before)
  try mover.retarget(to: WorldPoint(x: 200, y: 200))
  var turnedAtSide = false
  for _ in 0..<1000 {
    let old = mover.facing
    _ = try mover.tick()
    if mover.facing != old { turnedAtSide = mover.scheduler.pose == "side" }
    if !mover.isMoving { break }
  }
  #expect(turnedAtSide)
  #expect(!mover.isMoving)
  #expect(abs(mover.foot.x - 200) < 0.1)
}

@Test func visibleInsetsUseMasksAndIncludeBothMirrors() throws {
  var alpha = [UInt8](repeating: 0, count: 64 * 64)
  alpha[20 * 64 + 12] = 255
  alpha[30 * 64 + 22] = 255
  let mask = AlphaMask(width: 64, height: 64, alpha: alpha)
  let inset = CharacterFootBounds.visibleInsets(
    character: try fixture(), masks: ["idle": [mask]], scale: 0.5)
  #expect(inset.left == 115)
  #expect(inset.right == 115)
  #expect(inset.top == 0)
  #expect(inset.bottom == 155)
}

@Test func poseFootprintTracksSleepMaskAndMirrorRatherThanRestCollision() throws {
  var data = [UInt8](repeating: 0, count: 64 * 64)
  data[20 * 64 + 12] = 255
  data[30 * 64 + 22] = 255
  let mask = AlphaMask(width: 64, height: 64, alpha: data)
  let c = try fixture()
  let right = try #require(
    CharacterFootBounds.poseFootprint(
      character: c, masks: ["sleep": [mask]], purpose: .sleep, scale: 0.5, facing: .right))
  let left = try #require(
    CharacterFootBounds.poseFootprint(
      character: c, masks: ["sleep": [mask]], purpose: .sleep, scale: 0.5, facing: .left))
  #expect(right == WorldRect(minX: 60, minY: -155, maxX: 115, maxY: -100))
  #expect(left == WorldRect(minX: -115, minY: -155, maxX: -60, maxY: -100))
  #expect(
    CharacterFootBounds.poseFootprint(
      character: c, masks: ["sleep": [mask]], purpose: .rest, scale: 0.5, facing: .right) == nil)
}

@Test func displayGeometryUpdatesWithoutResettingPlayback() throws {
  var mover = CharacterMover(
    character: try fixture(), pose: "front", foot: WorldPoint(x: 900, y: 500), facing: .right,
    displayScale: 1, bounds: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 600))
  try mover.play("idle")
  _ = try mover.tick()
  try mover.updateGeometry(
    displayScale: 2, bounds: WorldRect(minX: 100, minY: 100, maxX: 800, maxY: 500))
  #expect(mover.foot == WorldPoint(x: 800, y: 500))
  #expect(mover.scheduler.activeClip == "idle")
  #expect(throws: (any Error).self) {
    try mover.updateGeometry(
      displayScale: 0, bounds: WorldRect(minX: 0, minY: 0, maxX: 10, maxY: 10))
  }
}

@Test func characterControllerAdvancesAndResizesWithoutRenderer() throws {
  let area = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 600)
  let origin = WorldPoint(x: 300, y: 200)
  let controller = try CharacterController(
    package: fixture(), masks: [:], bounds: area, origin: origin,
    destination: WorldPoint(x: 600, y: 200), demo: false, sittingHeight: 100)
  #expect(controller.scale == 1)
  #expect(try controller.advance()?.current.clip == "idle")
  try controller.updateSize(200, available: area)
  #expect(controller.scale == 2)
  #expect(controller.mover.foot == origin)
  #expect(try controller.advance()?.current.clip == "idle")
}

@Test func removedScreenClampsCatAndContinuesPlayback() throws {
  let character = try fixture()
  let original = WorldRect(minX: 0, minY: 0, maxX: 2000, maxY: 1000)
  var mover = CharacterMover(
    character: character, pose: "front",
    foot: WorldPoint(x: 1900, y: 900), facing: .right, displayScale: 1, bounds: original)
  try mover.play("idle")
  _ = try mover.tick()
  let replacement = WorldRect(minX: 0, minY: 0, maxX: 800, maxY: 600)
  try mover.updateGeometry(displayScale: 1, bounds: replacement)
  #expect(replacement.contains(mover.foot))
  #expect(try mover.tick() != nil)
}

@Test func requestedRunUsesRunClipAndGaitSpeed() throws {
  var c = try fixture()
  var run = try #require(c.clips.first { $0.id == "walk" })
  run.id = "run"
  run.capabilities = ["move.run"]
  run.gaitSpeed = 1
  c.clips.append(run)
  var mover = CharacterMover(
    character: c, pose: "front", foot: .init(x: 100, y: 100), facing: .right, displayScale: 1,
    bounds: .init(minX: 0, minY: 0, maxX: 1000, maxY: 600))
  try mover.move(to: .init(x: 400, y: 100), gait: "run")
  var movingFrames = 0
  for _ in 0..<1000 {
    let previous = mover.foot
    let frame = try mover.tick()
    if mover.foot != previous {
      movingFrames += 1
      #expect(frame?.current.clip == "run")
    }
    if !mover.isMoving { break }
  }
  #expect(movingFrames > 0)
  #expect(!mover.isMoving)
  #expect(abs(mover.foot.x - 400) < 0.001)
}

@Test func handlingSelectsPoseVariantAndLegacyFallback() throws {
  var character = try fixture()
  #expect(
    HandlingClipSelector.select(character: character, pose: "sleep", mode: .lift) == .staticLift)
  #expect(
    HandlingClipSelector.select(character: character, pose: "sleep", mode: .hold) == .unavailable)
  character.format = "meowyard.character/2"
  let clips = """
    [
      {"id":"pickup_sit","type":"once","fromPose":"front","toPose":"dangle","capabilities":["handle.lift.in"],"segments":[{"name":"once","file":"a.mov","frames":2}],"transitions":[],"interruptible":false},
      {"id":"pickup_sleep","type":"once","fromPose":"sleep","toPose":"dangle","capabilities":["handle.lift.in"],"segments":[{"name":"once","file":"b.mov","frames":2}],"transitions":[],"interruptible":false},
      {"id":"dangle","type":"loop","fromPose":"dangle","toPose":"dangle","capabilities":["handle.lift.loop"],"segments":[{"name":"loop","file":"c.mov","frames":2}],"transitions":[],"interruptible":true},
      {"id":"land","type":"once","fromPose":"dangle","toPose":"front","capabilities":["handle.lift.out"],"segments":[{"name":"once","file":"d.mov","frames":2}],"transitions":[],"interruptible":false}
    ]
    """
  character.clips += try JSONDecoder().decode([CharacterClip].self, from: Data(clips.utf8))
  #expect(
    HandlingClipSelector.select(character: character, pose: "sleep", mode: .lift)
      == .animated(intro: "pickup_sleep", loop: "dangle", outro: "land", fadeToRest: false))
  #expect(
    HandlingClipSelector.select(character: character, pose: "side", mode: .lift)
      == .animated(intro: "dangle", loop: "dangle", outro: "land", fadeToRest: true))
  #expect(
    HandlingClipSelector.select(character: character, pose: "front", mode: .hold) == .unavailable)
}

@Test func v2PlaybackRateSkipsFramesOnSharedClock() throws {
  var c = try fixture()
  c.format = "meowyard.character/2"
  let i = try #require(c.clips.firstIndex(where: { $0.id == "idle" }))
  c.clips[i].segments[0].frames = 6
  c.clips[i].playbackRate = 1.5
  var scheduler = PlaybackScheduler(character: c, pose: "front")
  try scheduler.request("idle")
  var frames: [Int] = []
  for _ in 0..<8 { if let frame = try scheduler.tick() { frames.append(frame.current.frame) } }
  #expect(frames == [0, 1, 3, 4, 0, 1, 3, 4])
}

@Test func legacyPlaybackWithoutRateRemainsOneFramePerTick() throws {
  var scheduler = PlaybackScheduler(character: try fixture(), pose: "front")
  try scheduler.request("idle")
  var frames: [Int] = []
  for _ in 0..<5 { if let frame = try scheduler.tick() { frames.append(frame.current.frame) } }
  #expect(frames == [0, 1, 2, 0, 1])
}

@Test func handlingEntryCompletesWithinSixTicks() throws {
  var c = try fixture()
  c.format = "meowyard.character/2"
  let i = try #require(c.clips.firstIndex(where: { $0.id == "stand_up" }))
  c.clips[i].segments[0].frames = 63
  c.clips[i].capabilities = ["handle.hold.in"]
  c.clips[i].playbackRate = 2
  var handling = PlaybackScheduler(character: c, pose: "front")
  try handling.requestHandlingTransition("stand_up")
  var handFrames: [Int] = []
  for _ in 0..<17 { if let frame = try handling.tick() { handFrames.append(frame.current.frame) } }
  #expect(handFrames.count == 6)
  #expect(handFrames.first == 0 && handFrames.last == 52)
  var ordinary = PlaybackScheduler(character: c, pose: "front")
  try ordinary.request("stand_up")
  var normalFrames: [Int] = []
  for _ in 0..<33 {
    if let frame = try ordinary.tick() { normalFrames.append(frame.current.frame) }
  }
  #expect(normalFrames.count == 32)
  #expect(normalFrames[1] == 2)
  #expect(throws: (any Error).self) { try handling.requestHandlingTransition("idle") }
}

@Test func handlingInterruptsGaitAndCrossfadesWithoutAdvancingRoute() throws {
  var c = try fixture()
  c.format = "meowyard.character/2"
  let i = try #require(c.clips.firstIndex(where: { $0.id == "stand_up" }))
  var lift = c.clips[i]
  lift.id = "lift_variant"
  lift.capabilities = ["handle.lift.in"]
  lift.segments[0].frames = 24
  c.clips.append(lift)
  var mover = CharacterMover(
    character: c, pose: "front", foot: .init(x: 100, y: 100), facing: .right,
    displayScale: 1, bounds: .init(minX: 0, minY: 0, maxX: 500, maxY: 500))
  try mover.move(to: .init(x: 400, y: 100))
  for _ in 0..<5 { _ = try mover.tick() }
  let before = mover.foot
  #expect(mover.isMoving)
  try mover.interruptForHandling("lift_variant")
  #expect(!mover.isMoving)
  let output = try mover.tick()
  let frame = try #require(output)
  #expect(frame.current.clip == "lift_variant")
  #expect(frame.outgoing != nil)
  #expect(mover.foot == before)
  try mover.setHandlingFoot(.init(x: 900, y: -30))
  #expect(mover.foot == .init(x: 500, y: 0))
}

@Test func legacyLiftFallbackFreezesFirstRestFrameUntilReleased() throws {
  let c = try fixture()
  var scheduler = PlaybackScheduler(character: c, pose: "side")
  try scheduler.freezeRestForHandling()
  var frames: [Int] = []
  for _ in 0..<5 { if let frame = try scheduler.tick() { frames.append(frame.current.frame) } }
  #expect(frames == [0, 0, 0, 0, 0])
  scheduler.unfreezeHandling()
  let _ = try scheduler.tick()
  let next = try scheduler.tick()
  #expect(next?.current.frame == 1)
}

@Test func parkourSlopeAndPerGaitSpeedOverrideRemainLocalToMove() throws {
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 600)
  let a = WorldPoint(x: 100, y: 100)
  let b = WorldPoint(x: 200, y: 160)
  #expect(WalkRoute.plan(from: a, to: b, within: bounds)?.count == 2)
  #expect(WalkRoute.plan(from: a, to: b, within: bounds, maxSlope: tan(35 * .pi / 180)) == [b])
  let c = try fixture()
  func travelled(_ speed: Double) throws -> Double {
    var mover = CharacterMover(
      character: c, pose: "front", foot: a, facing: .right, displayScale: 1, bounds: bounds)
    try mover.move(to: .init(x: 900, y: 100), speedBodiesPerSecond: speed)
    for _ in 0..<15 { _ = try mover.tick() }
    return mover.foot.x - a.x
  }
  #expect(try travelled(3.5) > travelled(0.3) * 5)
}

@Test func bodyJumpPlaysTakeoffAirAndLandingAlongSharedArc() throws {
  var character = try fixture()
  let pose = """
    {"name":"leap","purpose":"air","image":"p","foot":{"x":0,"y":0},"collision":{"kind":"polygon","points":[]}}
    """
  character.poses.append(try JSONDecoder().decode(CharacterPose.self, from: Data(pose.utf8)))
  for raw in [
    """
    {"id":"up","type":"once","fromPose":"side","toPose":"leap","capabilities":["move.jump"],"segments":[{"name":"once","file":"u.mov","frames":3}],"transitions":[],"interruptible":false}
    """,
    """
    {"id":"air","type":"loop","fromPose":"leap","toPose":"leap","capabilities":["move.jump"],"segments":[{"name":"loop","file":"a.mov","frames":3}],"transitions":[],"interruptible":true}
    """,
    """
    {"id":"land","type":"once","fromPose":"leap","toPose":"side","capabilities":["move.jump"],"segments":[{"name":"once","file":"l.mov","frames":3}],"transitions":[],"interruptible":false}
    """,
  ] {
    character.clips.append(try JSONDecoder().decode(CharacterClip.self, from: Data(raw.utf8)))
  }
  var mover = CharacterMover(
    character: character, pose: "side", foot: .init(x: 100, y: 100),
    facing: .right, displayScale: 1, bounds: .init(minX: 0, minY: 0, maxX: 1000, maxY: 800))
  try mover.jump(to: .init(x: 300, y: 200), maxRise: 250, duration: 1)
  var clips = Set<String>()
  var maxY = 0.0
  for _ in 0..<100 {
    if let frame = try mover.tick() { clips.insert(frame.current.clip) }
    maxY = max(maxY, mover.foot.y)
    if !mover.isMoving { break }
  }
  #expect(clips.isSuperset(of: ["up", "air", "land"]))
  #expect(maxY > 200 && maxY <= 350)
  #expect(mover.foot == .init(x: 300, y: 200) && !mover.isMoving)
  try mover.fall(to: .init(x: 300, y: 100), maxRise: 250, duration: 1)
  clips = []
  for _ in 0..<100 {
    if let frame = try mover.tick() { clips.insert(frame.current.clip) }
    #expect(mover.foot.y <= 200)
    if !mover.isMoving { break }
  }
  #expect(clips.contains("air") && clips.contains("land") && !clips.contains("up"))
  #expect(mover.foot == .init(x: 300, y: 100) && !mover.isMoving)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"] != nil))
func realShortSlopeArrivalEstimateIncludesBothGaitsAndTurns() throws {
  let root = try #require(ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"])
  let url = URL(fileURLWithPath: root).appendingPathComponent("xiaodongxi.character/character.json")
  let pkg = try PackCodec.readCharacter(Data(contentsOf: url)).value
  let bounds = WorldRect(minX: 100, minY: 72, maxX: 1800, maxY: 978)
  let from = WorldPoint(x: 1455.652310563283, y: 258)
  let target = WorldPoint(x: 1452.8667958063506, y: 259.5563902142511)
  var mover = CharacterMover(
    character: pkg, pose: "front", foot: from, facing: .right,
    displayScale: 160 / pkg.body.sittingHeight, bounds: bounds)
  let route = try #require(WalkRoute.plan(from: from, to: target, within: bounds))
  #expect(route.count == 2)
  let estimate = try mover.estimateArrival(to: target)
  #expect(mover.foot == from && !mover.isMoving)
  try mover.move(to: target)
  var ticks = 0
  var lastClip = ""
  var intros = 0
  while mover.isMoving && ticks < 24 * 120 {
    let frame = try mover.tick()
    if frame?.current.clip == "walk" && frame?.current.segment == "intro" && lastClip != "intro" {
      intros += 1
    }
    lastClip = frame?.current.segment ?? ""
    ticks += 1
  }
  #expect(!mover.isMoving)
  #expect(intros == 1)
  #expect(estimate.totalSeconds > 0)
  #expect(abs(estimate.totalSeconds - Double(ticks) / 24) <= 1.0 / 24)
  print(
    "SOCIAL_SHORT_SLOPE estimate=\(estimate.totalSeconds) actual=\(Double(ticks) / 24) route=\(route)"
  )
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"] != nil))
func realV2NormalPoseGraphUsesOnlyPoseChangeEdges() throws {
  let root = URL(
    fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"]))
  for id in ["xiashu", "xiaodongxi"] {
    let url = root.appendingPathComponent("\(id).character/character.json")
    let pkg = try PackCodec.readCharacter(Data(contentsOf: url)).value
    let graph = ActionGraph(character: pkg)
    for from in ["front", "side", "sleep"] {
      for target in ["idle", "walk", "sleep"] {
        let path = try graph.path(from: from, toClip: target)
        for edge in path.dropLast() {
          let clip = try #require(pkg.clips.first(where: { $0.id == edge }))
          #expect(
            clip.capabilities.contains("pose.change"), "\(id): \(from) -> \(target) used \(edge)")
        }
      }
    }
    if id == "xiaodongxi" {
      #expect(try graph.path(from: "sleep", toClip: "walk") == ["wake_up", "stand_up", "walk"])
      #expect(try graph.path(from: "sleep", toClip: "startle_sleep") == ["startle_sleep"])
    }
  }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"] != nil))
func realStalkGaitFinishesAtCrouchBeforeAmbush() throws {
  let root = try #require(ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"])
  let package = try PackCodec.readCharacter(
    Data(
      contentsOf: URL(fileURLWithPath: root).appendingPathComponent(
        "xiashu.character/character.json"))
  ).value
  let area = WorldRect(minX: 0, minY: 0, maxX: 1600, maxY: 900)
  var mover = CharacterMover(
    character: package, pose: "crouch", foot: .init(x: 900, y: 400),
    facing: .left, displayScale: 1, bounds: area)
  try mover.move(to: .init(x: 750, y: 400), gait: "stalk", speedBodiesPerSecond: 0.3)
  var ticks = 0
  while mover.isMoving && ticks < 24 * 60 {
    _ = try mover.tick()
    ticks += 1
  }
  #expect(!mover.isMoving)
  #expect(mover.scheduler.pose == "crouch")
  #expect(abs(mover.foot.x - 750) < 1)
  try mover.play("ambush")
  for _ in 0..<240 { _ = try mover.tick() }
  #expect(mover.scheduler.pose == "side")
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"] != nil))
func cursorStalkFromFrontTraversesSteepRouteAndStrikesWithoutNoPath() throws {
  let root = try #require(ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"])
  let package = try PackCodec.readCharacter(Data(contentsOf: URL(fileURLWithPath: root)
    .appendingPathComponent("xiashu.character/character.json"))).value
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1600, maxY: 900)
  var mover = CharacterMover(character: package, pose: "front", foot: .init(x: 1000, y: 300),
    facing: .right, displayScale: 1, bounds: bounds)
  try mover.face(.left)
  for _ in 0..<20 { if !mover.isMoving { break }; _ = try mover.tick() }
  #expect(mover.facing == .left && mover.scheduler.pose == "front")
  try mover.play("stalk_in")
  for _ in 0..<240 { _ = try mover.tick() }
  #expect(mover.scheduler.pose == "crouch")
  try mover.move(to: .init(x: 800, y: 600), gait: "stalk", speedBodiesPerSecond: 0.3)
  for _ in 0..<24 * 120 {
    if !mover.isMoving { break }
    _ = try mover.tick()
  }
  #expect(!mover.isMoving)
  try mover.play("ambush")
  for _ in 0..<240 { _ = try mover.tick() }
  #expect(mover.scheduler.pose == "side")
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"] != nil))
func realStalkScanCoversFirstLegAndWaypointReversals() throws {
  let root = try #require(ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"])
  let package = try PackCodec.readCharacter(Data(contentsOf: URL(fileURLWithPath: root)
    .appendingPathComponent("xiashu.character/character.json"))).value
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1600, maxY: 900)
  let origin = WorldPoint(x: 800, y: 400)
  let targets: [WorldPoint] = [
    .init(x: 500, y: 400), .init(x: 1100, y: 400),
    .init(x: 650, y: 600), .init(x: 950, y: 600),
    .init(x: 650, y: 200), .init(x: 950, y: 200),
    .init(x: 800, y: 200), .init(x: 800, y: 600),
  ]
  var scenarios = 0, firstReversals = 0, waypointReversals = 0
  for initial in [Facing.left, .right] {
    for target in targets {
      var mover = CharacterMover(character: package, pose: "front", foot: origin,
        facing: initial, displayScale: 1, bounds: bounds)
      let desired: Facing = target.x < origin.x ? .left : .right
      try mover.face(desired)
      for _ in 0..<20 { if !mover.isMoving { break }; _ = try mover.tick() }
      #expect(mover.facing == desired && mover.scheduler.pose == "front")
      try mover.play("stalk_in")
      for _ in 0..<240 { _ = try mover.tick() }
      #expect(mover.scheduler.pose == "crouch")
      let route = try #require(WalkRoute.plan(from: origin, to: target, within: bounds))
      let first = try #require(route.first)
      let firstDirection: Facing = first.x < origin.x ? .left : .right
      if firstDirection != desired { firstReversals += 1 }
      if route.count > 1 { waypointReversals += 1 }
      try mover.move(to: target, gait: "stalk", speedBodiesPerSecond: 0.3)
      var turnCount = 0
      for _ in 0..<24 * 120 {
        if !mover.isMoving { break }
        let old = mover.facing
        let frame = try mover.tick()
        if old != mover.facing { turnCount += 1; #expect(mover.scheduler.pose == "crouch") }
        #expect(frame?.current.clip != "sit_down" && frame?.current.clip != "stand_up")
      }
      #expect(!mover.isMoving, "target=\(target) initial=\(initial)")
      #expect(hypot(mover.foot.x - target.x, mover.foot.y - target.y) < 0.01)
      if firstDirection != desired { #expect(turnCount > 0) }
      try mover.face(desired)
      for _ in 0..<20 { if !mover.isMoving { break }; _ = try mover.tick() }
      #expect(mover.facing == desired && mover.scheduler.pose == "crouch")
      try mover.play("ambush")
      for _ in 0..<240 { _ = try mover.tick() }
      #expect(mover.scheduler.pose == "side")
      scenarios += 1
    }
  }
  print("STALK_ROUTE_SCAN scenarios=\(scenarios) firstReversals=\(firstReversals) waypointReversals=\(waypointReversals)")
  #expect(firstReversals > 0 && waypointReversals > 0)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"] != nil))
func realStalkRetargetFinishesCurrentLoopBeforeReversingAtCrouch() throws {
  let root = try #require(ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"])
  let package = try PackCodec.readCharacter(Data(contentsOf: URL(fileURLWithPath: root)
    .appendingPathComponent("xiashu.character/character.json"))).value
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1600, maxY: 900)
  var mover = CharacterMover(character: package, pose: "crouch", foot: .init(x: 800, y: 400),
    facing: .right, displayScale: 1, bounds: bounds)
  try mover.move(to: .init(x: 1200, y: 400), gait: "stalk", speedBodiesPerSecond: 0.3)
  var reachedLoop = false
  for _ in 0..<500 {
    let frame = try mover.tick()
    if frame?.current.clip == "stalk" && frame?.current.segment == "loop" { reachedLoop = true; break }
  }
  #expect(reachedLoop)
  try mover.retarget(to: .init(x: 500, y: 400))
  for _ in 0..<24 * 120 { if !mover.isMoving { break }; _ = try mover.tick() }
  #expect(!mover.isMoving && mover.scheduler.pose == "crouch" && mover.facing == .left)
  #expect(abs(mover.foot.x - 500) < 0.01)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"] != nil))
func realStalkingArrivalEstimateAndCancellationUseAuthoredExit() throws {
  let root = try #require(ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"])
  let package = try PackCodec.readCharacter(Data(contentsOf: URL(fileURLWithPath: root)
    .appendingPathComponent("xiashu.character/character.json"))).value
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1600, maxY: 900)
  var mover = CharacterMover(character: package, pose: "crouch", foot: .init(x: 800, y: 400),
    facing: .right, displayScale: 1, bounds: bounds)
  try mover.move(to: .init(x: 1200, y: 400), gait: "stalk", speedBodiesPerSecond: 0.3)
  for _ in 0..<500 {
    let frame = try mover.tick()
    if frame?.current.clip == "stalk" && frame?.current.segment == "loop" { break }
  }
  let destination = WorldPoint(x: 300, y: 400)
  let estimate = try mover.estimateArrival(to: destination)
  #expect(estimate.totalSeconds > 0)
  try mover.stop()
  var sawExit = false
  for _ in 0..<24 * 120 {
    if !mover.isMoving { break }
    if try mover.tick()?.current.clip == "ambush" { sawExit = true }
  }
  #expect(sawExit && !mover.isMoving && mover.scheduler.pose == "front")
  try mover.move(to: destination)
  for _ in 0..<24 * 120 { if !mover.isMoving { break }; _ = try mover.tick() }
  #expect(!mover.isMoving && abs(mover.foot.x - destination.x) < 0.01)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"] != nil))
func realV2MovesConnectDirectlyToSidePoseActions() throws {
  let root = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"]))
  for id in ["xiashu", "xiaodongxi"] {
    let pkg = try PackCodec.readCharacter(
      Data(contentsOf: root.appendingPathComponent("\(id).character/character.json"))).value
    for action in ["eat_start", "pounce", "bat", "sniff"] {
      var mover = CharacterMover(character: pkg, pose: "front", foot: .init(x: 200, y: 200),
        facing: .right, displayScale: 160 / pkg.body.sittingHeight,
        bounds: .init(minX: 0, minY: 0, maxX: 1500, maxY: 900))
      try mover.move(to: .init(x: 800, y: 200))
      var clips: [String] = []
      for _ in 0..<(24 * 60) {
        if let f = try mover.tick(), clips.last != f.current.clip { clips.append(f.current.clip) }
        if !mover.isMoving { break }
      }
      #expect(!mover.isMoving)
      try mover.play(action)
      for _ in 0..<(24 * 20) {
        if let f = try mover.tick(), clips.last != f.current.clip { clips.append(f.current.clip) }
        if clips.contains(action) { break }
      }
      #expect(clips == ["stand_up", "walk", action], "\(id) \(action): \(clips)")
    }
  }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"] != nil))
func realV2LongMoveDoesNotFreezeBetweenGaitFrames() throws {
  let root = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"]))
  let pkg = try PackCodec.readCharacter(
    Data(contentsOf: root.appendingPathComponent("xiashu.character/character.json"))).value
  let target = WorldPoint(x: 450, y: 308)
  var mover = CharacterMover(character: pkg, pose: "front", foot: .init(x: 1722, y: 866),
    facing: .left, displayScale: 160 / pkg.body.sittingHeight,
    bounds: .init(minX: 0, minY: 0, maxX: 1900, maxY: 900))
  try mover.move(to: target)
  var began = false
  var freezes = 0
  for _ in 0..<(24 * 90) {
    let previous = mover.foot
    let f = try mover.tick()
    let moved = hypot(mover.foot.x - previous.x, mover.foot.y - previous.y) > 0.000001
    if moved { began = true }
    if began && mover.isMoving && !moved && mover.turnProgress == nil
      && hypot(mover.foot.x - target.x, mover.foot.y - target.y) > 1 {
      freezes += 1
      print("LONG_MOVE_FREEZE pose=\(mover.scheduler.pose) clip=\(f?.current.clip ?? "none") segment=\(f?.current.segment ?? "none") frame=\(f?.current.frame ?? -1)")
    }
    if !mover.isMoving { break }
  }
  #expect(freezes == 0)
  #expect(!mover.isMoving)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"] != nil))
func realV2InterruptedMoveCanStartNextMoveOrStalkWithoutSitting() throws {
  let root = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"]))
  let pkg = try PackCodec.readCharacter(
    Data(contentsOf: root.appendingPathComponent("xiashu.character/character.json"))).value
  for nextIsStalk in [false, true] {
    var mover = CharacterMover(character: pkg, pose: "front", foot: .init(x: 800, y: 300),
      facing: .left, displayScale: 160 / pkg.body.sittingHeight,
      bounds: .init(minX: 0, minY: 0, maxX: 1900, maxY: 900))
    try mover.move(to: .init(x: 300, y: 300))
    for _ in 0..<(24 * 30) {
      _ = try mover.tick()
      if mover.isGaitLoopBoundary { break }
    }
    #expect(mover.isGaitLoopBoundary)
    try mover.stopAtGaitPose()
    var clips: [String] = []
    for _ in 0..<(24 * 30) {
      if let f = try mover.tick(), clips.last != f.current.clip { clips.append(f.current.clip) }
      if !mover.isMoving { break }
    }
    #expect(!mover.isMoving && mover.scheduler.pose == "side")
    if nextIsStalk { try mover.play("stalk_in") }
    else { try mover.move(to: .init(x: 1400, y: 300)) }
    for _ in 0..<(24 * 90) {
      if let f = try mover.tick(), clips.last != f.current.clip { clips.append(f.current.clip) }
      if nextIsStalk ? clips.contains("stalk_in") : !mover.isMoving { break }
    }
    #expect(!clips.contains("sit_down") && !clips.contains("stand_up"), "\(clips)")
    if nextIsStalk { #expect(clips.contains("stalk_in")) }
    else { #expect(!mover.isMoving && abs(mover.foot.x - 1400) < 0.1) }
  }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"] != nil))
func realRunningReversalSkidsAndTurnsWithoutSitting() throws {
  let root = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"]))
  let pkg = try PackCodec.readCharacter(
    Data(contentsOf: root.appendingPathComponent("xiashu.character/character.json"))).value
  var mover = CharacterMover(character: pkg, pose: "side", foot: .init(x: 700, y: 200),
    facing: .right, displayScale: 160 / pkg.body.sittingHeight,
    bounds: .init(minX: 0, minY: 0, maxX: 1900, maxY: 900))
  try mover.move(to: .init(x: 1500, y: 200), gait: "run")
  for _ in 0..<(24 * 30) {
    _ = try mover.tick()
    if mover.isGaitLoopBoundary { break }
  }
  #expect(mover.isGaitLoopBoundary)
  try mover.retarget(to: .init(x: 200, y: 200))
  var clips: [String] = []
  var faded = 0
  for _ in 0..<(24 * 90) {
    if let frame = try mover.tick(), clips.last != frame.current.clip { clips.append(frame.current.clip) }
    if mover.turnProgress != nil { faded += 1 }
    if !mover.isMoving { break }
  }
  #expect(!mover.isMoving)
  #expect(clips.contains("skid"))
  #expect(!clips.contains("sit_down") && !clips.contains("stand_up"))
  #expect(faded == 4)
  #expect(abs(mover.foot.x - 200) < 0.1)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"] != nil))
func realV2SeatedStrikesSitOnlyAfterArrival() throws {
  let root = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"]))
  for id in ["xiashu", "xiaodongxi"] {
    let pkg = try PackCodec.readCharacter(
      Data(contentsOf: root.appendingPathComponent("\(id).character/character.json"))).value
    for action in ["swat", "jump_catch"] {
      var mover = CharacterMover(character: pkg, pose: "front", foot: .init(x: 200, y: 200),
        facing: .right, displayScale: 160 / pkg.body.sittingHeight,
        bounds: .init(minX: 0, minY: 0, maxX: 1500, maxY: 900))
      try mover.move(to: .init(x: 800, y: 200))
      var clips: [String] = []
      for _ in 0..<(24 * 60) {
        if let f = try mover.tick(), clips.last != f.current.clip { clips.append(f.current.clip) }
        if !mover.isMoving { break }
      }
      #expect(!mover.isMoving)
      try mover.play(action)
      for _ in 0..<(24 * 20) {
        if let f = try mover.tick(), clips.last != f.current.clip { clips.append(f.current.clip) }
        if clips.contains(action) { break }
      }
      #expect(clips == ["stand_up", "walk", "sit_down", action], "\(id) \(action): \(clips)")
    }
  }
}

@Test func retargetBehindWhileStandUpIsPlayingDoesNotInterruptNonGait() throws {
  let c = try fixture()
  var mover = CharacterMover(character: c, pose: "front", foot: .init(x: 500, y: 200),
    facing: .right, displayScale: 1, bounds: .init(minX: 0, minY: 0, maxX: 1000, maxY: 600))
  try mover.move(to: .init(x: 800, y: 200))
  for _ in 0..<20 {
    _ = try mover.tick()
    if mover.scheduler.activeClip == "stand_up" { break }
  }
  #expect(mover.scheduler.activeClip == "stand_up")
  try mover.retarget(to: .init(x: 200, y: 200))
  for _ in 0..<1000 {
    _ = try mover.tick()
    if !mover.isMoving { break }
  }
  #expect(!mover.isMoving)
  #expect(mover.facing == .left)
  #expect(abs(mover.foot.x - 200) < 0.1)
}
