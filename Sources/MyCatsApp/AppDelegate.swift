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

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
  var statusItem: NSStatusItem?, stage: StageWindow?, displayLink: CADisplayLink?,
    safetyTimer: Timer?, backgroundTimer: Timer?, background: NSWindow?
  /// Passive surfaces for displays other than the currently selected one.
  /// The existing displayLink remains the sole source of animation ticks.
  var secondaryStages: [UInt32: StageWindow] = [:]
  var displayMembership = DisplayMembership()
  var cachedDisplayLayout: DisplayLayout?
  var priorDisplayAreas: [UInt32: DisplayArea] = [:]
  var pointerCaptureDisplayID: UInt32?
  var previousLureDisplayID: UInt32?
  var displayHeartbeat = DisplayHeartbeat(now: ProcessInfo.processInfo.systemUptime)
  var displayFallback = DisplayFallbackTracker()
  var lastDisplayEvent: (reason: String, time: Double)?
  var lastWatchdogTime: Double?
  var displayWatchdog: Timer?, displayGeometry: DisplayGeometry?
  var screenObservers: [NSObjectProtocol] = [], workspaceObservers: [NSObjectProtocol] = []
  var displayWarning: String?
  var sessionLifecycle = SessionLifecycle()
  var sleepPauseStarted: Double?
  var distributedSessionObservers: [NSObjectProtocol] = []
  var sessionPollTimer: Timer?
  var lockScreenLayer: LockScreenLayer?
  var retiredLockWindows: [UInt32: StageWindow] = [:]
  var pendingDesktopFrames: Set<UInt32> = []
  var desktopOrderBaseline: [UInt32: [UInt32: Bool]] = [:]
  var desktopRestoreGeneration = 0
  #if MYCATS_TEST_DRIVER
    var sessionTestOverride = false
  #endif
  let preferenceStore = PreferencesStore()
  var preferences = AppPreferences(), settingsWindow: SettingsWindowController?,
    importWindow: ImportWindowController?
  var appDirectories: AppDirectories {
    if args.contains("--debug"), let index = args.firstIndex(of: "--data-dir"),
      index + 1 < args.count
    {
      return AppDirectories(root: URL(fileURLWithPath: args[index + 1], isDirectory: true))
    }
    return .standard
  }
  var importRunning = false, legacyPackages = false, forceRedraw = false, configURL: URL?,
    builtinScripts: URL?
  var redrawReasons: Set<String> = []
  var renderDiagnostics = RenderDiagnostics()
  var priorSubmissions = 0, priorRopeSteps = 0, priorGroundSteps = 0, priorGroundSimulation = 0
  func requestRedraw(_ reason: String) {
    forceRedraw = true
    redrawReasons.insert(reason)
  }
  func recordRenderDiagnostics(at now: Double, reasons: Set<String>, displayCallback: Bool) {
    let submissions = stage?.totalSubmissions ?? 0
    let rope = toys?.ropePhysicsSteps ?? 0
    let ground = toys?.groundPhysicsSteps ?? 0
    let groundSimulation = toys?.groundSimulationSteps ?? 0
    let submitted = submissions > priorSubmissions
    let ropeDelta = rope >= priorRopeSteps ? rope - priorRopeSteps : rope
    let groundDelta = ground >= priorGroundSteps ? ground - priorGroundSteps : ground
    let groundSimulationDelta =
      groundSimulation >= priorGroundSimulation
      ? groundSimulation - priorGroundSimulation : groundSimulation
    priorSubmissions = submissions
    priorRopeSteps = rope
    priorGroundSteps = ground
    priorGroundSimulation = groundSimulation
    if let report = renderDiagnostics.record(
      at: now, submitted: submitted, reasons: reasons, displayCallback: displayCallback,
      ropePhysicsSteps: ropeDelta, groundPhysicsSteps: groundDelta,
      groundSimulationSteps: groundSimulationDelta, layerTotals: stage?.layerChangeCounts ?? [:])
    {
      let causes = report.causes.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(
        separator: ",")
      let layers = report.layerChanges.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
        .joined(separator: ",")
      log(
        "RENDER_METRICS seconds=\(String(format: "%.3f", report.duration)) commits_per_second=\(report.submissions) display_callbacks_per_second=\(report.displayCallbacks) watchdog_callbacks_per_second=\(report.watchdogCallbacks) suspended_world_60hz_steps_per_second=\(report.ropePhysicsSteps) ground_box2d_steps_per_second=\(report.groundPhysicsSteps) ground_simulation_steps_per_second=\(report.groundSimulationSteps) commit_causes={\(causes)} layer_changes={\(layers)} geometry=\(stage?.diagnosticGeometry ?? "unavailable")"
      )
    }
  }

  var pendingPackageReloads: Set<URL> = [], lastPackageRetry = 0.0
  var pendingHiddenCharacters: Set<String> = []
  var activityToken: NSObjectProtocol?, pausedAt: Double?, pauseItem: NSMenuItem?,
    pauseTestTimer: Timer?, resumeTestTimer: Timer?
  var cats: [CharacterPresentationAdapter] = [], lastSprites: [String: StageSprite] = [:],
    publishedRefs: [String: FrameReference] = [:], clock = SharedFrameClock()
  var bridge: StageBridge?, publisher: FramePublisher?
  var frameCount = 0, lastFPS = 0, lastCPU = 0.0,
    lastSample = ProcessInfo.processInfo.systemUptime, lastCPUTime = 0.0
  var debug = false, selftestDone = false
  var engine: ScriptEngine?, gesture = GestureRecognizer(), petting: Set<String> = []
  var handlingGesture = HandlingGesture()
  var handlingPressActor: String?
  var handlingWaitsForChain = false
  var pendingHandling: (actor: String, mode: HandlingGesture.Kind)?
  var handlingRuntimes: [String: HandlingRuntime] = [:]
  var pendingHandlingTerminalFrames: [String: FrameReference] = [:]
  var handlingParameters = HandlingMotion.Parameters()
  var manualHoldActors: Set<String> = []
  var standingWait = StandingWait()
  var interestTracker = InterestTracker()
  struct InterestEpisode {
    let target: InterestTracker.Target
    var observedReservation = false
  }
  var interestEpisodes: [String: InterestEpisode] = [:]
  var quickBar = QuickActionBar()
  var lastTracedQuickButtons: [StageQuickButton] = []
  var lastScreenHitTrace = 0.0
  var quickLastPointer: (point: WorldPoint, time: Double)?
  struct QuickPress {
    let actor: String, symbol: String, start: WorldPoint
    var draggedTreat: Int?
    var dragged = false
  }
  var quickPress: QuickPress?
  var draggedPlacedTreat: (id: Int, offset: WorldPoint)?
  #if MYCATS_TEST_DRIVER
    var lastSafetyIconsSample = -Double.infinity
    var safetyIconsInFlight = false
    var lastTracedFoodBounds: [String: WorldRect] = [:]
  #endif
  var toys: ToyRuntime?
  var food: FoodRuntime?
  var foodCoordinator = FoodCoordinator()
  var foodBehavior = FoodBehaviorConfig()
  var debugLandingCandidates: [String: [WorldPoint]] = [:]
  let toyCoordinator = ToyCoordinator()
  var attentionCoordinators: [UInt32: AttentionCoordinator] = [:]
  var cursorStalkCoordinator = CursorStalkCoordinator()
  var parkourRuns: [String: ParkourRuntime] = [:]
  var parkourSchedule = ParkourSchedule(seed: UInt64.random(in: 1...UInt64.max))
  var fearCoordinators: [String: FearCoordinator] = [:]
  var fearLastMouse: (point: WorldPoint, time: Double, hit: String?)?
  var fearLastBallHeight: Double?
  var lastToyTrace = 0.0
  var worldSensor: WorldSensor?, worldSnapshot: WorldSnapshot?
  var objectCoordinators: [UInt32: ObjectCoordinator] = [:]
  var objectCoordinatorConfig: (interval: Double, seed: UInt64)?
  var objectScripts: [ScriptDefinition] = []
  struct ObjectBehavior: Decodable { let format: String, checkIntervalSeconds: Double }
  var socialScripts: [ScriptDefinition] = [], socialCoordinator: SocialCoordinator?,
    pairPlayer: PairPlayer?
  var debugHarness = DebugHarness(arguments: CommandLine.arguments)
  var joint: SocialCoordinator.JointSession? { socialCoordinator?.joint }
  let jointRenderer = JointRenderer()
  var cachedPairDisplay: JointRenderer.Display?

  var movementTraces: [String: MovementTrace] = [:]
  var movementTraceEndedAt: [String: Double] = [:]
  var actionQueue: [HostAction] = [], engineLogIndex = 0
  var engineStart = 0.0
  var needsConfigAttempted: Set<String> = []
  var defaultNeedsPersonality: [String: PackJSON] = [:]
  var aloneDistanceBodies = 4.0
  var lastNeedsLog: [String: Double] = [:]
  var previousNeedsMouse: NSPoint?
  var needsMouseMovedAt = -Double.infinity
  var heartUntil: [String: Double] = [:], zzzUntil: [String: Double] = [:]
  var args: [String] { debugHarness.arguments }
  lazy var rollingLog = RollingFileLogger(
    directory: args.contains("--debug") && args.contains("--data-dir")
      ? appDirectories.root.appendingPathComponent("logs", isDirectory: true)
      : RollingFileLogger.standardDirectory)
  func log(_ message: String) {
    let text =
      "\(Date().ISO8601Format()) \(message) mono=\(String(format:"%.6f",ProcessInfo.processInfo.systemUptime))\n"
    FileHandle.standardOutput.write(Data(text.utf8))
    do { try rollingLog.append(text) } catch {
      FileHandle.standardError.write(Data("MyCats log failure: \(error)\n".utf8))
    }
  }
  func applicationDidFinishLaunching(_ notification: Notification) {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    item.button?.image = NSImage(
      systemSymbolName: "pawprint.fill", accessibilityDescription: "我家的猫")
    let menu = NSMenu()
    let pause = NSMenuItem(title: "全部暂停", action: #selector(togglePause(_:)), keyEquivalent: "p")
    menu.addItem(pause)
    pauseItem = pause
    menu.addItem(withTitle: "导入素材或剧本…", action: #selector(chooseImport), keyEquivalent: "i")
    menu.addItem(withTitle: "显示调试信息", action: #selector(toggleDebug(_:)), keyEquivalent: "d")
    menu.addItem(withTitle: "设置…", action: #selector(showSettings), keyEquivalent: ",")
    menu.addItem(withTitle: "放出毛线球", action: #selector(releaseBall), keyEquivalent: "")
    menu.addItem(withTitle: "收起毛线球", action: #selector(putBallAway), keyEquivalent: "")
    menu.addItem(withTitle: "拿起逗猫棒", action: #selector(takeWand), keyEquivalent: "")
    menu.addItem(withTitle: "放下逗猫棒", action: #selector(putWandAway), keyEquivalent: "")
    menu.addItem(
      withTitle: "退出", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    item.menu = menu
    statusItem = item
    do { preferences = try preferenceStore.load() } catch { log("M8 preferences error: \(error)") }
    do {
      try start()
      rebuildStatusMenu()
      if args.contains("--trace-status-item") {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
          guard let self else { return }
          if let frame = self.statusItem?.button?.window?.frame {
            self.log("TEST status item screen frame=\(frame)")
          } else {
            self.log("TEST status item screen frame unavailable")
          }
        }
      }
    } catch {
      log("启动失败：\(error)")
      NSApp.terminate(nil)
    }
  }
  func applicationWillTerminate(_ notification: Notification) {
    sessionPollTimer?.invalidate()
    sessionPollTimer = nil
    displayLink?.invalidate()
    displayLink = nil
    displayWatchdog?.invalidate()
    displayWatchdog = nil
    for token in screenObservers { NotificationCenter.default.removeObserver(token) }
    for token in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(token) }
    for token in distributedSessionObservers { DistributedNotificationCenter.default().removeObserver(token) }
    distributedSessionObservers.removeAll()
    screenObservers.removeAll()
    workspaceObservers.removeAll()
    safetyTimer?.invalidate()
    backgroundTimer?.invalidate()
    pauseTestTimer?.invalidate()
    resumeTestTimer?.invalidate()
    if let token = activityToken {
      ProcessInfo.processInfo.endActivity(token)
      activityToken = nil
    }
    worldSensor?.stop()
    worldSensor = nil
    cats.forEach { $0.provider.close() }
    pairPlayer?.provider.close()
    for cat in cats {
      let m = cat.decoder.metrics
      log(
        String(
          format:
            "VT-METRICS %@ callbacks=%d callback_ms_p50=%.3f p95=%.3f max=%.3f calls=%d call_ms_p95=%.3f main=%d",
          cat.package.id, m.callbacks, m.callbackP50, m.callbackP95, m.callbackMax, m.calls,
          m.callP95, m.mainThreadCalls))
    }
    if let player = pairPlayer {
      let m = player.decoder.metrics
      log(
        String(
          format: "VT-METRICS pair=%@ sessions=%d callbacks=%d p95=%.3f main=%d", player.package.id,
          player.decoder.sessionCreations, m.callbacks, m.callbackP95, m.mainThreadCalls))
    }
    if let m = stage?.drawableStats {
      log(
        String(format: "DRAWABLE-METRICS count=%d wait_ms_p95=%.3f max=%.3f", m.count, m.p95, m.max)
      )
    }
    if let rates = stage?.submissionsPerSecond {
      for (second, count) in rates.enumerated() { log("SUBMITS second=\(second) count=\(count)") }
    }
    stage?.close()
    for secondary in secondaryStages.values { secondary.close() }
    secondaryStages.removeAll()
    background?.close()
    log(
      "M3 stopped sessions="
        + cats.map { "\($0.package.id):\($0.decoder.sessionCreations)" }.joined(separator: ","))
  }
}
