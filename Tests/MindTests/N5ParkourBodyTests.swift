import Body
import Core
import Foundation
import PetPackKit
import Testing

@testable import Mind

/// Real pack metadata, real Mind scheduler and real Body; only the Stage/OS
/// adapter is replaced. Opt-in because the compiled assets live outside git.
@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"] != nil))
func n5ParkourDrivesRealBodyAndCanFallAfterWindowRemoval() throws {
  let root = try #require(ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"])
  let path = URL(fileURLWithPath: root).appendingPathComponent("xiashu.character/character.json")
  let cat = try PackCodec.readCharacter(Data(contentsOf: path)).value
  let area = WorldRect(minX: 0, minY: 0, maxX: 2000, maxY: 1000)
  let platform = ParkourPlatform(source: .window(2, 2), minX: 1000, maxX: 1600, y: 250)
  let scale = 100 / cat.body.length
  let height = cat.body.sittingHeight * scale
  let caps = Set(cat.clips.flatMap(\.capabilities))
  let initial = WorldPoint(x: 900, y: 100)
  for attempt in 0..<3 {
    var initialMover = CharacterMover(
      character: cat, pose: "front", foot: initial,
      facing: .right, displayScale: scale, bounds: area)
    try initialMover.play("idle")
    let plan = try #require(
      ParkourPlanner.plan(
        from: initial, area: area, bodyLength: 100, sittingHeight: height,
        platforms: [platform], heldExclusions: [], canJump: true, canSkid: true,
        estimate: { candidate in
          try? initialMover.estimateParkour(
            candidate.instructions(startFacing: .right, canSkid: true))
        }))
    #expect(plan.platforms.contains(platform.source))
    var director = ParkourDirector()
    let started = director.begin(
      plan: plan, capabilities: caps, now: 0,
      trigger: .quickAction, play: 0, energy: 0)
    #expect(started)
    var mover = initialMover
    #expect(!mover.isMoving)
    #expect(plan.estimatedSeconds <= 30)
    let engine = ScriptEngine(
      library: .init(scripts: [], issues: []), bounds: area, automatic: false)
    var actor = MindActor(id: cat.id, capabilities: caps, foot: initial, bodyLength: 100)
    #expect(engine.requestParkour(actor: actor, plan: plan, trigger: .quickAction, at: 0))
    var current: MindCommand?
    var seen = false
    var playedClip: String?
    var landOnWindow = false
    var fell = false
    var complete = false
    var actualSeconds = 0.0
    var startedZoom = false
    var finishedZoom = false
    var forbidden: [String] = []
    var turnFrames = 0
    for frame in 0..<12000 {
      let now = Double(frame) / 24
      actor.foot = mover.foot
      if current == nil { current = engine.tick(at: now, actors: [actor]).first }
      if let command = current {
        if !seen {
          switch command.action {
          case .play(let capability, _, _, _):
            let clip = try #require(
              cat.clips.first(where: { $0.capabilities.contains(capability) }))
            try mover.play(clip.id)
            playedClip = clip.id
          case .goWithGait(let target, "parkourJump"):
            try mover.jump(to: target, maxRise: 2.5 * height, duration: 0.5)
          case .goWithGait(let target, "sprint"):
            try mover.move(
              to: target, gait: "sprint", speedBodiesPerSecond: 3.5, maxSlope: tan(35 * .pi / 180))
          default: Issue.record("unexpected parkour action \(command.action)")
          }
          seen = true
        }
        let displayed = try mover.tick()
        if displayed?.current.clip == "zoom_start" { startedZoom = true }
        if displayed?.current.clip == "zoom_end" { finishedZoom = true }
        if startedZoom && !finishedZoom, let id = displayed?.current.clip,
          ["sit_down", "stand_up"].contains(id)
        {
          forbidden.append(id)
        }
        if mover.turnProgress != nil { turnFrames += 1 }
        let finished: Bool
        switch command.action {
        case .play:
          if mover.scheduler.activeClip == playedClip { playedClip = nil }
          finished =
            playedClip == nil
            && mover.scheduler.activeClip
              != {
                if case .play(let cap, _, _, _) = command.action {
                  return cat.clips.first(where: { $0.capabilities.contains(cap) })?.id
                }
                return nil
              }()
        case .goWithGait: finished = !mover.isMoving
        default: finished = true
        }
        if finished {
          if case .goWithGait(let point, "parkourJump") = command.action, point.y == platform.y {
            landOnWindow = true
            if attempt == 2 {
              director.landed(on: platform)
              let command = director.windowChanged(
                foot: mover.foot, platforms: [],
                bodyLength: 100, ground: area, groundY: initial.y)
              guard case .emergencyDrop(let destination) = command else {
                Issue.record("removing occupied window did not request a fall")
                break
              }
              engine.beginParkourRecovery(actor: cat.id, at: now)
              try mover.fall(
                to: destination, maxRise: 2.5 * height, duration: 0.6)
              while mover.isMoving { _ = try mover.tick() }
              engine.endParkourRecovery(actor: cat.id, at: now + 1)
              fell = abs(mover.foot.y - initial.y) < 0.001
              break
            }
          }
          engine.deliver([.init(token: command.token, success: true)])
          current = nil
          playedClip = nil
          seen = false
        }
      } else {
        _ = try mover.tick()
        if engine.history.contains(where: {
          $0.script == "__parkour_" + cat.id && $0.event == "complete"
        }) {
          complete = true
          actualSeconds = now
          break
        }
      }
    }
    print(
      "N5_PARKOUR_BODY attempt=\(attempt) route=\(plan.platforms) landed=\(landOnWindow) complete=\(complete) fall=\(fell)"
    )
    #expect(landOnWindow)
    #expect(forbidden.isEmpty)
    if attempt < 2 {
      #expect(complete)
      #expect(turnFrames >= 4)
      #expect(actualSeconds <= 30)
      #expect(abs(actualSeconds - plan.estimatedSeconds) <= plan.estimatedSeconds * 0.2)
      print(
        "N5_TIMING estimate=\(plan.estimatedSeconds) actual=\(actualSeconds) fadeFrames=\(turnFrames)"
      )
    } else {
      #expect(fell)
    }
  }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"] != nil))
func parkourSideTurnWithoutSkidIsFourFramesAndNeverUsesRestTransition() throws {
  let root = try #require(ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"])
  let url = URL(fileURLWithPath: root).appendingPathComponent("xiashu.character/character.json")
  let cat = try PackCodec.readCharacter(Data(contentsOf: url)).value
  let area = WorldRect(minX: 0, minY: 0, maxX: 1400, maxY: 800)
  var mover = CharacterMover(
    character: cat, pose: "side", foot: .init(x: 1100, y: 200),
    facing: .right, displayScale: 100 / cat.body.length, bounds: area)
  try mover.move(to: .init(x: 300, y: 200), gait: "sprint", speedBodiesPerSecond: 3.5)
  var frames = 0
  var fades = 0
  var clips: Set<String> = []
  while mover.isMoving && frames < 1000 {
    if let displayed = try mover.tick() { clips.insert(displayed.current.clip) }
    if mover.turnProgress != nil { fades += 1 }
    frames += 1
  }
  #expect(!mover.isMoving)
  #expect(mover.facing == .left)
  #expect(fades == 4)
  #expect(clips.contains("zoom_run"))
  #expect(!clips.contains("sit_down"))
  #expect(!clips.contains("stand_up"))
  #expect(mover.scheduler.pose == "side")
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"] != nil))
func parkourAlreadyAtSideSkipsZoomInAndHasBodyBasedEstimate() throws {
  let root = try #require(ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"])
  let url = URL(fileURLWithPath: root).appendingPathComponent("xiashu.character/character.json")
  let cat = try PackCodec.readCharacter(Data(contentsOf: url)).value
  let scale = 188.6738 / cat.body.length
  let area = WorldRect(minX: 140, minY: 100, maxX: 1742, maxY: 800)
  let point = WorldPoint(x: 1100, y: 584)
  let mover = CharacterMover(
    character: cat, pose: "side", foot: point, facing: .right,
    displayScale: scale, bounds: area)
  let caps = Set(cat.clips.flatMap(\.capabilities))
  let plan = try #require(
    ParkourPlanner.plan(
      from: point, area: area, bodyLength: cat.body.length * scale,
      sittingHeight: cat.body.sittingHeight * scale, platforms: [], heldExclusions: [],
      canJump: true, canSkid: true,
      estimate: { candidate in
        try? mover.estimateParkour(
          candidate.instructions(startFacing: .right, canSkid: true))
      }))
  let instructions = plan.instructions(startFacing: .right, canSkid: true)
  #expect(instructions.first == .play("zoom.in"))
  #expect(mover.parkourIntroAlreadySatisfied)
  #expect(instructions.dropFirst().first == .play("move.skid"))
  #expect(plan.steps.count >= 4 && plan.estimatedSeconds <= 30)
  #expect(mover.scheduler.pose == "side")  // estimation is pure
  let engine = ScriptEngine(library: .init(scripts: [], issues: []), bounds: area, automatic: false)
  let actor = MindActor(
    id: cat.id, capabilities: caps, foot: point, bodyLength: cat.body.length * scale)
  #expect(
    engine.requestParkour(actor: actor, plan: plan, trigger: .quickAction, at: 0))
  var command: MindCommand?
  for frame in 0..<30 where command == nil {
    command = engine.tick(at: Double(frame) / 24, actors: [actor]).first
  }
  guard case .play(let capability, _, _, _) = try #require(command).action else {
    Issue.record("expected parkour intro command")
    return
  }
  #expect(capability == "zoom.in")
  print("N5_SIDE_ESTIMATE seconds=\(plan.estimatedSeconds) instructions=\(instructions)")
}
