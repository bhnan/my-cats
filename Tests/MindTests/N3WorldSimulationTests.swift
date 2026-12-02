import Core
import Foundation
import Mind
import PetPackKit
import Testing

@MainActor private final class N3Character: SocialCharacterView {
  let socialID: String
  var socialFoot: WorldPoint
  var socialFacing: Facing = .right
  var socialPose = "front"
  var socialBounds: WorldRect
  let socialScale: Double
  let socialBodyLength: Double
  init(id: String, foot: WorldPoint, bounds: WorldRect, scale: Double, length: Double) {
    socialID = id
    socialFoot = foot
    socialBounds = bounds
    socialScale = scale
    socialBodyLength = length
  }
  func estimatedArrivalSeconds(to point: WorldPoint) throws -> Double {
    hypot(point.x - socialFoot.x, point.y - socialFoot.y)
      / max(1, socialBodyLength * socialScale * 0.5) + 5
  }
}
private struct N3SimulationRandom {
  var state: UInt64
  mutating func nextCuddleLoops() -> Int {
    state ^= state << 13
    state ^= state >> 7
    state ^= state << 17
    return 3 + Int(state % 4)
  }
}
private struct N3Pending {
  let start: Double, end: Double
  let actor: String, token: Int
  let social: Bool
  let action: MindAction
  let from: WorldPoint
}

/// Real schedulers and package metadata with an explicit fake clock and a fake
/// command adapter. Set MYCATS_N3_PACKS to the already-compiled offline packs.
@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"] != nil)) @MainActor
func n3TwoHourNaturalWorldSimulation() throws {
  let root = try #require(ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"])
  let rootURL = URL(fileURLWithPath: root)
  let ids = ["xiashu", "xiaodongxi"]
  let packages = try ids.map { id in
    try PackCodec.readCharacter(
      Data(contentsOf: rootURL.appendingPathComponent("\(id).character/character.json"))
    ).value
  }
  let realParkourConfig = ParkourScheduleConfig(personality: packages[0].personalityV2 ?? [:])
  #expect(realParkourConfig != nil)
  print("N5_CONFIG xiashu=\(String(describing: realParkourConfig))")
  let pairPath =
    ProcessInfo.processInfo.environment["MYCATS_N3_PAIR"] ?? root
    + "/xiaodongxi+xiashu.pair/pair.json"
  let pair = try PackCodec.readPair(Data(contentsOf: URL(fileURLWithPath: pairPath))).value
  let configURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .appendingPathComponent("Resources/config/needs-default.json")
  let environment = try JSONDecoder().decode(
    NeedsEnvironmentConfig.self, from: Data(contentsOf: configURL))
  let scriptRoot = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .appendingPathComponent("Resources/scripts")
  let library = try ScriptLibrary.load(directory: scriptRoot)
  let scripts = library.scripts.filter { $0.kind == .social }
  let objectScripts = library.scripts.filter { $0.kind == .object }
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1920, maxY: 1080)
  let seed = UInt64(ProcessInfo.processInfo.environment["MYCATS_N3_SEED"] ?? "42") ?? 42
  let engine = ScriptEngine(library: library, activity: .low, bounds: bounds, seed: seed)
  let coordinator = SocialCoordinator(seed: seed)
  let objectCoordinator = ObjectCoordinator(interval: 90, seed: seed)
  var attention = AttentionCoordinator()
  var cursorStalk = CursorStalkCoordinator()
  var parkourSchedule = ParkourSchedule(seed: seed ^ 0x57a7)
  var parkourStarts = 0
  var parkourWithPlatform = 0
  var parkourDue = 0
  var parkourEligible = 0
  var parkourNoRoute = 0
  var parkourRequests: [String: [ParkourPlatform.Source]] = [:]
  var parkourBegin: [(Double, [ParkourPlatform.Source])] = []
  var parkourEnd: [Double] = []
  var parkourHistoryIndex = 0
  var parkourLateMaxPlay = 0.0
  var parkourLateMinEnergy = 1.0
  var simNow = 0.0
  var ambushStartles = 0
  var ambushChases = 0
  var completedAmbushes = 0
  var ambushChain: [String] = []
  var simulationRandom = N3SimulationRandom(state: seed ^ 0x9e37_79b9_7f4a_7c15)
  var attentionCount = 0
  var socialMoves = 0
  var ordinaryMoves = 0
  var unloggedMoves = 0
  var encounterCounts: [String: Int] = [:]
  var draws: [EncounterDraw] = []
  coordinator.onEncounterDraw = { draws.append($0) }
  var lastDecision: EncounterDecision?
  coordinator.onEncounterDecision = { lastDecision = $0 }
  var previousNear = false
  var approaches = 0
  var socialApproaches = 0
  var entryReasons: [String: Int] = [:]
  var minimumEnergy: [String: Double] = [:]
  var maximumEnergy: [String: Double] = [:]
  var sleepingSeconds: [String: Double] = [:]
  var sleepPreconditionSamples = 0
  var awakePairSamples = 0
  var stalkPreconditionSamples = 0
  coordinator.onEncounter = { text in
    let decision = text.components(separatedBy: " decision=").last ?? text
    encounterCounts[decision, default: 0] += 1
    if text.contains("no matching capability") || text.contains("ignored=") {
      print("N3_EVENT " + text)
    }
  }
  var cats = packages.enumerated().map { i, p in
    N3Character(
      id: p.id, foot: .init(x: i == 0 ? 400 : 1450, y: 300), bounds: bounds,
      scale: 160 / p.body.sittingHeight, length: p.body.length)
  }
  var actors: [MindActor] = try packages.enumerated().map { i, p in
    let params = try NeedsParameters.fromPersonality(#require(p.personalityV2))
    engine.registerNeeds(actor: p.id, parameters: params, at: 0)
    return MindActor(
      id: p.id, tags: Set(p.tags), capabilities: Set(p.clips.flatMap(\.capabilities)),
      stateFlags: ["sitting"], foot: cats[i].socialFoot,
      bodyLength: p.body.length * cats[i].socialScale, personality: p.personality,
      movementBounds: bounds, needs: engine.needsState(actor: p.id))
  }
  let folder = WorldFolder(id: "test", bounds: .init(minX: 1650, minY: 250, maxX: 1714, maxY: 314))
  let front = WorldWindow(
    ownerPID: 1, number: 1, bounds: .init(minX: 0, minY: 500, maxX: 800, maxY: 1080))
  let rear = WorldWindow(
    ownerPID: 2, number: 2, bounds: .init(minX: 900, minY: 0, maxX: 1750, maxY: 300))
  let snapshot = WorldSnapshot(
    available: bounds, frontWindow: front, folders: [folder], foldersAuthorized: true,
    windows: [front, rear])
  engine.updateWorldSnapshot(snapshot)
  coordinator.onStalkCompleted = { attackerID, victimID in
    completedAmbushes += 1
    guard let attacker = actors.first(where: { $0.id == attackerID }),
      let victim = actors.first(where: { $0.id == victimID }),
      let victimPackage = packages.first(where: { $0.id == victimID }),
      case .number(let sensitivity) = victimPackage.personalityV2?["startle"], sensitivity > 0,
      let refuge = FearCoordinator.hidePoint(
        foot: victim.foot, threat: attacker.foot, bodyLength: victim.bodyLength,
        sittingHeight: 160, world: snapshot, occupiedFolders: [])
    else { return }
    if engine.requestStartle(
      actor: victim, refuge: refuge, fearIncrement: 0.5 * sensitivity, at: simNow)
    {
      ambushStartles += 1
    }
    if engine.requestAmbushChase(actor: attacker, victim: victimID, at: simNow) {
      ambushChases += 1
    }
  }
  var pending: [N3Pending] = []
  var selected: [String: Int] = [:]
  var objectSelections: [String: Int] = [:]
  var jointCounts: [String: Int] = [:]
  var socialCompletions: [String: Int] = [:]
  var socialFailures: [String: Int] = [:]
  var historyIndex = 0
  var invalidMovement = 0
  func enqueue(_ c: MindCommand, social: Bool, now: Double) {
    guard let i = actors.firstIndex(where: { $0.id == c.actor }) else { return }
    if engine.reservations[c.actor]?.hasPrefix("__startle_") == true {
      switch c.action {
      case .play(let capability, _, _, _): ambushChain.append(capability)
      case .goWithGait(_, let gait): ambushChain.append("flee:" + gait)
      default: break
      }
    }
    if case .chase(let value) = c.action, value.hasPrefix("actor:") {
      ambushChain.append("chase:" + value)
    }
    let delay: Double
    switch c.action {
    case .go(let p), .goWithGait(let p, _):
      if !social {
        ordinaryMoves += 1
        if !engine.history.contains(where: {
          $0.actor == c.actor && abs($0.time - now) < 1e-9 && $0.event.hasPrefix("move purpose=")
        }) {
          unloggedMoves += 1
        }
      }
      let distance = hypot(p.x - cats[i].socialFoot.x, p.y - cats[i].socialFoot.y)
      let speed: Double
      if case .goWithGait(_, let gait) = c.action, gait == "stalk" {
        speed = 0.3
      } else if case .goWithGait(_, let gait) = c.action, gait == "sprint" {
        speed = 3.5
      } else {
        speed = 0.5
      }
      delay = max(0.5, distance / max(1, actors[i].bodyLength * speed))
      actors[i].state = "moving"
      actors[i].stateFlags = []
      if !bounds.contains(p) { invalidMovement += 1 }
    case .pose: delay = 4
    case .face: delay = 0.5
    case .play(_, _, let duration, _): delay = duration ?? 4
    case .chase(let name): delay = name.hasPrefix("actor:") ? 4 : 0.5
    case .effect, .cancel, .cancelPreservingPose, .strike: delay = 0.5
    case .consume(_, let duration): delay = duration
    }
    pending.append(
      .init(
        start: now, end: now + delay, actor: c.actor, token: c.token, social: social,
        action: c.action, from: cats[i].socialFoot))
  }
  for tick in 0...14400 {
    let now = Double(tick) / 2
    simNow = now
    // A fixed synthetic user input: eight 30-second cursor passes, one every 15 minutes.
    // No user events are driven by cat state or the score under test.
    let phase = now.truncatingRemainder(dividingBy: 900)
    let cursor = WorldPoint(x: phase < 30 ? 960 + 450 * sin(phase * 0.2) : 960, y: 300)
    let cursorMoving = phase < 30
    for item in pending where item.end > now {
      guard let i = actors.firstIndex(where: { $0.id == item.actor }) else { continue }
      let target: WorldPoint?
      switch item.action {
      case .go(let p), .goWithGait(let p, _): target = p
      default: target = nil
      }
      if let target {
        let f = min(1, max(0, (now - item.start) / (item.end - item.start)))
        cats[i].socialFoot = .init(
          x: item.from.x + (target.x - item.from.x) * f,
          y: item.from.y + (target.y - item.from.y) * f)
        actors[i].foot = cats[i].socialFoot
      }
    }
    let due = pending.filter { item in
      guard item.end <= now else { return false }
      if case .play(_, _, _, let until) = item.action, until == "fearBelow" {
        return (engine.needsState(actor: item.actor)?.fear ?? 1) < 0.3
      }
      return true
    }
    let dueTokens = Set(due.map(\.token))
    pending.removeAll { dueTokens.contains($0.token) }
    for item in due {
      guard let i = actors.firstIndex(where: { $0.id == item.actor }) else { continue }
      switch item.action {
      case .go(let p), .goWithGait(let p, _):
        if abs(p.x - item.from.x) > 1e-9 {
          cats[i].socialFacing = p.x < item.from.x ? .left : .right
        }
        cats[i].socialFoot = p
        cats[i].socialPose = "front"
        actors[i].foot = p
        actors[i].state = "idle"
        actors[i].stateFlags = ["sitting"]
      case .pose(let pose):
        cats[i].socialPose = pose == "sleep" ? "sleep" : (pose == "move" ? "side" : "front")
        actors[i].state = pose == "sleep" ? "sleep" : "idle"
        actors[i].stateFlags = pose == "rest" ? ["sitting"] : []
      case .face(let dir): cats[i].socialFacing = Facing(rawValue: dir) ?? cats[i].socialFacing
      default: break
      }
      if item.social {
        engine.deliverSocial([.init(token: item.token, success: true)])
      } else {
        engine.deliver([.init(token: item.token, success: true)])
      }
    }
    for i in actors.indices {
      let other = actors[1 - i]
      let alone =
        hypot(actors[i].foot.x - other.foot.x, actors[i].foot.y - other.foot.y) > environment
        .aloneDistanceBodies
        * actors[i].bodyLength
      let activity: NeedsState.Activity =
        engine.reservations[actors[i].id]?.hasPrefix("__parkour_") == true
        ? .parkour
        : (actors[i].state == "sleep" ? .sleeping : (actors[i].state == "moving" ? .walk : .idle))
      engine.observeNeeds(
        actor: actors[i].id, at: now,
        observation: .init(
          activity: activity, awake: actors[i].state != "sleep",
          toyOrCursorVisible: cursorMoving
            && hypot(cursor.x - actors[i].foot.x, cursor.y - actors[i].foot.y) <= 4
              * actors[i].bodyLength,
          alone: alone, held: false))
      actors[i].needs = engine.needsState(actor: actors[i].id)
      actors[i].stateFlags.remove("startled")
      actors[i].stateFlags.remove("hiding")
      actors[i].stateFlags.remove("parkour")
      actors[i].stateFlags.remove("joint")
      if coordinator.joint?.actors.contains(actors[i].id) == true {
        actors[i].stateFlags.insert("joint")
      }
      if engine.reservations[actors[i].id]?.hasPrefix("__parkour_") == true {
        actors[i].stateFlags.insert("parkour")
      }
      if engine.reservations[actors[i].id]?.hasPrefix("__startle_") == true {
        actors[i].stateFlags.insert("startled")
        if pending.contains(where: { item in
          guard item.actor == actors[i].id else { return false }
          if case .play(let capability, _, _, _) = item.action {
            return capability.hasPrefix("fear.cower")
          }
          return false
        }) {
          actors[i].stateFlags.insert("hiding")
        }
      }
      actors[i].cursor = cursor
      if let n = actors[i].needs {
        minimumEnergy[actors[i].id] = min(minimumEnergy[actors[i].id] ?? 1, n.energy)
        maximumEnergy[actors[i].id] = max(maximumEnergy[actors[i].id] ?? 0, n.energy)
      }
      if actors[i].state == "sleep" { sleepingSeconds[actors[i].id, default: 0] += 0.5 }
    }
    for actor in actors {
      if actor.id == "xiashu", now >= 1200, let needs = actor.needs {
        parkourLateMaxPlay = max(parkourLateMaxPlay, needs.play)
        parkourLateMinEnergy = min(parkourLateMinEnergy, needs.energy)
      }
      guard let package = packages.first(where: { $0.id == actor.id }),
        let config = ParkourScheduleConfig(personality: package.personalityV2 ?? [:]),
        parkourSchedule.due(actor: actor, now: now, config: config)
      else { continue }
      parkourDue += 1
      guard engine.canRequestParkour(actor: actor.id),
        let character = cats.first(where: { $0.socialID == actor.id })
      else { continue }
      parkourEligible += 1
      let height = package.body.sittingHeight * character.socialScale
      var parameters = ParkourParameters()
      parameters.minimumDuration = config.durationSeconds.lowerBound
      parameters.maximumDuration = config.durationSeconds.upperBound
      if let jump = package.body.jump {
        parameters.maxHorizontalBodies = jump.forwardBodyLengths
        parameters.maxUpSittingHeights = jump.upSittingHeights
      }
      let platforms = ParkourPlatforms.candidates(
        snapshot: snapshot, bodyLength: actor.bodyLength,
        sittingHeight: height, occupiedFolders: objectCoordinator.occupiedFolderIDs)
      if let plan = ParkourPlanner.plan(
        from: actor.foot, area: bounds, bodyLength: actor.bodyLength,
        sittingHeight: height, platforms: platforms, heldExclusions: [],
        canJump: actor.capabilities.contains("move.jump"),
        canSkid: actor.capabilities.contains("move.skid"), parameters: parameters),
        engine.requestParkour(actor: actor, plan: plan, trigger: .automatic, at: now)
      {
        parkourSchedule.started(actor: actor.id)
        parkourRequests[actor.id] = plan.platforms
        print("N5_WORLD_PARKOUR_REQUEST time=\(now) actor=\(actor.id) route=\(plan.platforms)")
      } else {
        parkourNoRoute += 1
      }
    }
    let views: [any SocialCharacterView] = cats
    let near =
      hypot(actors[0].foot.x - actors[1].foot.x, actors[0].foot.y - actors[1].foot.y) <= 1.5
      * (actors[0].bodyLength + actors[1].bodyLength) / 2
    let entered = near && !previousNear
    previousNear = near
    if entered {
      approaches += 1
      if coordinator.activePlan != nil { socialApproaches += 1 }
    }
    if near && ((actors[0].state == "sleep") != (actors[1].state == "sleep")) {
      sleepPreconditionSamples += 1
    }
    if near && actors.allSatisfy({ $0.state != "sleep" }) {
      awakePairSamples += 1
      if actors.contains(where: {
        $0.capabilities.contains("stalk.in") && ($0.needs?.play ?? 0) >= 0.5
      }) {
        stalkPreconditionSamples += 1
      }
    }
    lastDecision = nil
    if coordinator.activePlan == nil,
      let pick = coordinator.selectAndReserve(
        now: now, engine: engine, scripts: scripts, actors: actors, characters: views, pair: pair,
        bounds: bounds)
    {
      selected[pick.selection.scriptID, default: 0] += 1
      if pick.selection.scriptID == "sleep_next" {
        print(
          "N3_SLEEP_START seed=\(seed) time=\(now) cast=\(pick.selection.cast) cats=\(cats.map { "\($0.socialID):\($0.socialPose):\($0.socialFacing.rawValue):\($0.socialFoot)" })"
        )
      }
    }
    if entered {
      if coordinator.activePlan != nil && lastDecision == nil {
        entryReasons["social-active-or-reserved", default: 0] += 1
      } else if let decision = lastDecision {
        switch decision {
        case .attend: entryReasons["attention", default: 0] += 1
        case .ignored(_, let reason): entryReasons[reason, default: 0] += 1
        case .interaction: entryReasons["interaction", default: 0] += 1
        }
      } else {
        entryReasons["deferred", default: 0] += 1
      }
    }
    let events = attention.detect(
      actors: actors, cursor: cursor, rollingBall: nil, frontWindow: snapshot.frontWindow, now: now)
    let kinds = Dictionary(uniqueKeysWithValues: engine.scripts.map { ($0.id, $0.kind) })
    let critical = Set(
      engine.reservations.compactMap { id, script in
        [.autonomous, .object].contains(kinds[script]) ? nil : id
      })
    for intent in attention.candidates(now: now, actors: actors, events: events, critical: critical)
    {
      guard let actor = actors.first(where: { $0.id == intent.actor }) else { continue }
      let approach =
        [.cursor, .ball].contains(intent.event.source) && (actor.needs?.play ?? 0) >= 0.6
        && (actor.personality["toy_ball"] ?? 1) > 1
      if engine.requestAttention(
        actor: actor, target: intent.event.point, source: intent.event.source.rawValue, at: now,
        approach: approach)
      {
        attention.committed(actor: actor.id, at: now, source: intent.event.source)
        attentionCount += 1
      }
    }
    for actor in actors where (actor.needs?.social ?? 0) >= 0.6 {
      if let other = actors.first(where: { $0.id != actor.id }) {
        _ = engine.requestCompanion(actor: actor, companion: other, at: now)
      }
    }
    cursorStalk.observe(pointer: cursor, at: now)
    for actor in actors {
      if let target = cursorStalk.target(for: actor, at: now),
        engine.requestCursorStalk(actor: actor, target: target, at: now)
      {
        cursorStalk.committed(actor: actor.id, at: now)
      }
    }
    if coordinator.activePlan == nil {
      objectCoordinator.cleanup(engine: engine, now: now)
      let eligible = Set(actors.filter { engine.canRequestObject(actor: $0.id) }.map(\.id))
      if let assignment = objectCoordinator.selectAndReserve(
        now: now, engine: engine, scripts: objectScripts, actors: actors, eligible: eligible,
        characters: views, snapshot: snapshot)
      {
        objectSelections[assignment.claim.script, default: 0] += 1
      }
    }
    for command in engine.tick(at: now, actors: actors) {
      if command.action == .cancel || command.action == .cancelPreservingPose {
        pending.removeAll { $0.actor == command.actor && !$0.social }
        continue
      }
      enqueue(command, social: false, now: now)
    }
    let socialCommands = engine.tickSocial(at: now, actors: actors)
    let directives = coordinator.handle(
      socialCommands, engine: engine, scripts: scripts, characters: views, pair: pair,
      cuddleLoops: { simulationRandom.nextCuddleLoops() })
    for directive in directives {
      switch directive {
      case .command(let command):
        if case .go = command.action { socialMoves += 1 }
        if case .goWithGait = command.action { socialMoves += 1 }
        enqueue(command, social: true, now: now)
      case .cancel(let ids): pending.removeAll { $0.social && ids.contains($0.actor) }
      case .jointPrewarm(let id): jointCounts[id, default: 0] += 1
      case .diagnostic(let message): print("N3_DIAGNOSTIC seed=\(seed) time=\(now) \(message)")
      default: break
      }
    }
    if coordinator.joint != nil,
      case .complete = coordinator.advanceJoint(tick: UInt64(tick * 12), ready: true)
    {
      coordinator.finishJoint(engine: engine)
    }
    if parkourHistoryIndex < engine.history.count {
      for item in engine.history[parkourHistoryIndex...] where item.script.hasPrefix("__parkour_") {
        if item.event == "start" {
          let platforms = parkourRequests[item.actor] ?? []
          parkourStarts += 1
          if !platforms.isEmpty { parkourWithPlatform += 1 }
          parkourBegin.append((item.time, platforms))
          print(
            "N5_WORLD_PARKOUR_START time=\(item.time) actor=\(item.actor) platforms=\(platforms)")
        } else if item.event == "complete" || item.event == "cancelled" {
          if let package = packages.first(where: { $0.id == item.actor }),
            let config = ParkourScheduleConfig(personality: package.personalityV2 ?? [:])
          {
            parkourSchedule.finished(actor: item.actor, at: item.time, config: config)
          }
          parkourEnd.append(item.time)
          parkourRequests[item.actor] = nil
          print("N5_WORLD_PARKOUR_END time=\(item.time) actor=\(item.actor) event=\(item.event)")
        }
      }
      parkourHistoryIndex = engine.history.count
    }
    if historyIndex < engine.history.count {
      for item in engine.history[historyIndex...]
      where scripts.contains(where: { $0.id == item.script }) {
        if item.event == "complete" { socialCompletions[item.script, default: 0] += 1 }
        if item.event.hasPrefix("cancel reason:") {
          socialFailures[item.script, default: 0] += 1
          print(
            "N3_SOCIAL_FAILURE seed=\(seed) time=\(now) actor=\(item.actor) script=\(item.script) \(item.event)"
          )
        }
      }
      historyIndex = engine.history.count
    }
  }
  let movementLogs = engine.history.filter { $0.event.hasPrefix("move purpose=") }
  let invalidPurposes = movementLogs.filter {
    !["rest", "companion", "toy", "food", "hide", "parkour", "stalk", "user", "attend"].contains(
      String($0.event.dropFirst("move purpose=".count)))
  }
  var candidateDraws: [String: Int] = [:]
  for draw in draws {
    for action in Set(draw.candidates.map { $0.action.rawValue }) {
      candidateDraws[action, default: 0] += 1
    }
    let selected = draw.selected
    let candidates = draw.candidates.map {
      "\($0.action.rawValue):\(String(format: "%.6f", $0.base)):\(String(format: "%.6f", $0.freshness)):\(String(format: "%.6f", $0.perturbation)):\(String(format: "%.6f", $0.total))"
    }.joined(separator: ",")
    print(
      "N3_DRAW seed=\(seed) time=\(draw.time) selected=\(selected.action.rawValue) chosenWeight=\(selected.total) candidates=\(candidates)"
    )
  }
  let purposeCounts = Dictionary(
    grouping: movementLogs, by: { String($0.event.dropFirst("move purpose=".count)) }
  ).mapValues(\.count)
  print(
    "N5_WORLD_PARKOUR_SUMMARY seed=\(seed) started=\(parkourStarts) platform=\(parkourWithPlatform) due=\(parkourDue) eligible=\(parkourEligible) noRouteOrRejected=\(parkourNoRoute) lateMaxPlay=\(parkourLateMaxPlay) lateMinEnergy=\(parkourLateMinEnergy)"
  )
  print(
    "N5_WORLD_PARKOUR_INTERVALS starts=\(parkourBegin) ends=\(parkourEnd) rest=\(zip(parkourEnd, parkourBegin.dropFirst()).map { $0.1.0 - $0.0 })"
  )
  print(
    "N5_AMBUSH seed=\(seed) completed=\(completedAmbushes) startles=\(ambushStartles) chases=\(ambushChases) chain=\(ambushChain)"
  )
  print(
    "N3_TWO_HOUR seed=\(seed) approaches=\(approaches) approachesDuringSocial=\(socialApproaches) entryReasons=\(entryReasons) minimumEnergy=\(minimumEnergy) maximumEnergy=\(maximumEnergy) sleepingSeconds=\(sleepingSeconds) sleepPreconditionSamples=\(sleepPreconditionSamples) awakePairSamples=\(awakePairSamples) stalkPreconditionSamples=\(stalkPreconditionSamples) candidateDraws=\(candidateDraws) attention=\(attentionCount) socialMoves=\(socialMoves) selected=\(selected) objects=\(objectSelections) completedActors=\(socialCompletions) failures=\(socialFailures) joints=\(jointCounts) invalidMovement=\(invalidMovement) ordinaryMoves=\(ordinaryMoves) unloggedMoves=\(unloggedMoves) purposeCounts=\(purposeCounts) movementCount=\(movementLogs.count) invalidPurpose=\(invalidPurposes.count) encounterOutcomes=\(encounterCounts)"
  )
  if seed == 314, completedAmbushes > 0 {
    for step in ["fear.startle", "flee:run", "fear.cower.in", "fear.cower.loop", "fear.cower.out"] {
      #expect(ambushChain.contains(step))
    }
    #expect(ambushChain.contains { $0.hasPrefix("chase:actor:") })
  }
  #expect(invalidMovement == 0)
  #expect(unloggedMoves == 0)
  #expect(purposeCounts["user", default: 0] == 0)  // this world issues no user-directed move
  #expect(invalidPurposes.isEmpty)
}
