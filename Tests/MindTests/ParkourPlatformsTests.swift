import Core
import Foundation
import PetPackKit
import Testing

@testable import Mind

@Test func platformEdgesRespectOcclusionHeadroomAndReservedFolders() {
  let area = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 700)
  let rear = WorldWindow(
    ownerPID: 1, number: 1, bounds: .init(minX: 0, minY: 0, maxX: 1000, maxY: 200))
  let front = WorldWindow(
    ownerPID: 2, number: 2, bounds: .init(minX: 400, minY: 180, maxX: 500, maxY: 350))
  let folder = WorldFolder(id: "folder", bounds: .init(minX: 100, minY: 50, maxX: 150, maxY: 100))
  let snapshot = WorldSnapshot(
    available: area, frontWindow: front, folders: [folder],
    foldersAuthorized: true, windows: [front, rear])
  let result = ParkourPlatforms.candidates(
    snapshot: snapshot, bodyLength: 100, sittingHeight: 100,
    occupiedFolders: ["folder"])
  #expect(result.filter { $0.source == .window(1, 1) }.map(\.length) == [400, 500])
  #expect(!result.contains { $0.source == .folder("folder") })
  #expect(!result.contains { $0.source == .window(2, 2) })
}
@Test func movingAndRemovedWindowRepositionsOrDrops() {
  let original = ParkourPlatform(source: .window(1, 2), minX: 100, maxX: 600, y: 300)
  let moved = ParkourPlatform(source: .window(1, 2), minX: 200, maxX: 700, y: 350)
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800)
  let foot = WorldPoint(x: 300, y: 300)
  let update = ParkourPlatforms.updateOccupancy(
    current: original, foot: foot, candidates: [moved], bodyLength: 100, ground: bounds)
  #expect(!update.mustDrop && update.foot == .init(x: 400, y: 350))
  let removed = ParkourPlatforms.updateOccupancy(
    current: original, foot: foot, candidates: [], bodyLength: 100, ground: bounds)
  #expect(removed.mustDrop && removed.foot == foot)
}

@Test func plannerUsesNonForegroundPlatformAndGroundFallback() throws {
  let area = WorldRect(minX: 0, minY: 0, maxX: 2000, maxY: 1000)
  let foreground = ParkourPlatform(
    source: .window(1, 1), minX: 300, maxX: 900, y: 250, isFrontWindow: true)
  let other = ParkourPlatform(source: .window(2, 2), minX: 1000, maxX: 1600, y: 250)
  let start = WorldPoint(x: 900, y: 100)
  let first = try #require(
    ParkourPlanner.plan(
      from: start, area: area, bodyLength: 100,
      sittingHeight: 100, platforms: [foreground, other], heldExclusions: [], canJump: true,
      canSkid: true))
  #expect((4...8).contains(first.steps.count))
  #expect((10...30).contains(first.estimatedSeconds))
  #expect(first.platforms.contains(.window(2, 2)))
  #expect(!first.platforms.contains(.window(1, 1)))
  let second = try #require(
    ParkourPlanner.plan(
      from: .init(x: 1200, y: 100), area: area,
      bodyLength: 100, sittingHeight: 100, platforms: [foreground, other], heldExclusions: [],
      canJump: true, canSkid: true))
  #expect(!second.platforms.isEmpty)
  let ground = try #require(
    ParkourPlanner.plan(
      from: start, area: area, bodyLength: 100,
      sittingHeight: 100, platforms: [], heldExclusions: [], canJump: false, canSkid: true))
  #expect(ground.platforms.isEmpty)
}
@Test func jumpArcHasCorrectEndpointsAndDoesNotExceedMaximumRise() {
  let arc = ParkourArc(from: .init(x: 0, y: 100), to: .init(x: 300, y: 200), maxRise: 250)
  #expect(arc.point(at: 0) == .init(x: 0, y: 100))
  #expect(arc.point(at: 1) == .init(x: 300, y: 200))
  #expect((0...100).map { arc.point(at: Double($0) / 100).y }.max()! <= 350)
}

@Test func quickParkourRunsTwiceAndClosingWindowRequestsDrop() throws {
  let area = WorldRect(minX: 0, minY: 0, maxX: 2000, maxY: 1000)
  let platform = ParkourPlatform(source: .window(2, 2), minX: 1000, maxX: 1600, y: 250)
  let plan = try #require(
    ParkourPlanner.plan(
      from: .init(x: 900, y: 100), area: area, bodyLength: 100,
      sittingHeight: 100, platforms: [platform], heldExclusions: [], canJump: true, canSkid: true))
  var director = ParkourDirector()
  let caps: Set<String> = ["zoom.in", "move.sprint", "move.skid", "move.jump", "zoom.out"]
  for now in [0.0, 1.0] {
    let started = director.begin(
      plan: plan, capabilities: caps, now: now, trigger: .quickAction, play: 0, energy: 0)
    #expect(started)
    while director.next() != nil { director.acknowledge(success: true) }
    #expect(director.status == .finished)
  }
  #expect(director.logs.filter { $0.contains("platforms=") && $0.contains("window") }.count == 2)
  let started = director.begin(
    plan: plan, capabilities: caps, now: 2, trigger: .quickAction, play: 0, energy: 0)
  #expect(started)
  director.landed(on: platform)
  let shifted = ParkourPlatform(source: platform.source, minX: 1100, maxX: 1700, y: 300)
  let follow = director.windowChanged(
    foot: .init(x: 1200, y: 250), platforms: [shifted],
    bodyLength: 100, ground: area, groundY: 100)
  #expect(follow == .followPlatform(.init(x: 1300, y: 300)))
  let drop = director.windowChanged(
    foot: .init(x: 1300, y: 300), platforms: [], bodyLength: 100,
    ground: area, groundY: 100)
  #expect(drop == .emergencyDrop(.init(x: 1300, y: 100)))
  director.dropped()
  #expect(director.status == .finished)
}

@Test func parkourCommandsReachSchedulerAndEmergencyRecoveryBlocksNewScripts() throws {
  let area = WorldRect(minX: 0, minY: 0, maxX: 2000, maxY: 1000)
  let platform = ParkourPlatform(source: .window(2, 2), minX: 1000, maxX: 1600, y: 250)
  let plan = try #require(
    ParkourPlanner.plan(
      from: .init(x: 900, y: 100), area: area, bodyLength: 100, sittingHeight: 100,
      platforms: [platform], heldExclusions: [], canJump: true, canSkid: true))
  let actor = MindActor(
    id: "a", capabilities: ["zoom.in", "move.sprint", "move.skid", "move.jump", "zoom.out"],
    foot: .init(x: 900, y: 100), bodyLength: 100)
  let engine = ScriptEngine(library: .init(scripts: [], issues: []), bounds: area, automatic: false)
  #expect(!engine.requestParkour(actor: actor, plan: plan, trigger: .automatic, at: 0))
  #expect(engine.requestParkour(actor: actor, plan: plan, trigger: .quickAction, at: 0))
  var commands: [MindAction] = []
  for tick in 0..<40 {
    for command in engine.tick(at: Double(tick), actors: [actor]) {
      commands.append(command.action)
      engine.deliver([.init(token: command.token, success: true)])
    }
  }
  #expect(commands.first == .play(capability: "zoom.in", count: 1, duration: nil, until: nil))
  #expect(
    commands.contains {
      if case .goWithGait(_, "parkourJump") = $0 { return true }
      return false
    })
  #expect(
    commands.contains {
      if case .goWithGait(_, "sprint") = $0 { return true }
      return false
    })
  #expect(commands.last == .play(capability: "zoom.out", count: 1, duration: nil, until: nil))
  engine.beginParkourRecovery(actor: "a", at: 50)
  #expect(!engine.canRequestObject(actor: "a"))
  #expect(engine.tick(at: 51, actors: [actor]).isEmpty)
  engine.endParkourRecovery(actor: "a", at: 52)
  #expect(engine.canRequestObject(actor: "a"))
}

@Test func parkourScheduleUsesEndTimeAndRetriesEveryThirtySeconds() throws {
  let path = URL(fileURLWithPath: "Resources/personality-examples/xiashu.personality.json")
  var personality = try JSONDecoder().decode([String: PackJSON].self, from: Data(contentsOf: path))
  guard case .object(var zoomies) = personality["zoomies"] else {
    Issue.record("missing zoomies")
    return
  }
  zoomies["intervalMin"] = .array([.number(1), .number(1)])
  personality["zoomies"] = .object(zoomies)
  let config = try #require(ParkourScheduleConfig(personality: personality))
  var needs = NeedsState(parameters: try NeedsParameters.fromPersonality(personality))
  needs.play = 0.0
  needs.energy = 0.4
  var actor = MindActor(
    id: "a", capabilities: [], foot: .init(x: 0, y: 0), bodyLength: 100, needs: needs)
  var schedule = ParkourSchedule(seed: 42)
  let initial = schedule.due(actor: actor, now: 0, config: config)
  #expect(!initial)
  actor.state = "sleep"
  let asleep = schedule.due(actor: actor, now: 60, config: config)
  #expect(!asleep)
  actor.state = "idle"
  let early = schedule.due(actor: actor, now: 89, config: config)
  let retry = schedule.due(actor: actor, now: 90, config: config)
  #expect(!early && retry)
  schedule.started(actor: "a")
  let running = schedule.due(actor: actor, now: 500, config: config)
  #expect(!running)
  schedule.finished(actor: "a", at: 500, config: config)
  let beforeEndInterval = schedule.due(actor: actor, now: 559, config: config)
  let afterEndInterval = schedule.due(actor: actor, now: 560, config: config)
  #expect(!beforeEndInterval && afterEndInterval)
  // A manual ⚡ run resets the timer from its end in exactly the same way.
  schedule.started(actor: "a")
  schedule.finished(actor: "a", at: 600, config: config)
  actor.needs?.energy = 0.39
  let tired = schedule.due(actor: actor, now: 660, config: config)
  actor.needs?.energy = 0.4
  let tooSoon = schedule.due(actor: actor, now: 689, config: config)
  let energyRetry = schedule.due(actor: actor, now: 690, config: config)
  #expect(!tired && !tooSoon && energyRetry)
}

@Test func parkourDefersForHoldingEatingOrJointWithoutCheckingPlay() throws {
  var personality = try JSONDecoder().decode(
    [String: PackJSON].self,
    from: Data(
      contentsOf: URL(fileURLWithPath: "Resources/personality-examples/xiashu.personality.json")))
  guard case .object(var zoomies) = personality["zoomies"] else {
    Issue.record("missing zoomies")
    return
  }
  zoomies["intervalMin"] = .array([.number(1), .number(1)])
  personality["zoomies"] = .object(zoomies)
  let config = try #require(ParkourScheduleConfig(personality: personality))
  var needs = NeedsState(parameters: try NeedsParameters.fromPersonality(personality))
  needs.play = 0
  needs.energy = 0.4
  var actor = MindActor(
    id: "a", capabilities: [], foot: .init(x: 0, y: 0), bodyLength: 100, needs: needs)
  var schedule = ParkourSchedule(seed: 3)
  _ = schedule.due(actor: actor, now: 0, config: config)
  for (index, blocked) in ["held", "eating", "joint"].enumerated() {
    actor.stateFlags = [blocked]
    let t = 60.0 + Double(index) * 30
    let due = schedule.due(actor: actor, now: t, config: config)
    #expect(!due)
  }
  actor.stateFlags = []
  let canStart = schedule.due(actor: actor, now: 150, config: config)
  #expect(canStart)
}
