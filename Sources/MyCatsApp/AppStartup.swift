import AppKit
import Body
import Core
import CoreVideo
import Darwin
import Foundation
import Mind
import PetPackKit
import Physics
import RuntimeAdapters
import Sense
import Stage

@MainActor extension AppDelegate {
  func start() throws {
    guard let screen = DisplaySelector.select(preferred: preferences.preferredDisplayID) else {
      throw StageDecodeError.message("no usable screen")
    }
    if args.contains("--data-dir") && !args.contains("--debug") {
      throw StageDecodeError.message("--data-dir requires --debug")
    }
    try appDirectories.create()
    if !args.contains("--packs"),
      let bundled = Bundle.main.resourceURL?.appendingPathComponent("BuiltinPacks"),
      FileManager.default.fileExists(atPath: bundled.path)
    {
      do {
        let result = try BuiltinPackInstaller.upgrade(from: bundled, into: appDirectories)
        log(
          "M10 builtin upgrade installed=\(result.installed) replaced=\(result.replaced) backup=\(result.backup?.path ?? "none")"
        )
      } catch {
        log("ERROR builtin pack upgrade failed; retaining installed packs: \(error)")
        setDisplayWarning("自带内容升级失败，继续使用已有内容：\(error)")
      }
    }
    let root: URL
    if let i = args.firstIndex(of: "--packs"), i + 1 < args.count {
      root = URL(fileURLWithPath: args[i + 1], isDirectory: true)
      legacyPackages = true
    } else {
      root = appDirectories.root
    }
    let characterRoot = legacyPackages ? root : appDirectories.characters
    let pairRoot = legacyPackages ? root : appDirectories.pairs
    let toyRoot = legacyPackages ? root : appDirectories.toys
    let dirs = try FileManager.default.contentsOfDirectory(
      at: characterRoot, includingPropertiesForKeys: nil
    ).filter { $0.pathExtension == "character" }.sorted {
      $0.lastPathComponent < $1.lastPathComponent
    }
    let stage = try StageWindow(screen: screen)
    self.stage = stage
    if args.contains("--debug") && args.contains("--handling-trace") {
      stage.onInputTrace = { [weak self] message in self?.log("N4 input-trace " + message) }
    }
    if args.contains("--demo-background") {
      let window = NSWindow(
        contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.backgroundColor = NSColor(calibratedWhite: 0.22, alpha: 1)
      window.level = args.contains("--demo-background-top") ? .statusBar : .floating
      window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
      window.orderFrontRegardless()
      background = window
      if let index = args.firstIndex(of: "--background-seconds"), index + 1 < args.count,
        let seconds = Double(args[index + 1]), seconds > 0
      {
        backgroundTimer = Timer.scheduledTimer(
          timeInterval: seconds, target: self, selector: #selector(closeBackground), userInfo: nil,
          repeats: false)
      }
    }
    let visible = stage.available
    let bundledConfig = Bundle.main.resourceURL?.appendingPathComponent("config/toy-display.json")
    let sourceConfig = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
      .appendingPathComponent("Resources/config/toy-display.json")
    let configURL =
      (bundledConfig != nil && FileManager.default.fileExists(atPath: bundledConfig!.path))
      ? bundledConfig! : sourceConfig
    self.configURL = configURL
    do {
      let path = configURL.deletingLastPathComponent().appendingPathComponent("handling.json")
      handlingParameters = try JSONDecoder().decode(
        HandlingMotion.Parameters.self, from: Data(contentsOf: path))
    } catch { log("N4 handling config unavailable; using defaults: \(error)") }
    do {
      let data = try Data(
        contentsOf: configURL.deletingLastPathComponent().appendingPathComponent("food.json"))
      let config = try JSONDecoder().decode(FoodBehaviorConfig.self, from: data)
      guard config.validate() else {
        throw StageDecodeError.message("invalid food behavior config")
      }
      foodBehavior = config
    } catch { log("N4 food config unavailable; using defaults: \(error)") }
    do {
      toys = try ToyRuntime(
        root: toyRoot, bounds: visible, configURL: configURL, log: { [weak self] in self?.log($0) })
    } catch { log("M6 toy packages unavailable: \(error)") }
    var foodRoots = [toyRoot]
    if let resources = Bundle.main.resourceURL {
      foodRoots.append(resources.appendingPathComponent("BuiltinPacks/toys", isDirectory: true))
    }
    if let foodRoot = FoodRuntime.locate(in: foodRoots) {
      do {
        food = try FoodRuntime(packageRoot: foodRoot)
        log("N4 food package loaded from \(foodRoot.path)")
      } catch {
        food = nil
        log("N4 food unavailable, feeding disabled: \(error)")
      }
    } else {
      food = nil
      log("N4 food unavailable, feeding disabled: food package missing")
    }
    for (index, dir) in dirs.enumerated() {
      let pkg = try PackCodec.readCharacter(
        Data(contentsOf: dir.appendingPathComponent("character.json"))
      ).value
      log(
        "M10 character loaded id=\(pkg.id) format=\(pkg.format) quickActions=\(pkg.quickActions ?? [])"
      )
      guard pkg.poses.contains(where: { $0.purpose == .rest }) else {
        throw StageDecodeError.message("no rest pose")
      }
      let scale = preferences.size.sittingHeight / pkg.body.sittingHeight
      var masks: [String: [AlphaMask]] = [:]
      for mask in pkg.masks {
        masks[mask.clip] = try MaskFile.decode(
          Data(contentsOf: dir.appendingPathComponent(mask.file)))
      }
      let inset = CharacterFootBounds.visibleInsets(character: pkg, masks: masks, scale: scale)
      let bounds = WorldRect(
        minX: visible.minX + inset.left, minY: visible.minY + inset.bottom,
        maxX: visible.maxX - inset.right, maxY: visible.maxY - inset.top)
      log(
        String(
          format: "M7 mask bounds actor=%@ insets=(%.2f,%.2f,%.2f,%.2f)", pkg.id, inset.left,
          inset.right, inset.top, inset.bottom))
      let t = Double(index + 1) / Double(dirs.count + 1)
      let x = bounds.minX + (bounds.maxX - bounds.minX) * t
      let y =
        bounds.minY + (bounds.maxY - bounds.minY) * (args.contains("--m6-center") ? 0.55 : 0.28)
      var origin = WorldPoint(x: x, y: y)
      #if MYCATS_TEST_DRIVER
      if args.contains("--debug"), let i = args.firstIndex(of: "--test-cat-band"),
        i + 3 < args.count, let left = Double(args[i + 1]), let right = Double(args[i + 2]),
        let groundY = Double(args[i + 3]), left.isFinite, right.isFinite, groundY.isFinite,
        left <= right
      {
        let proposed = WorldPoint(x: left + (right - left) * t, y: groundY)
        guard bounds.contains(proposed) else { throw StageDecodeError.message("test cat position outside bounds") }
        origin = proposed
      }
      #endif
      let destination = WorldPoint(x: origin.x, y: min(bounds.maxY - 1, origin.y + 250))
      cats.append(
        try CharacterPresentationAdapter(
          package: pkg, root: dir, masks: masks, bounds: bounds, origin: origin,
          destination: destination, demo: args.contains("--demo"),
          sittingHeight: preferences.size.sittingHeight))
    }
    let pairDirs = try FileManager.default.contentsOfDirectory(
      at: pairRoot, includingPropertiesForKeys: nil
    ).filter { $0.pathExtension == "pair" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    for dir in pairDirs {
      let pkg = try PackCodec.readPair(Data(contentsOf: dir.appendingPathComponent("pair.json")))
        .value
      if Set(pkg.characters).isSubset(of: Set(cats.map { $0.package.id })) {
        pairPlayer = try PairPlayer(package: pkg, root: dir)
        break
      }
    }
    log(
      "M10 loaded roles=\(cats.map { $0.package.id }.joined(separator: ",")) pair=\(pairPlayer != nil) toys=\(toys != nil)"
    )
    if let id = DisplaySelector.id(screen) {
      for cat in cats { displayMembership.assign(cat.package.id, to: id) }
    }
    let bridge = StageBridge(window: stage)
    self.bridge = bridge
    if args.contains("--debug") && args.contains("--multiscreen-trace") {
      bridge.onDisplayPresent = { [weak self] id, actors in
        self?.log("SCREEN_PRESENT display=\(id) entities=\(actors.joined(separator: ","))")
      }
    }
    publisher = FramePublisher(stage: bridge)
    bridge.onEvent = { [weak self] event in self?.handleEvent(event) }
    stage.onEvent = { [weak self, weak bridge] event in
      guard let self, let id = self.displayGeometry?.id ?? DisplaySelector.id(screen) else {
        return
      }
      self.routeStageEvent(event, from: id, bridge: bridge)
    }
    if !args.contains("--demo") {
      let activity: ActivityLevel
      if let i = args.firstIndex(of: "--activity"), i + 1 < args.count {
        guard let parsed = ActivityLevel(rawValue: args[i + 1]) else {
          throw StageDecodeError.message("--activity must be low, medium or high")
        }
        activity = parsed
      } else {
        activity = ActivityLevel(rawValue: preferences.activity.rawValue) ?? .low
      }
      let bundled = Bundle.main.resourceURL?.appendingPathComponent("scripts", isDirectory: true)
      let source = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent("Resources/scripts", isDirectory: true)
      let scriptRoot =
        (bundled != nil && FileManager.default.fileExists(atPath: bundled!.path))
        ? bundled! : source
      builtinScripts = scriptRoot
      let userScripts = appDirectories.scripts
      let library = try ScriptLibrary.load(directories: [scriptRoot, userScripts])
      for issue in library.issues {
        log(
          "script \(issue.warning ? "warning":"error") \(issue.file):\(issue.path): \(issue.message)"
        )
      }
      guard !library.scripts.isEmpty else {
        throw StageDecodeError.message("no valid scripts at \(scriptRoot.path)")
      }
      let seed: UInt64
      if let i = args.firstIndex(of: "--seed"), i + 1 < args.count,
        let parsed = UInt64(args[i + 1]), parsed > 0
      {
        seed = parsed
      } else {
        seed = UInt64.random(in: 1...UInt64.max)
      }
      let defaultsURL = configURL.deletingLastPathComponent().appendingPathComponent(
        "needs-default.json")
      let defaultsData = try Data(contentsOf: defaultsURL)
      defaultNeedsPersonality = try JSONDecoder().decode(
        [String: PackJSON].self, from: defaultsData)
      aloneDistanceBodies = try JSONDecoder().decode(
        NeedsEnvironmentConfig.self, from: defaultsData
      ).aloneDistanceBodies
      socialScripts = library.scripts.filter {
        $0.kind == .social || $0.when.trigger == "encounter"
      }
      objectScripts = library.scripts.filter { $0.kind == .object }
      let objectURL = configURL.deletingLastPathComponent().appendingPathComponent(
        "object-behavior.json")
      let objectConfig = try JSONDecoder().decode(
        ObjectBehavior.self, from: Data(contentsOf: objectURL))
      guard objectConfig.format == "mycats.objects/1", objectConfig.checkIntervalSeconds > 0 else {
        throw StageDecodeError.message("invalid object behavior config")
      }
      objectCoordinatorConfig = (
        interval: debugHarness.objectProbeID == nil ? objectConfig.checkIntervalSeconds : 1,
        seed: seed
      )
      socialCoordinator = SocialCoordinator(seed: seed)
      socialCoordinator?.onStalkCompleted = { [weak self] attacker, victim in
        guard let self, let engine = self.engine,
          let attackerCat = self.visibleCats.first(where: { $0.package.id == attacker })
        else { return }
        let now = ProcessInfo.processInfo.systemUptime - self.engineStart
        let frightened = self.triggerFear(
          actor: victim, threat: .ambush(point: attackerCat.mover.foot), now: now)
        let actor = self.actorSnapshots().first(where: { $0.id == attacker })
        let chasing =
          actor.map { engine.requestAmbushChase(actor: $0, victim: victim, at: now) } ?? false
        self.log(
          "N5 ambush attacker=\(attacker) victim=\(victim) startle=\(frightened) chase=\(chasing)")
      }
      socialCoordinator?.onEncounter = { [weak self] message in self?.log("N3 encounter " + message)
      }
      socialCoordinator?.onEncounterDraw = { [weak self] draw in
        let weights = draw.candidates.map { c in
          String(
            format: "%@/base=%.6f/fresh=%.6f/jitter=%.6f/weight=%.6f",
            c.action == .custom ? "custom:" + (c.initiator ?? "?") : c.action.rawValue, c.base,
            c.freshness, c.perturbation, c.total)
        }.joined(separator: ",")
        self?.log(
          "N3 draw actors=\(draw.actors) chosen=\(draw.selected.action.rawValue) script=\(draw.selected.initiator ?? "-") weights=\(weights)"
        )
      }
      engine = ScriptEngine(
        library: library, activity: activity, bounds: visible, seed: seed,
        automatic: !args.contains("--reaction-test") && !args.contains("--trigger"))
      engine?.onSocialReady = { [weak self] script in
        MainActor.assumeIsolated {
          guard let self, let plan = self.socialCoordinator?.activePlan,
            let estimates = plan.arrivalEstimates(script: script, cats: self.cats)
          else { return nil }
          self.log(
            "M5 arrival refreshed script=\(script.id) estimateSec=\(estimates) timeoutSec=\(SocialTiming.arrivalTimeout(estimates: estimates) ?? 0)"
          )
          return estimates
        }
      }
      engineStart = ProcessInfo.processInfo.systemUptime
      engine?.landingControlSampleCount = debugHarness.relocationProbeCount > 0 ? 200 : 0
      engine?.onLandingDecision = { [weak self] decision in
        guard let self else { return }
        self.debugLandingCandidates[decision.actor] = decision.candidates
        guard self.debugHarness.relocationProbeCount > 0, decision.mode == "relocate" else {
          return
        }
        let window = decision.window
        let valid = window != nil
        self.debugHarness.relocationDecisionValid[decision.actor] = valid
        let identifier = window.map { "\($0.ownerPID):\($0.number)" } ?? "none"
        let bounds =
          window.map {
            String(
              format: "%.1f,%.1f,%.1f,%.1f", $0.bounds.minX, $0.bounds.minY, $0.bounds.maxX,
              $0.bounds.maxY)
          } ?? "none"
        let value = decision.overlap.map { String(format: "%.5f", $0) } ?? "NA"
        let mean =
          decision.controlSamples.isEmpty
          ? "NA"
          : String(
            format: "%.5f",
            decision.controlSamples.reduce(0, +) / Double(decision.controlSamples.count))
        let samples = decision.controlSamples.map { String(format: "%.5f", $0) }.joined(
          separator: ",")
        self.log(
          String(
            format:
              "M7 decision actor=%@ point=(%.2f,%.2f) window=%@ windowBounds=%@ valid=%@ overlap=%@ controlMean=%@ controlCount=%d controlSamples=%@",
            decision.actor, decision.point.x, decision.point.y, identifier, bounds,
            valid ? "true" : "false", value, mean, decision.controlSamples.count, samples))
      }
      log("M4 random seed=\(seed)")
    }
    if let i = args.firstIndex(of: "--test-sleep"), i + 1 < args.count {
      guard let cat = cats.first(where: { $0.package.id == args[i + 1] }) else {
        throw StageDecodeError.message("--test-sleep: unknown role")
      }
      try cat.mover.play("sleep")
    }
    #if MYCATS_TEST_DRIVER
      if let probe = debugHarness.handlingProbe {
        guard let cat = cats.first(where: { $0.package.id == probe.actor }) else {
          throw StageDecodeError.message("debug probe: actor not found")
        }
        let side = probe.state == "walk" || probe.state == "strike"
        let sleeping = probe.state == "sleep"
        let purpose: CharacterPose.Purpose = side ? .move : (sleeping ? .sleep : .rest)
        guard let pose = cat.package.poses.first(where: { $0.purpose == purpose }) else {
          throw StageDecodeError.message("debug probe: pose not found")
        }
        let foot = cat.mover.foot
        cat.mover = CharacterMover(
          character: cat.package, pose: pose.name, foot: foot,
          facing: .right, displayScale: cat.scale, bounds: cat.bounds)
        switch probe.state {
        case "idle": try cat.mover.play("idle")
        case "sleep": try cat.mover.play("sleep")
        case "walk":
          try cat.mover.move(to: .init(x: min(cat.bounds.maxX, foot.x + 600), y: foot.y))
        case "startle":
          guard
            let clip = cat.package.clips.first(where: {
              $0.fromPose == pose.name && $0.capabilities.contains("fear.startle")
            })
          else { throw StageDecodeError.message("debug probe: no startle clip") }
          try cat.mover.play(clip.id)
        case "strike":
          guard
            let clip = cat.package.clips.first(where: {
              $0.fromPose == pose.name && $0.capabilities.contains("play.strike.forward")
            })
          else { throw StageDecodeError.message("debug probe: no strike clip") }
          try cat.mover.play(clip.id)
        default: throw StageDecodeError.message("debug probe: unsupported state")
        }
        log("N4 PROBE forced actor=\(probe.actor) state=\(probe.state)")
      }
    #endif
    stage.show()
    let sensor = WorldSensor(
      available: visible,
      foldersEnabled: preferences.foldersEnabled && !args.contains("--no-folders"),
      displayID: preferences.preferredDisplayID)
    sensor.onDiagnostic = { [weak self] in self?.log("M7 \($0)") }
    sensor.onSnapshot = { [weak self] in self?.applyWorldSnapshot($0) }
    worldSensor = sensor
    sensor.start()
    #if MYCATS_TEST_DRIVER
      let showDebugOverlay = args.contains("--debug") && !args.contains("--test-no-debug-overlay")
    #else
      let showDebugOverlay = args.contains("--debug")
    #endif
    if showDebugOverlay {
      debug = true
      stage.debugEnabled = true
    }
    if args.contains("--test-ball") {
      try toys?.releaseBall(cats: visibleCats, sittingHeight: preferences.size.sittingHeight)
      if toys?.ballOut == true, let id = DisplaySelector.id(screen) {
        displayMembership.assign("toy.ball", to: id)
      }
      #if MYCATS_TEST_DRIVER
        if args.contains("--debug"), let i = args.firstIndex(of: "--test-ball-position"),
          i + 2 < args.count, let x = Double(args[i + 1]), let y = Double(args[i + 2]),
          let toys, let current = toys.target("ball") {
          let point = WorldPoint(x: x, y: y + 3 * toys.displayConfig.ballRadiusPoints)
          _ = try toys.pointerDown(id: "toy.ball", point: current.position, time: 0)
          try toys.pointerMove(point: point, time: 1)
          _ = try toys.pointerUp(point: point, time: 2)
          log("TEST ball staged ground=(\(x),\(y))")
        }
      #endif
    }
    if args.contains("--test-wand") {
      let p = NSEvent.mouseLocation
      try toys?.takeWand(mouse: WorldPoint(x: p.x, y: p.y))
    }
    activityToken = ProcessInfo.processInfo.beginActivity(
      options: .userInitiated, reason: "MyCats animation")
    startDisplayRecovery(screen: screen)
    startSessionEvents()
    #if MYCATS_TEST_DRIVER
      if args.contains("--debug") && (args.contains("--test-session-cycle") || args.contains("--test-session-performance")) {
        // Let the real unlocked-session poll capture a baseline before the
        // in-process fake lock takes over.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.75) { [weak self] in
          self?.sessionTestOverride = true
        }
        if args.contains("--test-session-interactions") {
          DispatchQueue.main.asyncAfter(deadline: .now() + 2.85) { [weak self] in
            guard let self, let cat = self.visibleCats.first else { return }
            let started = self.startHandling(
              actor: cat.package.id, mode: .lift, point: cat.mover.foot,
              time: ProcessInfo.processInfo.systemUptime)
            self.log("SESSION test handling started=\(started) actor=\(cat.package.id)")
          }
        }
        let events: [(Double, SessionLifecycle.Event)] = args.contains("--test-session-performance")
          ? [(3.0, .locked), (73.0, .unlocked)]
          : [(3.0, .locked), (7.0, .unlocked), (10.0, .displaySlept), (12.0, .displayWoke)]
        for (delay, event) in events {
          DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.applySessionEvent(event)
          }
        }
      }
    #endif
    if args.contains("--debug") && args.contains("--test-wand") && toys?.wandOut == true {
      for surface in allSurfaces().values {
        surface.setWandClickCapture(true)
        surface.setInputMonitoring(true)
      }
    }
    if args.contains("--verify-pause") {
      pauseTestTimer = Timer.scheduledTimer(
        timeInterval: 2, target: self, selector: #selector(testPause), userInfo: nil, repeats: false
      )
      resumeTestTimer = Timer.scheduledTimer(
        timeInterval: 4, target: self, selector: #selector(testResume), userInfo: nil,
        repeats: false)
    }
    if let index = args.firstIndex(of: "--duration"), index + 1 < args.count,
      let seconds = Double(args[index + 1]), seconds > 0
    {
      safetyTimer = Timer.scheduledTimer(
        timeInterval: seconds, target: self, selector: #selector(endSafetyRun), userInfo: nil,
        repeats: false)
    }
    log(
      "M3 started roles=\(cats.count) demo=\(args.contains("--demo")) sessions="
        + cats.map { "\($0.package.id):\($0.decoder.sessionCreations)" }.joined(separator: ","))
  }
}
