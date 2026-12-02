import Body
import Core
import Foundation
import PetPackKit
import Testing

@testable import Mind
@testable import RuntimeAdapters

private let testArea = WorldRect(minX: 0, minY: 0, maxX: 1400, maxY: 800)
@Test @MainActor func preservePoseCancellationRemovesOnlyThatActorsOldCommands() {
  var queue = [
    HostAction(command: .init(token: 1, actor: "a", action: .play(capability: "sleep", count: nil, duration: 900, until: nil))),
    HostAction(command: .init(token: 2, actor: "b", action: .pose("sleep"))),
  ]
  HostActionRunner.discardPendingActions(for: "a", queue: &queue)
  #expect(queue.map { $0.command.actor } == ["b"])
}

@Test @MainActor func realCatsCanReachBelowTopRowDesktopFolders() throws {
  let root = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"]))
  let available = WorldRect(minX: 0, minY: 75, maxX: 1920, maxY: 1050)
  let folders = [66.0, 178.0].map { x in
    WorldFolder(id: "top-\(x)", bounds: .init(minX: x - 32, minY: 1002, maxX: x + 32, maxY: 1066))
  }
  let snapshot = WorldSnapshot(available: available, frontWindow: nil, folders: folders, foldersAuthorized: true)
  for name in ["xiaodongxi", "xiashu"] {
    let packageRoot = root.appendingPathComponent("\(name).character")
    let package = try PackCodec.readCharacter(Data(contentsOf: packageRoot.appendingPathComponent("character.json"))).value
    var masks: [String: [AlphaMask]] = [:]
    for mask in package.masks { masks[mask.clip] = try MaskFile.decode(Data(contentsOf: packageRoot.appendingPathComponent(mask.file))) }
    let scale = 160 / package.body.sittingHeight
    for clip in ["walk", "stand_up", "sit_down", "lie_down", "wake_up", "idle", "sleep"] {
      if let frames = masks[clip] {
        let i = CharacterFootBounds.visibleInsets(character: package, masks: [clip: frames], scale: scale)
        print("FOLDER_TRANSIT_INSETS actor=\(name) clip=\(clip) left=\(i.left) right=\(i.right) top=\(i.top) bottom=\(i.bottom)")
      }
    }
    let inset = CharacterFootBounds.visibleInsets(character: package, masks: masks, scale: scale)
    let bounds = WorldRect(minX: available.minX + inset.left, minY: available.minY + inset.bottom,
                           maxX: available.maxX - inset.right, maxY: available.maxY - inset.top)
    let cat = try CharacterPresentationAdapter(package: package, root: packageRoot, masks: masks,
      bounds: bounds, origin: .init(x: 600, y: 400), destination: .init(x: 600, y: 400), demo: false)
    let actor = MindActor(id: name, tags: Set(package.tags),
      capabilities: Set(package.clips.flatMap(\.capabilities)), foot: cat.mover.foot,
      bodyLength: package.body.length * cat.scale, movementBounds: bounds,
      footprint: CharacterFootBounds.restingCollisionFootprint(package: package, scale: cat.scale, facing: .right),
      folderFootprints: cat.folderFootprints)
    let library = try ScriptLibrary.load(directory: URL(fileURLWithPath: "Resources/scripts"))
    for scriptName in ["folder_perch", "folder_nap"] {
      let scripts = library.scripts.filter { $0.id == scriptName }
      let engine = ScriptEngine(library: library, bounds: available, automatic: false)
      let coordinator = ObjectCoordinator(interval: 1, seed: 42)
      let claim = try #require(coordinator.selectAndReserve(now: 2, engine: engine, scripts: scripts,
        actors: [actor], eligible: [name], characters: [cat], snapshot: snapshot))
      #expect(claim.claim.place == .below)
      #expect(bounds.contains(claim.claim.foot))
      print("TOP_FOLDER actor=\(name) script=\(scriptName) foot=\(claim.claim.foot) bounds=\(bounds)")
    }
  }
}

@Test @MainActor func realCatsCanSafelyReachAndLeaveRightEdgeFolder() throws {
  let root = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"]))
  let available = WorldRect(minX: 0, minY: 75, maxX: 1920, maxY: 1050)
  let folder = WorldFolder(id: "right", bounds: .init(minX: 1822, minY: 866, maxX: 1886, maxY: 930))
  let snapshot = WorldSnapshot(available: available, frontWindow: nil, folders: [folder], foldersAuthorized: true)
  for name in ["xiaodongxi", "xiashu"] {
    let packageRoot = root.appendingPathComponent("\(name).character")
    let package = try PackCodec.readCharacter(Data(contentsOf: packageRoot.appendingPathComponent("character.json"))).value
    var masks: [String: [AlphaMask]] = [:]
    for mask in package.masks { masks[mask.clip] = try MaskFile.decode(Data(contentsOf: packageRoot.appendingPathComponent(mask.file))) }
    let scale = 160 / package.body.sittingHeight
    let inset = CharacterFootBounds.visibleInsets(character: package, masks: masks, scale: scale)
    let normal = WorldRect(minX: available.minX + inset.left, minY: available.minY + inset.bottom,
                           maxX: available.maxX - inset.right, maxY: available.maxY - inset.top)
    let cat = try CharacterPresentationAdapter(package: package, root: packageRoot, masks: masks,
      bounds: normal, origin: .init(x: 600, y: 400), destination: .init(x: 600, y: 400), demo: false)
    let actor = MindActor(id: name, tags: Set(package.tags),
      capabilities: Set(package.clips.flatMap(\.capabilities)), foot: cat.mover.foot,
      bodyLength: package.body.length * cat.scale, movementBounds: normal,
      footprint: CharacterFootBounds.restingCollisionFootprint(package: package, scale: cat.scale, facing: .right),
      folderFootprints: cat.folderFootprints)
    let library = try ScriptLibrary.load(directory: URL(fileURLWithPath: "Resources/scripts"))
    let scripts = library.scripts.filter { $0.id == "folder_beside" }
    let engine = ScriptEngine(library: library, bounds: available, automatic: false)
    let coordinator = ObjectCoordinator(interval: 1, seed: 42)
    let assigned = try #require(coordinator.selectAndReserve(now: 2, engine: engine, scripts: scripts,
      actors: [actor], eligible: [name], characters: [cat], snapshot: snapshot))
    #expect(assigned.claim.place == .left && !normal.contains(assigned.claim.foot))
    let transit = try #require(cat.controller.folderTransitBounds(available: available, sleeping: false))
    #expect(transit.contains(assigned.claim.foot))
    try cat.controller.beginFolderTransit(available: available, sleeping: false)
    try cat.mover.move(to: assigned.claim.foot)
    for _ in 0..<10000 where cat.mover.isMoving {
      _ = try cat.mover.tick()
      #expect(transit.contains(cat.mover.foot))
    }
    #expect(!cat.mover.isMoving)
    #expect(hypot(cat.mover.foot.x - assigned.claim.foot.x, cat.mover.foot.y - assigned.claim.foot.y) < 1)
    #expect(try !cat.controller.finishFolderTransitIfSafe())
    let safe = WorldPoint(x: min(normal.maxX, max(normal.minX, cat.mover.foot.x)),
                          y: min(normal.maxY, max(normal.minY, cat.mover.foot.y)))
    try cat.mover.move(to: safe)
    for _ in 0..<10000 where cat.mover.isMoving { _ = try cat.mover.tick() }
    #expect(try cat.controller.finishFolderTransitIfSafe())
    #expect(cat.bounds == normal)
    print("RIGHT_FOLDER actor=\(name) destination=\(assigned.claim.foot) normal=\(normal) transit=\(transit)")
  }
}
@Test @MainActor func realGroomingCyclesStayInsideConfiguredDuration() throws {
  let root = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"]))
  for name in ["xiashu", "xiaodongxi"] {
    let data = try Data(contentsOf: root.appendingPathComponent("\(name).character/character.json"))
    let package = try PackCodec.readCharacter(data).value
    let clip = try #require(package.clips.first { $0.capabilities.contains("selfcare") })
    let seconds = Double(clip.segments.reduce(0) { $0 + $1.frames }) / 24 / (clip.playbackRate ?? 1)
    for desired in stride(from: 15.0, through: 40.0, by: 0.25) {
      let cycles = try #require(HostActionRunner.groomingCycles(requested: desired, clipSeconds: seconds, range: 15...40))
      #expect(Double(cycles) * seconds >= 15)
      #expect(Double(cycles) * seconds <= 40)
    }
  }
}
@MainActor private func realCat(_ name: String, pose: String) throws -> CharacterPresentationAdapter
{
  let root = URL(
    fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"])
  )
  .appendingPathComponent(name + ".character")
  let package = try PackCodec.readCharacter(
    Data(contentsOf: root.appendingPathComponent("character.json"))
  ).value
  let foot = WorldPoint(x: 500, y: 200)
  let cat = try CharacterPresentationAdapter(
    package: package, root: root, masks: [:], bounds: testArea,
    origin: foot, destination: foot, demo: false)
  cat.mover = CharacterMover(
    character: package, pose: pose, foot: foot, facing: .right,
    displayScale: cat.scale, bounds: testArea)
  return cat
}
@MainActor private func step(
  _ cat: CharacterPresentationAdapter, _ runtime: HandlingRuntime, ticks: Int
) throws {
  for _ in 0..<ticks {
    _ = try cat.mover.tick()
    try runtime.advance()
  }
}
@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"] != nil))
@MainActor func realV2EveryPoseCanBeHandledAndReleased() throws {
  for name in ["xiashu", "xiaodongxi"] {
    let initial = try realCat(name, pose: "front")
    for pose in initial.package.poses {
      for mode: HandlingGesture.Kind in [.lift, .hold] {
        let cat = try realCat(name, pose: pose.name)
        let r = try HandlingRuntime(
          cat: cat, mode: mode, pointer: .init(x: 600, y: 300),
          at: 0, bounds: testArea, parameters: .init(), escapeRandomUnit: 1)
        try step(cat, r, ticks: 8)
        try r.release(at: 1)
        try step(cat, r, ticks: 48)
        #expect(r.finished, "\(name) \(pose.name) \(mode)")
      }
    }
  }
}
@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"] != nil))
@MainActor func interleavedLiftsFinishIndependently() throws {
  let a = try realCat("xiaodongxi", pose: "front")
  let b = try realCat("xiashu", pose: "front")
  let first = try HandlingRuntime(
    cat: a, mode: .lift, pointer: .init(x: 600, y: 300),
    at: 0, bounds: testArea, parameters: .init(), escapeRandomUnit: 1)
  try step(a, first, ticks: 8)
  try first.release(at: 8)
  try step(a, first, ticks: 3)
  let second = try HandlingRuntime(
    cat: b, mode: .lift, pointer: .init(x: 650, y: 300),
    at: 9, bounds: testArea, parameters: .init(), escapeRandomUnit: 1)
  try step(b, second, ticks: 8)
  try second.release(at: 10)
  for _ in 0..<48 {
    try step(a, first, ticks: 1)
    try step(b, second, ticks: 1)
  }
  #expect(first.finished)
  #expect(second.finished)
  // Replay the later 815.235 re-grab after the 756/764/765 interleaving.
  let third = try HandlingRuntime(
    cat: a, mode: .lift, pointer: .init(x: 620, y: 310),
    at: 815.235, bounds: testArea, parameters: .init(), escapeRandomUnit: 1)
  try step(a, third, ticks: 8)
  try third.release(at: 816)
  try step(a, third, ticks: 48)
  #expect(third.finished)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"] != nil))
@MainActor func realV2EveryClipCanBeInterruptedForHandling() throws {
  for name in ["xiashu", "xiaodongxi"] {
    let cat = try realCat(name, pose: "front")
    let foot = WorldPoint(x: 500, y: 200)
    for clip in cat.package.clips {
      for mode: HandlingGesture.Kind in [.lift, .hold] {
        cat.mover = CharacterMover(
          character: cat.package, pose: clip.fromPose, foot: foot,
          facing: .right, displayScale: cat.scale, bounds: testArea)
        try cat.mover.play(clip.id)
        let ticks = min(30, max(1, (clip.segments.first?.frames ?? 2) / 2))
        for _ in 0..<ticks { _ = try cat.mover.tick() }
        let r = try HandlingRuntime(
          cat: cat, mode: mode, pointer: .init(x: 600, y: 300),
          at: 0, bounds: testArea, parameters: .init(), escapeRandomUnit: 1)
        try step(cat, r, ticks: 8)
        try r.release(at: 1)
        try step(cat, r, ticks: 48)
        #expect(r.finished, "\(name) \(clip.id) \(mode)")
      }
    }
  }
}
@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"] != nil))
@MainActor func twoCatsOverlapDuringAllHandlingPhases() throws {
  for phase in ["in", "loop", "out"] {
    for bMode: HandlingGesture.Kind in [.lift, .hold] {
      for bFirst in [false, true] {
        let a = try realCat("xiaodongxi", pose: "front")
        let b = try realCat("xiashu", pose: "front")
        let ar = try HandlingRuntime(
          cat: a, mode: .lift, pointer: .init(x: 600, y: 300),
          at: 0, bounds: testArea, parameters: .init(), escapeRandomUnit: 1)
        if phase == "loop" || phase == "out" { try step(a, ar, ticks: 8) }
        if phase == "out" {
          try ar.release(at: 0.5)
          try step(a, ar, ticks: 2)
        }
        let br = try HandlingRuntime(
          cat: b, mode: bMode, pointer: .init(x: 700, y: 300),
          at: 1, bounds: testArea, parameters: .init(), escapeRandomUnit: 1)
        if bFirst {
          try br.release(at: 1.1)
          if phase != "out" { try ar.release(at: 1.2) }
        } else {
          if phase != "out" { try ar.release(at: 1.1) }
          try br.release(at: 1.2)
        }
        for _ in 0..<48 {
          try step(a, ar, ticks: 1)
          try step(b, br, ticks: 1)
        }
        #expect(ar.finished, "first phase=\(phase) bMode=\(bMode) bFirst=\(bFirst)")
        #expect(br.finished, "second phase=\(phase) bMode=\(bMode) bFirst=\(bFirst)")
      }
    }
  }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"] != nil))
@MainActor func regrabDuringOutroImmediatelyTakesOver() throws {
  let cat = try realCat("xiaodongxi", pose: "front")
  let initial = try HandlingRuntime(
    cat: cat, mode: .lift, pointer: .init(x: 600, y: 300),
    at: 0, bounds: testArea, parameters: .init(), escapeRandomUnit: 1)
  try step(cat, initial, ticks: 8)
  try initial.release(at: 1)
  try step(cat, initial, ticks: 3)
  let replacement = try HandlingRuntime(
    cat: cat, mode: .hold, pointer: .init(x: 700, y: 300),
    at: 1.2, bounds: testArea, parameters: .init(), escapeRandomUnit: 1)
  try step(cat, replacement, ticks: 8)
  try replacement.release(at: 2)
  try step(cat, replacement, ticks: 48)
  #expect(replacement.finished)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"] != nil))
@MainActor func everySingleActorScriptAndTransitionRejectsInterferenceWhileHeld() throws {
  let library = try ScriptLibrary.load(directory: URL(fileURLWithPath: "Resources/scripts"))
  let scripts = library.scripts.filter { $0.cast.count == 1 }
  #expect(!scripts.isEmpty)
  var combinations = 0
  for name in ["xiashu", "xiaodongxi"] {
    let cat = try realCat(name, pose: "front")
    let foot = WorldPoint(x: 500, y: 200)
    let caps = Set(cat.package.clips.flatMap(\.capabilities))
    let actor = MindActor(
      id: name, capabilities: caps, stateFlags: ["sitting"], foot: foot, bodyLength: 100)
    for clip in cat.package.clips {
      for script in scripts {
        for mode: HandlingGesture.Kind in [.lift, .hold] {
          cat.mover = CharacterMover(
            character: cat.package, pose: clip.fromPose, foot: foot,
            facing: .right, displayScale: cat.scale, bounds: testArea)
          try cat.mover.play(clip.id)
          let count = min(30, max(1, (clip.segments.first?.frames ?? 2) / 2))
          for _ in 0..<count { _ = try cat.mover.tick() }
          let engine = ScriptEngine(library: library, bounds: testArea, automatic: true)
          engine.start(script, actor, 0)
          #expect(engine.beginHandling(actor: name, at: 1))
          let r = try HandlingRuntime(
            cat: cat, mode: mode, pointer: .init(x: 600, y: 300),
            at: 1, bounds: testArea, parameters: .init(), escapeRandomUnit: 1)
          #expect(
            !engine.requestStartle(
              actor: actor, refuge: .init(x: 700, y: 300), fearIncrement: 0.5, at: 1.1))
          #expect(
            !engine.requestAttention(
              actor: actor, target: .init(x: 700, y: 300), source: "cursor", at: 1.1))
          #expect(
            !engine.requestFood(
              actor: actor, treat: 1, target: foot, gait: "walk", duration: 2, at: 1.1))
          #expect(!engine.requestToy(scriptID: "toy_ball", actor: actor, at: 1.1))
          engine.react(.tap(name), at: 1.1, actors: [actor])
          #expect(engine.isHandling(actor: name))
          try step(cat, r, ticks: 8)
          try r.release(at: 2)
          try step(cat, r, ticks: 48)
          #expect(r.finished, "\(name) \(script.id) \(clip.id) \(mode)")
          engine.endHandling(actor: name, lifted: mode == .lift, at: 4)
          #expect(!engine.isHandling(actor: name))
          _ = engine.tick(at: 4, actors: [actor])
          #expect(
            engine.reservations[name] != nil, "autonomy resumes: \(name) \(script.id) \(clip.id)")
          combinations += 1
        }
      }
    }
  }
  print("HANDLING_SCAN combinations=\(combinations) scripts=\(scripts.count)")
  #expect(combinations > 100)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"] != nil))
@MainActor func acceleratedOutroDecodesFirstMiddleAndTerminalFrames() throws {
  let root = URL(
    fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"])
  )
  .appendingPathComponent("xiaodongxi.character")
  let package = try PackCodec.readCharacter(
    Data(contentsOf: root.appendingPathComponent("character.json"))
  ).value
  var masks: [String: [AlphaMask]] = [:]
  for mask in package.masks {
    masks[mask.clip] = try MaskFile.decode(Data(contentsOf: root.appendingPathComponent(mask.file)))
  }
  let foot = WorldPoint(x: 500, y: 200)
  let cat = try CharacterPresentationAdapter(
    package: package, root: root, masks: masks,
    bounds: testArea, origin: foot, destination: foot, demo: false)
  let runtime = try HandlingRuntime(
    cat: cat, mode: .lift, pointer: .init(x: 600, y: 300),
    at: 0, bounds: testArea, parameters: .init(), escapeRandomUnit: 1, requirePresentation: true)
  var entryIndices: [Int] = []
  for _ in 0..<18 {
    _ = try cat.tick(steps: 1)
    try runtime.advance()
    if let ref = cat.lastPresentation?.frame, ref.clip == "pickup_sit",
      entryIndices.last != ref.frame
    {
      entryIndices.append(ref.frame)
    }
    Thread.sleep(forTimeInterval: 1.0 / 24)
  }
  let entryClip = try #require(package.clips.first { $0.id == "pickup_sit" })
  #expect(entryIndices.first == 0)
  #expect(entryIndices.last == (entryClip.segments.last?.frames ?? 0) - 1)
  #expect(entryIndices.count >= 3)
  try runtime.release(at: 1)
  var indices: [Int] = []
  for _ in 0..<72 {
    _ = try cat.tick(steps: 1)
    try runtime.advance()
    if let ref = cat.lastPresentation?.frame, ref.clip == "land", indices.last != ref.frame {
      indices.append(ref.frame)
    }
    if runtime.finished, let outro = runtime.completedOutro,
      cat.handlingTerminalDisplayed(clip: outro)
    {
      break
    }
    Thread.sleep(forTimeInterval: 1.0 / 24)
  }
  let clip = try #require(package.clips.first { $0.id == "land" })
  #expect(indices.first == 0)
  #expect(indices.last == (clip.segments.last?.frames ?? 0) - 1)
  #expect(indices.count >= 3)
  #expect(runtime.finished)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"] != nil))
@MainActor func activeStartleAndStrikeUseImmediateLoopFallback() throws {
  let cat = try realCat("xiaodongxi", pose: "front")
  for (clipID, pose) in [("startle", "front"), ("bat", "side")] {
    let actual = HandlingClipSelector.select(
      character: cat.package, pose: pose, mode: .lift, activeClip: clipID)
    #expect(actual == .animated(intro: "dangle", loop: "dangle", outro: "land", fadeToRest: true))
  }
  let idle = HandlingClipSelector.select(
    character: cat.package, pose: "front", mode: .lift, activeClip: "idle")
  #expect(idle == .animated(intro: "pickup_sit", loop: "dangle", outro: "land", fadeToRest: false))
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"] != nil))
@MainActor func handledCatFollowsGlobalPointerAndLandsInDestinationBounds() throws {
  for kind: HandlingGesture.Kind in [.lift, .hold] {
    let cat = try realCat("xiaodongxi", pose: "front")
    let runtime = try HandlingRuntime(
      cat: cat, mode: kind, pointer: .init(x: 600, y: 300), at: 0,
      bounds: testArea, parameters: .init(), escapeRandomUnit: 1)
    _ = try runtime.move(pointer: .init(x: 600, y: 300), at: 0.1)
    let destination = WorldRect(minX: 1400, minY: 0, maxX: 2400, maxY: 800)
    try cat.mover.updateGeometry(displayScale: cat.scale, bounds: destination)
    runtime.updateBounds(destination)
    let pointer = WorldPoint(x: 1410, y: 300)
    _ = try runtime.move(pointer: pointer, at: 0.2)
    #expect(hypot(runtime.gripPosition.x - pointer.x, runtime.gripPosition.y - pointer.y) < 0.001)
    try runtime.release(at: 0.3)
    #expect(destination.contains(cat.mover.foot))
    try step(cat, runtime, ticks: 60)
    #expect(runtime.finished)
  }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"] != nil))
@MainActor func realCursorStalkSteepRouteRunsThroughMindHostAndBody() throws {
  let cat = try realCat("xiashu", pose: "front")
  let defaults = try JSONDecoder().decode(
    [String: PackJSON].self,
    from: Data(contentsOf: URL(fileURLWithPath: "Resources/config/needs-default.json")))
  var needs = NeedsState(parameters: try NeedsParameters.fromPersonality(defaults))
  needs.play = 0.8
  var actor = MindActor(
    id: cat.package.id, capabilities: Set(cat.package.clips.flatMap(\.capabilities)),
    stateFlags: ["sitting"], foot: cat.mover.foot, bodyLength: 100,
    movementBounds: testArea, facing: cat.mover.facing, needs: needs)
  let engine = ScriptEngine(
    library: .init(scripts: [], issues: []), bounds: testArea, automatic: false)
  #expect(engine.requestCursorStalk(actor: actor, target: .init(x: 800, y: 500), at: 0))
  var queue: [HostAction] = [], hearts: [String: Double] = [:], zzz: [String: Double] = [:]
  var errors: [String] = [], clips: Set<String> = []
  for tick in 0..<24 * 180 {
    let now = Double(tick) / 24
    actor.foot = cat.mover.foot
    actor.facing = cat.mover.facing
    if tick % 6 == 0 { queue += engine.tick(at: now, actors: [actor]).map { HostAction(command: $0) } }
    _ = HostActionRunner.process(
      queue: &queue, engine: engine, now: now, cats: [cat], toys: nil, food: nil,
      foodBounds: nil, foodSlideSeconds: 1, toyCoordinator: ToyCoordinator(), petting: [],
      hearts: &hearts, zzz: &zzz, trace: false, onRelocation: { _ in },
      log: { _ in }, onActorError: { _, error in errors.append(String(describing: error)) })
    if let frame = try cat.mover.tick() { clips.insert(frame.current.clip) }
    if engine.history.contains(where: { $0.script == "__cursor_stalk_xiashu" && $0.event == "complete" }) {
      break
    }
  }
  #expect(errors.isEmpty)
  #expect(clips.contains("stalk_in") && clips.contains("stalk") && clips.contains("ambush"))
  #expect(engine.history.contains { $0.script == "__cursor_stalk_xiashu" && $0.event == "complete" })
  #expect(cat.mover.facing == .right)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"] != nil))
@MainActor func socialArrivalEstimateWorksWhileOneCatIsStalking() throws {
  let a = try realCat("xiaodongxi", pose: "front")
  let b = try realCat("xiashu", pose: "crouch")
  a.mover = CharacterMover(character: a.package, pose: "front", foot: .init(x: 350, y: 400),
    facing: .right, displayScale: a.scale, bounds: testArea)
  b.mover = CharacterMover(character: b.package, pose: "crouch", foot: .init(x: 900, y: 400),
    facing: .right, displayScale: b.scale, bounds: testArea)
  try b.mover.move(to: .init(x: 1250, y: 400), gait: "stalk", speedBodiesPerSecond: 0.3)
  for _ in 0..<500 {
    let frame = try b.mover.tick()
    if frame?.current.clip == "stalk" && frame?.current.segment == "loop" { break }
  }
  #expect(b.mover.scheduler.activeClip == "stalk")
  let root = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"]))
  let pair = try PackCodec.readPair(Data(contentsOf: root.appendingPathComponent(
    "xiaodongxi+xiashu.pair/pair.json"))).value
  let library = try ScriptLibrary.load(directory: URL(fileURLWithPath: "Resources/scripts"))
  let script = try #require(library.scripts.first { $0.id == "play_fight" })
  let cast = ["a": "xiaodongxi", "b": "xiashu"]
  let plan = try #require(SocialPlan.make(script: script, cast: cast, cats: [a, b], pair: pair, bounds: testArea))
  let estimates = try #require(plan.arrivalEstimates(script: script, cats: [a, b]))
  #expect((estimates["xiashu"] ?? 0) > 0)
  #expect(b.mover.scheduler.activeClip == "stalk") // estimation never mutates the live cat
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"] != nil))
func realCharacterRhythmParametersValidateAndRejectBadRanges() throws {
  let root = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MYCATS_N3_PACKS"]))
  let data = try Data(contentsOf: root.appendingPathComponent("xiashu.character/character.json"))
  var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
  var personality = try #require(json["personality"] as? [String: Any])
  personality["groom"] = ["durationSec": [40, 15], "intervalMin": [8, 15]]
  json["personality"] = personality
  let invalid = try JSONSerialization.data(withJSONObject: json)
  do {
    _ = try PackCodec.readCharacter(invalid)
    Issue.record("reversed grooming duration accepted")
  } catch {
    #expect(String(describing: error).contains("personality.groom.durationSec"))
  }
  let decoded = try PackCodec.readCharacter(data)
  #expect(decoded.value.personalityV2?["groom"] != nil)
  #expect(decoded.value.personalityV2?["sleep"] != nil)
}
