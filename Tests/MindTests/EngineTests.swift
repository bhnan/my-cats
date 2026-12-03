import Core
import Foundation
import Testing

@testable import Mind

private func library() throws -> ScriptLibrary {
  try ScriptLibrary.load(
    directory: URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
      .appendingPathComponent("Resources/scripts"))
}
private func actors() -> [MindActor] {
  [
    MindActor(
      id: "cat",
      capabilities: ["idle", "selfcare", "sleep", "react.tap", "react.pet", "move.walk"],
      foot: WorldPoint(x: 500, y: 400), bodyLength: 60)
  ]
}
private func simulate(_ level: ActivityLevel, seconds: Double = 1800, seed: UInt64 = 42) throws
  -> ScriptEngine
{
  let e = ScriptEngine(
    library: try library(), activity: level,
    bounds: WorldRect(minX: 0, minY: 0, maxX: 1500, maxY: 900), seed: seed)
  var pending: [(time: Double, token: Int)] = []
  for tick in 0...Int(seconds * 2) {
    let now = Double(tick) / 2
    let due = pending.filter { $0.time <= now }
    pending.removeAll { $0.time <= now }
    e.deliver(due.map { MindFeedback(token: $0.token, success: true) })
    for cmd in e.tick(at: now, actors: actors()) {
      let delay: Double
      switch cmd.action {
      case .go, .goWithGait: delay = 8
      case .pose: delay = 3
      case .play(_, _, let duration, _): delay = duration ?? 5
      case .effect, .face, .cancel, .cancelPreservingPose, .chase, .strike: delay = 0.5
      case .consume(_, let duration): delay = duration
      }
      pending.append((now + delay, cmd.token))
    }
    #expect(e.reservations.count <= 1)
  }
  return e
}
@Test func thirtyMinuteSimulationCoversActivities() throws {
  let e = try simulate(.low)
  let firstTen = Set(e.history.filter { $0.event == "start" && $0.time <= 600 }.map(\.script))
  #expect(Set(["idle", "groom", "sleep"]).isSubset(of: firstTen))
  #expect(!firstTen.contains("nearby"))
  for level in [ActivityLevel.low, .medium, .high] {
    let result = try simulate(level)
    let t = result.history.filter { $0.event == "start" && $0.script == "relocate" }.map(\.time)
    print("SIM \(level) relocations=\(t)")
    #expect(!t.isEmpty)
    for (a, b) in zip(t, t.dropFirst()) { #expect(level.relocationRange.contains(b - a)) }
  }
}
@Test func reactionPreemptsAndRunsCleanup() throws {
  let e = ScriptEngine(
    library: try library(), bounds: WorldRect(minX: 0, minY: 0, maxX: 1500, maxY: 900), seed: 42)
  let a = actors()
  _ = e.tick(at: 0, actors: a)
  let old = try #require(e.reservations["cat"])
  e.react(.tap("cat"), at: 0.1, actors: a)
  let cancelling = e.tick(at: 0.5, actors: a)
  #expect(cancelling.contains { $0.action == .cancel })
  #expect(e.history.contains { $0.script == old && $0.event.contains("preempted") })
  e.deliver(
    cancelling.filter { $0.action != .cancel }.map { MindFeedback(token: $0.token, success: true) })
  _ = e.tick(at: 1, actors: a)
  _ = e.tick(at: 1.5, actors: a)
  #expect(e.history.contains { $0.script == "tap" && $0.event == "start" })
}
@Test func timedOutStepRunsOnCancel() throws {
  let s = ScriptDefinition(
    id: "timeout", kind: .autonomous, cast: ["cat": ScriptCast()], score: ScriptScore(weight: 1),
    steps: [ScriptStep(kind: .play, value: "idle", timeoutSec: 1)],
    onCancel: [ScriptStep(kind: .effect, value: "hearts")])
  let e = ScriptEngine(
    library: ScriptLibrary(scripts: [s], issues: []),
    bounds: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 1000))
  _ = e.tick(at: 0, actors: actors())
  _ = e.tick(at: 2, actors: actors())
  let cmds = e.tick(at: 2.5, actors: actors())
  #expect(e.history.contains { $0.event.contains("timeout") })
  #expect(cmds.contains { $0.action == .effect("hearts") })
}

@Test func sleepingPetDoesNotWakeOrIssuePoseOrPlay() throws {
  let e = ScriptEngine(
    library: try library(), bounds: WorldRect(minX: 0, minY: 0, maxX: 1500, maxY: 900),
    automatic: false)
  var sleeping = actors()
  sleeping[0].state = "sleep"
  e.react(.petStart("cat"), at: 0, actors: sleeping)
  let commands = e.tick(at: 0, actors: sleeping)
  #expect(commands.count == 1)
  #expect(commands[0].action == .effect("hearts"))
  e.deliver(commands.map { MindFeedback(token: $0.token, success: true) })
  _ = e.tick(at: 0.1, actors: sleeping)
  e.react(.petEnd("cat"), at: 1.1, actors: sleeping)
  let end = e.tick(at: 1.1, actors: sleeping)
  #expect(end.isEmpty)
  #expect(e.reservations.isEmpty)
}
@Test func unsupportedStepsAreWarnedAndExcludedFromMatching() throws {
  let s = ScriptDefinition(
    id: "bad", kind: .autonomous, cast: ["cat": ScriptCast()], score: ScriptScore(weight: 1),
    steps: [ScriptStep(kind: .chase, value: "toy")])
  let e = ScriptEngine(
    library: ScriptLibrary(scripts: [s], issues: []),
    bounds: WorldRect(minX: 0, minY: 0, maxX: 500, maxY: 500))
  #expect(e.tick(at: 0, actors: actors()).isEmpty)
  #expect(e.scripts.isEmpty)
}

@Test func legacyRandomWanderDoesNotParticipateInN3() {
  let near = ScriptDefinition(
    id: "legacy-near", kind: .autonomous, cast: ["cat": .init()], score: .init(weight: 1),
    steps: [.init(kind: .goto, value: "nearby")])
  let engine = ScriptEngine(
    library: .init(scripts: [near], issues: []),
    bounds: .init(minX: 0, minY: 0, maxX: 1000, maxY: 800))
  #expect(engine.scripts.isEmpty)
  #expect(engine.tick(at: 0, actors: actors()).isEmpty)
}
@Test func parallelRepeatAndSingleActorSyncExecute() throws {
  let effect = ScriptStep(kind: .effect, value: "hearts")
  let script = ScriptDefinition(
    id: "compound", kind: .autonomous, cast: ["cat": ScriptCast()], score: ScriptScore(weight: 1),
    steps: [
      ScriptStep(
        kind: .parallel, steps: [effect, ScriptStep(kind: .wait, value: "timer", durationSec: 1)]),
      ScriptStep(kind: .sync, actors: ["cat"]),
      ScriptStep(kind: .repeat, steps: [effect], count: 2),
    ])
  let e = ScriptEngine(
    library: ScriptLibrary(scripts: [script], issues: []),
    bounds: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 1000))
  var effectCount = 0
  for i in 0..<20 {
    let commands = e.tick(at: Double(i) / 2, actors: actors())
    effectCount += commands.filter { $0.action == .effect("hearts") }.count
    e.deliver(commands.map { MindFeedback(token: $0.token, success: true) })
    if e.history.contains(where: { $0.script == "compound" && $0.event == "complete" }) { break }
  }
  #expect(effectCount == 3)
  #expect(e.history.contains { $0.script == "compound" && $0.event == "complete" })
}

@Test func firstTenMinutesCoverActivitiesAcrossDifferentSeeds() throws {
  for seed: UInt64 in 1...30 {
    let e = try simulate(.low, seconds: 600, seed: seed)
    let types = Set(e.history.filter { $0.event == "start" }.map(\.script))
    #expect(
      Set(["idle", "groom", "sleep"]).isSubset(of: types), "seed \(seed): \(types)")
  }
}

@Test func allConditionsAndCastNeedsMustMatchTogether() {
  let script = ScriptDefinition(
    id: "sitting-only", kind: .autonomous,
    cast: ["cat": ScriptCast(needs: ["idle"], tags: ["cat"])],
    when: ScriptConditions(all: ["idle", "sitting"]), score: ScriptScore(weight: 1),
    steps: [ScriptStep(kind: .effect, value: "hearts")])
  let library = ScriptLibrary(scripts: [script], issues: [])
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 1000)
  let valid = MindActor(
    id: "a", tags: ["cat"], capabilities: ["idle"], state: "idle", stateFlags: ["sitting"],
    foot: WorldPoint(x: 100, y: 100), bodyLength: 20)
  let e = ScriptEngine(library: library, bounds: bounds)
  #expect(e.tick(at: 0, actors: [valid]).count == 1)
  var wrong = valid
  wrong.stateFlags = []
  let f = ScriptEngine(library: library, bounds: bounds)
  #expect(f.tick(at: 0, actors: [wrong]).isEmpty)
}

@Test func actorSpecificStateIsRequiredForSingleActorScript() {
  let script = ScriptDefinition(
    id: "state", kind: .autonomous, cast: ["cat": ScriptCast()],
    when: ScriptConditions(actors: ["cat": ["sleep"]]), score: ScriptScore(weight: 1),
    steps: [ScriptStep(kind: .wait, value: "timer", durationSec: 1)])
  let engine = ScriptEngine(
    library: ScriptLibrary(scripts: [script], issues: []),
    bounds: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 1000))
  var snapshot = actors()
  _ = engine.tick(at: 0, actors: snapshot)
  #expect(engine.reservations.isEmpty)
  snapshot[0].state = "sleep"
  _ = engine.tick(at: 0.5, actors: snapshot)
  #expect(engine.reservations["cat"] == "state")
}

@Test func landingPenalizesForegroundWindowOverlap() {
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800)
  let window = WorldRect(minX: 300, minY: 200, maxX: 600, maxY: 500)
  let footprint = WorldRect(minX: -50, minY: 0, maxX: 50, maxY: 100)
  let clear = LandingPicker.score(
    WorldPoint(x: 250, y: 300), bounds: bounds, bodyLength: 100, others: [], frontWindow: window,
    footprint: footprint)
  let covered = LandingPicker.score(
    WorldPoint(x: 400, y: 300), bounds: bounds, bodyLength: 100, others: [], frontWindow: window,
    footprint: footprint)
  #expect(covered < clear)
}

@Test func folderGeometryAndExclusiveReservations() {
  let folder = WorldFolder(id: "one", bounds: WorldRect(minX: 100, minY: 200, maxX: 164, maxY: 264))
  let body = WorldRect(minX: -30, minY: 0, maxX: 40, maxY: 100)
  #expect(
    FolderGeometry.foot(folder: folder.bounds, place: .top, footprint: body)
      == WorldPoint(x: 132, y: 264))
  #expect(
    FolderGeometry.foot(folder: folder.bounds, place: .left, footprint: body)
      == WorldPoint(x: 60, y: 200))
  #expect(
    FolderGeometry.foot(folder: folder.bounds, place: .right, footprint: body)
      == WorldPoint(x: 194, y: 200))
  var r = FolderReservations()
  let a = FolderClaim(
    actor: "a", folder: folder, place: .top, script: "perch", foot: WorldPoint(x: 132, y: 264))
  let b = FolderClaim(
    actor: "b", folder: folder, place: .top, script: "nap", foot: WorldPoint(x: 132, y: 264))
  let c = FolderClaim(
    actor: "b", folder: folder, place: .left, script: "beside", foot: WorldPoint(x: 60, y: 200))
  let first = r.reserve(a)
  let same = r.reserve(b)
  let different = r.reserve(c)
  #expect(first)
  #expect(!same)
  #expect(different)
  let snap = WorldSnapshot(
    available: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800), frontWindow: nil, folders: [],
    foldersAuthorized: true)
  let invalid = r.reconcile(snap)
  #expect(invalid.count == 2)
  #expect(r.claims.isEmpty)
}

@Test func invalidatedFolderCancelsObjectAndRunsCleanup() throws {
  let script = ScriptDefinition(
    id: "folder_perch", kind: .object, cast: ["cat": ScriptCast()], score: ScriptScore(weight: 1),
    steps: [ScriptStep(kind: .goto, value: "object")],
    onCancel: [ScriptStep(kind: .pose, value: "rest")])
  let engine = ScriptEngine(
    library: ScriptLibrary(scripts: [script], issues: []),
    bounds: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800), automatic: false)
  let actor = MindActor(
    id: "cat", capabilities: [], foot: WorldPoint(x: 50, y: 100), bodyLength: 100)
  let target = WorldPoint(x: 300, y: 300)
  #expect(
    engine.requestObject(scriptID: "folder_perch", actor: actor, point: target, facing: nil, at: 0))
  let commands = engine.tick(at: 0, actors: [actor])
  #expect(commands.first?.action == .go(target))
  engine.cancelObject(actor: "cat", scriptID: "folder_perch", at: 1, reason: "removed")
  let cleanup = engine.tick(at: 1, actors: [actor])
  #expect(cleanup.contains { $0.action == .cancel })
  #expect(cleanup.contains { $0.action == .pose("rest") })
}

@Test func folderDirectorFindsAllThreeActivitiesOverThirtyMinutes() {
  let ids = ["folder_perch", "folder_beside", "folder_nap"]
  let scripts = ids.map {
    ScriptDefinition(
      id: $0, kind: .object, cast: ["cat": ScriptCast()],
      score: ScriptScore(weight: 1, cooldownMin: 2),
      steps: [ScriptStep(kind: .wait, value: "timer", durationSec: 1)])
  }
  let actor = MindActor(
    id: "cat", capabilities: [], foot: WorldPoint(x: 200, y: 200), bodyLength: 100,
    footprint: WorldRect(minX: -40, minY: 0, maxX: 40, maxY: 100))
  let screen = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800)
  let folder = WorldFolder(id: "f", bounds: WorldRect(minX: 400, minY: 200, maxX: 464, maxY: 264))
  let snapshot = WorldSnapshot(
    available: screen, frontWindow: nil, folders: [folder], foldersAuthorized: true)
  var director = FolderDirector(interval: 90, seed: 42)
  var reservations = FolderReservations()
  var seen: Set<String> = []
  for tick in 1...20 {
    let now = Double(tick * 90)
    if let claim = director.select(
      now: now, scripts: scripts, actors: [actor], eligible: ["cat"], snapshot: snapshot,
      reservations: reservations)
    {
      let reserved = reservations.reserve(claim)
      #expect(reserved)
      director.committed(claim, at: now)
      seen.insert(claim.script)
      _ = reservations.release(actor: "cat")
    }
  }
  #expect(seen == Set(ids))
}

@Test func rangedWaitUsesOneStableRandomDuration() {
  let script = ScriptDefinition(
    id: "wait", kind: .autonomous, cast: ["cat": ScriptCast()], score: ScriptScore(weight: 1),
    steps: [
      ScriptStep(kind: .wait, value: "timer", timeoutSec: 40, durationMin: 20, durationMax: 35)
    ])
  let e = ScriptEngine(
    library: ScriptLibrary(scripts: [script], issues: []),
    bounds: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 1000), seed: 42)
  _ = e.tick(at: 0, actors: actors())
  for second in 1..<20 {
    _ = e.tick(at: Double(second), actors: actors())
    #expect(!e.history.contains { $0.event == "complete" })
  }
  for second in 20...35 {
    _ = e.tick(at: Double(second), actors: actors())
    if e.history.contains(where: { $0.event == "complete" }) { break }
  }
  #expect(e.history.contains { $0.event == "complete" && $0.time >= 20 && $0.time <= 35 })
}

@Test func folderPlacementUsesPoseAndFacingSpecificMaskFootprint() throws {
  let folder = WorldFolder(id: "f", bounds: WorldRect(minX: 300, minY: 250, maxX: 364, maxY: 314))
  let rest = WorldRect(minX: -35, minY: -3, maxX: 55, maxY: 110)
  let sleepRight = WorldRect(minX: -70, minY: -8, maxX: 95, maxY: 65)
  let sleepLeft = WorldRect(minX: -95, minY: -8, maxX: 70, maxY: 65)
  for (purpose, place, footprint) in [
    ("perch", FolderPlace.top, rest), ("beside", .left, rest), ("nap", .left, sleepRight),
    ("nap", .right, sleepLeft), ("nap", .top, sleepRight),
  ] {
    let foot = FolderGeometry.foot(folder: folder.bounds, place: place, footprint: footprint)
    let overlap =
      footprint.offsetBy(x: foot.x, y: foot.y).intersectionArea(folder.bounds) / folder.bounds.area
    #expect(overlap <= 0.05, "\(purpose) \(place) overlap=\(overlap)")
  }
  let actor = MindActor(
    id: "cat", capabilities: [], foot: WorldPoint(x: 200, y: 250), bodyLength: 100, footprint: rest,
    folderFootprints: ["sleep.right": sleepRight, "sleep.left": sleepLeft])
  let script = ScriptDefinition(
    id: "folder_nap", kind: .object, cast: ["cat": ScriptCast()], score: ScriptScore(weight: 1),
    steps: [ScriptStep(kind: .wait, value: "timer", durationSec: 1)])
  let snap = WorldSnapshot(
    available: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800), frontWindow: nil,
    folders: [folder], foldersAuthorized: true)
  var director = FolderDirector(interval: 1, seed: 4)
  let selected = director.select(
    now: 1, scripts: [script], actors: [actor], eligible: ["cat"], snapshot: snap,
    reservations: FolderReservations())
  let claim = try #require(selected)
  let chosen = claim.place == .left ? sleepRight : (claim.place == .right ? sleepLeft : sleepRight)
  #expect(
    chosen.offsetBy(x: claim.foot.x, y: claim.foot.y).intersectionArea(folder.bounds)
      / folder.bounds.area <= 0.05)
}

@Test func relocationDecisionControlUsesSameWindowAndDoesNotAdvanceMainRNG() throws {
  let script = ScriptDefinition(
    id: "relocate", kind: .autonomous, cast: ["cat": ScriptCast()], score: ScriptScore(weight: 1),
    steps: [ScriptStep(kind: .goto, value: "relocate")])
  let lib = ScriptLibrary(scripts: [script], issues: [])
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800)
  let actor = MindActor(
    id: "cat", capabilities: [], foot: WorldPoint(x: 100, y: 100), bodyLength: 100,
    footprint: WorldRect(minX: -40, minY: 0, maxX: 40, maxY: 100))
  let window = WorldWindow(
    ownerPID: 123, number: 321, bounds: WorldRect(minX: 0, minY: 0, maxX: 500, maxY: 800))
  let snap = WorldSnapshot(
    available: bounds, frontWindow: window, folders: [], foldersAuthorized: true)
  let e = ScriptEngine(library: lib, bounds: bounds, seed: 123, automatic: false)
  let f = ScriptEngine(library: lib, bounds: bounds, seed: 123, automatic: false)
  e.updateWorldSnapshot(snap)
  f.updateWorldSnapshot(snap)
  e.landingControlSampleCount = 200
  var captured: LandingDecision?
  e.onLandingDecision = { captured = $0 }
  #expect(e.requestRelocation(actor: "cat"))
  #expect(f.requestRelocation(actor: "cat"))
  let a = e.tick(at: 0, actors: [actor])
  let b = f.tick(at: 0, actors: [actor])
  #expect(a == b)
  let d = try #require(captured)
  #expect(d.window == window)
  #expect(d.controlSamples.count == 200)
  #expect(d.overlap != nil)
  let ratio = d.controlSamples.reduce(0, +) / 200
  #expect(ratio > 0.3 && ratio < 0.7)
}

@Test func pairedRelocationControlInHalfScreenWindow() throws {
  let script = ScriptDefinition(
    id: "relocate", kind: .autonomous, cast: ["cat": ScriptCast()], score: ScriptScore(weight: 1),
    steps: [ScriptStep(kind: .goto, value: "relocate")])
  let lib = ScriptLibrary(scripts: [script], issues: [])
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800)
  let actor = MindActor(
    id: "cat", capabilities: [], foot: WorldPoint(x: 100, y: 100), bodyLength: 100,
    footprint: WorldRect(minX: -40, minY: 0, maxX: 40, maxY: 100))
  let window = WorldWindow(
    ownerPID: 123, number: 321, bounds: WorldRect(minX: 0, minY: 0, maxX: 500, maxY: 800))
  let snap = WorldSnapshot(
    available: bounds, frontWindow: window, folders: [], foldersAuthorized: true)
  var decisions: [LandingDecision] = []
  for seed: UInt64 in 1...32 {
    let e = ScriptEngine(library: lib, bounds: bounds, seed: seed, automatic: false)
    e.updateWorldSnapshot(snap)
    e.landingControlSampleCount = 200
    e.onLandingDecision = { decisions.append($0) }
    #expect(e.requestRelocation(actor: "cat"))
    _ = e.tick(at: 0, actors: [actor])
  }
  #expect(decisions.count == 32)
  let chosen = decisions.compactMap(\.overlap)
  let controls = decisions.flatMap(\.controlSamples)
  let actual = chosen.reduce(0, +) / Double(chosen.count)
  let control = controls.reduce(0, +) / Double(controls.count)
  print(
    "M7 synthetic half-screen paired actual=\(actual) control=\(control) zero=\(chosen.filter{$0==0}.count)/32"
  )
  #expect(actual < control * 0.5)
  #expect(chosen.filter { $0 == 0 }.count >= 20)
}

@Test func activityCanChangeWithoutDiscardingExistingRuns() throws {
  let script = ScriptDefinition(
    id: "rest", kind: .autonomous, cast: ["cat": ScriptCast()], score: ScriptScore(weight: 1),
    steps: [ScriptStep(kind: .wait, value: "timer", durationSec: 20)])
  let e = ScriptEngine(
    library: ScriptLibrary(scripts: [script], issues: []), activity: .low,
    bounds: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800))
  _ = e.tick(at: 0, actors: actors())
  #expect(e.reservations["cat"] == "rest")
  e.setActivity(.high, at: 1)
  #expect(e.activity == .high)
  #expect(e.reservations["cat"] == "rest")
}

@Test func hidingActorClearsSingleActorReservation() {
  let script = ScriptDefinition(
    id: "rest", kind: .autonomous, cast: ["cat": ScriptCast()], score: ScriptScore(weight: 1),
    steps: [ScriptStep(kind: .wait, value: "timer", durationSec: 20)])
  let e = ScriptEngine(
    library: ScriptLibrary(scripts: [script], issues: []),
    bounds: WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800))
  _ = e.tick(at: 0, actors: actors())
  #expect(e.reservations["cat"] == "rest")
  #expect(e.canForgetActor("cat"))
  #expect(e.forgetActor("cat"))
  #expect(e.reservations["cat"] == nil)
}

@Test func foodScriptRunsMoveIntroConsumeOutroAndRecordsPurpose() {
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 600)
  let engine = ScriptEngine(
    library: .init(scripts: [], issues: []), bounds: bounds, automatic: false)
  let a = MindActor(
    id: "cat", capabilities: ["eat.in", "eat.loop", "eat.out"],
    foot: .init(x: 50, y: 50), bodyLength: 100)
  let target = WorldPoint(x: 200, y: 50)
  #expect(engine.requestFood(actor: a, treat: 7, target: target, gait: "run", duration: 2, at: 0))
  let first = engine.tick(at: 0, actors: [a])
  #expect(first.count == 1 && first[0].action == .chase("food:7"))
  #expect(engine.history.contains { $0.actor == "cat" && $0.event == "move purpose=food" })
  engine.deliver([.init(token: first[0].token, success: true)])
  let intro = engine.tick(at: 1, actors: [a])
  #expect(
    intro.count == 1
      && intro[0].action == .play(capability: "eat.in", count: 1, duration: nil, until: nil))
  engine.deliver([.init(token: intro[0].token, success: true)])
  let consume = engine.tick(at: 2, actors: [a])
  #expect(consume.count == 1 && consume[0].action == .consume(treat: 7, duration: 2))
  engine.deliver([.init(token: consume[0].token, success: true)])
  let outro = engine.tick(at: 4, actors: [a])
  #expect(
    outro.count == 1
      && outro[0].action == .play(capability: "eat.out", count: 1, duration: nil, until: nil))
  engine.deliver([.init(token: outro[0].token, success: true)])
  _ = engine.tick(at: 5, actors: [a])
  #expect(engine.history.contains { $0.script == "__food_cat" && $0.event == "complete" })
}

@Test func foodRequestRejectsSleepingOrMissingCapabilities() {
  let engine = ScriptEngine(
    library: .init(scripts: [], issues: []), bounds: .init(minX: 0, minY: 0, maxX: 500, maxY: 500),
    automatic: false)
  let sleeper = MindActor(
    id: "a", capabilities: ["eat.in", "eat.loop", "eat.out"], state: "sleep",
    foot: .init(x: 0, y: 0), bodyLength: 100)
  let missing = MindActor(id: "b", capabilities: [], foot: .init(x: 0, y: 0), bodyLength: 100)
  #expect(
    !engine.requestFood(
      actor: sleeper, treat: 1, target: .init(x: 20, y: 20), gait: "walk", duration: 2, at: 0))
  #expect(
    !engine.requestFood(
      actor: missing, treat: 1, target: .init(x: 20, y: 20), gait: "walk", duration: 2, at: 0))
}

@Test func foodBatRunsBeforeSecondApproachAndEating() {
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 600)
  let engine = ScriptEngine(
    library: .init(scripts: [], issues: []), bounds: bounds, automatic: false)
  let a = MindActor(
    id: "cat", capabilities: ["eat.in", "eat.loop", "eat.out", "play.strike.forward"],
    foot: .init(x: 50, y: 50), bodyLength: 100)
  let first = WorldPoint(x: 100, y: 50)
  let after = WorldPoint(x: 150, y: 50)
  #expect(!engine.rollFoodBat(chance: 0))
  #expect(engine.rollFoodBat(chance: 1))
  #expect(
    engine.requestFood(
      actor: a, treat: 7, target: first, gait: "walk", facing: .right, duration: 3, batBefore: true,
      targetAfterBat: after, at: 0))
  let expected: [MindAction] = [
    .chase("food:7"),
    .play(capability: "play.strike.forward", count: 1, duration: nil, until: nil),
    .strike("food:7"), .chase("food:7"),
    .play(capability: "eat.in", count: 1, duration: nil, until: nil),
    .consume(treat: 7, duration: 3),
    .play(capability: "eat.out", count: 1, duration: nil, until: nil),
  ]
  for (index, want) in expected.enumerated() {
    let commands = engine.tick(at: Double(index), actors: [a])
    #expect(commands.count == 1)
    if let command = commands.first {
      #expect(command.action == want)
      engine.deliver([.init(token: command.token, success: true)])
    }
  }
}

@Test func handlingImmediatelyDiscardsObsoleteCleanupAndResumesAutonomy() {
  let script = ScriptDefinition(
    id: "idle", kind: .autonomous, cast: ["cat": ScriptCast()],
    score: .init(weight: 1), steps: [.init(kind: .wait, value: "timer", durationSec: 60)],
    onCancel: [.init(kind: .effect, value: "hearts")])
  let engine = ScriptEngine(
    library: .init(scripts: [script], issues: []),
    bounds: .init(minX: 0, minY: 0, maxX: 500, maxY: 500), automatic: true)
  let a = MindActor(id: "a", capabilities: [], foot: .init(x: 100, y: 100), bodyLength: 100)
  _ = engine.tick(at: 0, actors: [a])
  #expect(engine.reservations["a"] == "idle")
  #expect(engine.beginHandling(actor: "a", at: 1))
  #expect(engine.reservations["a"] == "__handling")
  #expect(engine.tick(at: 2, actors: [a]).isEmpty)
  engine.endHandling(actor: "a", lifted: false, at: 3)
  let cleanup = engine.tick(at: 3, actors: [a])
  #expect(!cleanup.contains { $0.action == .cancel })
  #expect(!cleanup.contains { $0.action == .effect("hearts") })
  #expect(engine.reservations["a"] == "idle")
}

@Test func beggingRequestsMovementAndAuthoredClipWithoutTakingSleepingOrBusyCat() {
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 500, maxY: 500)
  let engine = ScriptEngine(
    library: .init(scripts: [], issues: []), bounds: bounds, automatic: false)
  let cat = MindActor(id: "cat", capabilities: ["beg"], foot: .init(x: 50, y: 50), bodyLength: 100)
  #expect(engine.requestBeg(actor: cat, cursor: .init(x: 250, y: 400), at: 0))
  let move = engine.tick(at: 0, actors: [cat])
  #expect(move.count == 1 && move[0].action == .goWithGait(.init(x: 250, y: 300), "walk"))
  engine.deliver([.init(token: move[0].token, success: true)])
  let beg = engine.tick(at: 1, actors: [cat])
  #expect(
    beg.count == 1 && beg[0].action == .play(capability: "beg", count: 1, duration: nil, until: nil)
  )
  #expect(!engine.requestBeg(actor: cat, cursor: .init(x: 250, y: 400), at: 2))
  let sleeper = MindActor(
    id: "sleep", capabilities: ["beg"], state: "sleep", foot: .init(x: 0, y: 0), bodyLength: 100)
  #expect(!engine.requestBeg(actor: sleeper, cursor: .init(x: 20, y: 20), at: 2))
}

@Test func importedConsumeUsesClaimAndExpandsTheCompleteEatingSequence() {
  let script = ScriptDefinition(
    format: "mycats.scripts/2", id: "eat_custom", kind: .toy,
    cast: ["cat": .init()], score: .init(weight: 1),
    steps: [.init(kind: .goto, value: "treat"), .init(kind: .consume, value: "treat")])
  let engine = ScriptEngine(
    library: .init(scripts: [script], issues: []),
    bounds: .init(minX: 0, minY: 0, maxX: 500, maxY: 500), automatic: false)
  var actor = MindActor(
    id: "a", capabilities: ["eat.in", "eat.loop", "eat.out"],
    foot: .init(x: 10, y: 10), bodyLength: 100)
  #expect(!engine.requestToy(scriptID: "eat_custom", actor: actor, at: 0))
  actor.claimedFood = .init(id: 7, point: .init(x: 100, y: 100), duration: 2)
  #expect(engine.requestToy(scriptID: "eat_custom", actor: actor, at: 1))
  let expected: [MindAction] = [
    .go(.init(x: 100, y: 100)),
    .play(capability: "eat.in", count: 1, duration: nil, until: nil),
    .consume(treat: 7, duration: 2),
    .play(capability: "eat.out", count: 1, duration: nil, until: nil),
  ]
  for (i, action) in expected.enumerated() {
    let commands = engine.tick(at: Double(i + 1), actors: [actor])
    #expect(commands.count == 1 && commands[0].action == action)
    if let command = commands.first { engine.deliver([.init(token: command.token, success: true)]) }
  }
}

@Test func actorWorldSnapshotsKeepLandingOnItsOwnArea() throws {
  let lib = try library()
  let left = WorldRect(minX: -1000, minY: 0, maxX: 0, maxY: 800)
  let right = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800)
  let window = WorldWindow(ownerPID: 7, number: 3, bounds: left)
  let engine = ScriptEngine(library: lib, bounds: right, seed: 42, automatic: false)
  engine.updateWorldSnapshot(
    .init(available: right, frontWindow: nil, folders: [], foldersAuthorized: true))
  engine.updateActorWorldSnapshot(
    .init(available: left, frontWindow: window, folders: [], foldersAuthorized: true),
    actor: "left", visibleActorIDs: ["left"])
  let local = MindActor(
    id: "left", capabilities: [], foot: .init(x: -500, y: 400), bodyLength: 100,
    movementBounds: left)
  let remote = MindActor(
    id: "right", capabilities: [], foot: .init(x: 0, y: 400), bodyLength: 100,
    movementBounds: right)
  var seen: LandingDecision?
  engine.onLandingDecision = { seen = $0 }
  let point = try #require(engine.landing("nearby", local, [local, remote]))
  #expect(left.contains(point))
  #expect(seen?.window == window)
}

@Test func folderRestOnlyAtRelocationDeadlineAndKeepsItsClaimUntilNextDeadline() throws {
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1500, maxY: 900)
  let actor = MindActor(id: "cat", capabilities: ["move.walk", "idle"],
    foot: .init(x: 500, y: 400), bodyLength: 60)
  let e = ScriptEngine(library: try library(), activity: .low, bounds: bounds, seed: 42)
  _ = e.tick(at: 0, actors: [actor])
  let due = try #require(e.nextRelocation[actor.id])
  #expect(!e.requestObject(scriptID: "folder_beside", actor: actor,
    point: .init(x: 600, y: 400), facing: .right, at: due - 1, asRelocation: true))
  #expect(e.requestObject(scriptID: "folder_beside", actor: actor,
    point: .init(x: 600, y: 400), facing: .right, at: due, asRelocation: true))
  let next = try #require(e.nextRelocation[actor.id])
  #expect((300...600).contains(next - due))
  // Finish the prior autonomous script's cancellation and the object approach.
  var pending: [MindFeedback] = []
  var gotFolder = false
  for step in 0..<80 {
    let t = due + Double(step) * 0.25
    e.deliver(pending); pending = []
    for cmd in e.tick(at: t, actors: [actor]) {
      if case .go(let p) = cmd.action, p == .init(x: 600, y: 400) {
        gotFolder = true
        #expect(e.isRelocationArrival(actor: actor.id, point: p))
      }
      pending.append(.init(token: cmd.token, success: true))
    }
  }
  #expect(gotFolder)
  #expect(e.isScheduled(actor: actor.id, scriptID: "folder_beside"))
  // Waiting does not finish after the old 20–35 second object-script timer.
  for t in stride(from: due + 20, through: next - 1, by: 5) {
    e.deliver(pending); pending = []
    for cmd in e.tick(at: t, actors: [actor]) { pending.append(.init(token: cmd.token, success: true)) }
  }
  #expect(e.isScheduled(actor: actor.id, scriptID: "folder_beside"))
  e.deliver(pending)
  _ = e.tick(at: next + 0.1, actors: [actor])
  #expect(e.history.contains { $0.actor == actor.id && $0.script == "folder_beside" && $0.event == "relocation due" })
}

@Test func folderConsiderationIsDueAndDrawnAtMostOncePerDeadline() throws {
  let b = WorldRect(minX: 0, minY: 0, maxX: 1500, maxY: 900)
  let a = actors()[0]
  let e = ScriptEngine(library: try library(), bounds: b, seed: 7)
  _ = e.tick(at: 0, actors: [a])
  let due = try #require(e.nextRelocation[a.id])
  #expect(!e.shouldConsiderFolderDestination(actor: a, at: due - 1))
  _ = e.shouldConsiderFolderDestination(actor: a, at: due)
  #expect(!e.shouldConsiderFolderDestination(actor: a, at: due + 1))
}

@Test func folderNapWakesToRestBeforeWaitingForNextRelocation() throws {
  let b = WorldRect(minX: 0, minY: 0, maxX: 1500, maxY: 900)
  let a = MindActor(id: "cat", capabilities: ["idle", "move.walk", "sleep"],
    foot: .init(x: 400, y: 300), bodyLength: 60)
  let e = ScriptEngine(library: try library(), bounds: b, seed: 7)
  _ = e.tick(at: 0, actors: [a])
  let due = try #require(e.nextRelocation[a.id])
  #expect(e.requestObject(scriptID: "folder_nap", actor: a, point: .init(x: 600, y: 400),
    facing: .right, at: due, asRelocation: true))
  for i in 0..<15 {
    let commands = e.tick(at: due + Double(i), actors: [a])
    e.deliver(commands.map { .init(token: $0.token, success: true) })
  }
  let run = try #require(e.active[a.id])
  #expect(run.script.id == "folder_nap")
  let tail = Array(run.script.steps.suffix(2))
  #expect(tail[0].kind == .pose && tail[0].value == "rest")
  #expect(tail[1].kind == .wait && tail[1].value == "timer")
}

@Test func shortSocialLieDownDoesNotPostponeRealSleep() throws {
  let e = ScriptEngine(library: try library(), bounds: .init(minX: 0, minY: 0, maxX: 1000, maxY: 800))
  // The cat did not start its own nap; it just lay beside its companion.
  e.nextSleep["cat"] = 90
  e.finishSocialSleepIfDue(actor: "cat", now: 100)
  #expect(e.nextSleep["cat"] == 90)
  // An actual already-expired sleep retains the ordinary 40-minute cooldown.
  e.sleepDeadline["cat"] = 99
  e.finishSocialSleepIfDue(actor: "cat", now: 100)
  #expect(e.sleepDeadline["cat"] == nil)
  #expect(e.nextSleep["cat"] == 2500)
}

@Test func claimedFoodChaseDoesNotTimeoutAfterFourMinutes() {
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 600)
  let engine = ScriptEngine(library: .init(scripts: [], issues: []), bounds: bounds, automatic: false)
  let actor = MindActor(id: "cat", capabilities: ["eat.in", "eat.loop", "eat.out"],
    foot: .init(x: 50, y: 50), bodyLength: 100)
  #expect(engine.requestFood(actor: actor, treat: 7, target: .init(x: 200, y: 50),
    gait: "run", duration: 2, at: 0))
  let commands = engine.tick(at: 0, actors: [actor])
  #expect(commands.first?.action == .chase("food:7"))
  _ = engine.tick(at: 300, actors: [actor])
  #expect(!engine.history.contains { $0.script == "__food_cat" && $0.event.contains("timeout") })
  #expect(engine.reservations["cat"] == "__food_cat")
}

@Test func sniffAirOnlyBeforeFoodWhenAlreadySitting() {
  for sitting in [false, true] {
    let engine = ScriptEngine(library: .init(scripts: [], issues: []),
      bounds: .init(minX: 0, minY: 0, maxX: 500, maxY: 500), automatic: false)
    let actor = MindActor(id: "cat", capabilities: ["eat.in", "eat.loop", "eat.out", "sniff.air"],
      stateFlags: sitting ? ["sitting"] : [], foot: .init(x: 50, y: 50), bodyLength: 100)
    let accepted = engine.requestFood(actor: actor, treat: 1, target: .init(x: 200, y: 50),
      gait: "walk", duration: 2, at: 0)
    #expect(accepted)
    let commands = engine.tick(at: 0, actors: [actor])
    if sitting {
      #expect(commands.first?.action == .play(capability: "sniff.air", count: 1, duration: nil, until: nil))
    } else {
      #expect(commands.first?.action == .chase("food:1"))
    }
  }
}
