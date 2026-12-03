import AppKit
import Core
import Foundation
import QuartzCore

public struct StageQuickButton: Equatable, Sendable {
  public let actor: String
  public let symbol: String
  public let frame: WorldRect
  public let enabled: Bool
  public init(actor: String, symbol: String, frame: WorldRect, enabled: Bool) {
    self.actor = actor
    self.symbol = symbol
    self.frame = frame
    self.enabled = enabled
  }
}

public struct StageInterestBubble: Equatable, Sendable {
  public let actor: String, symbol: String
  public let center: WorldPoint
  public let interested: Bool
  public let opacity: Double
  public init(actor: String, symbol: String, center: WorldPoint, interested: Bool, opacity: Double) {
    self.actor = actor; self.symbol = symbol; self.center = center
    self.interested = interested; self.opacity = opacity
  }
}

enum ToyHit {
  static func circle(point: WorldPoint, center: WorldPoint, radius: Double) -> Bool {
    radius > 0 && hypot(point.x - center.x, point.y - center.y) <= radius
  }
}

@MainActor private final class CatPanel: NSPanel {
  var pressed: ((NSEvent) -> Void)?
  var released: ((NSEvent) -> Void)?
  var dragged: ((NSEvent) -> Void)?
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
  override func mouseDown(with event: NSEvent) { pressed?(event) }
  override func mouseUp(with event: NSEvent) { released?(event) }
  override func mouseDragged(with event: NSEvent) { dragged?(event) }
}

/// A single passive full-screen surface. It starts in click-through mode.
@MainActor public final class StageWindow: NSObject {
  private let panel: CatPanel
  var lockLayerWindow: NSWindow { panel }
  public var windowNumber: Int { panel.windowNumber }
  public var windowLevel: Int { panel.level.rawValue }
  private var surface: MetalSurface?
  private var nextFrameCompletion: (@Sendable (Bool) -> Void)?
  private var screenFrame: CGRect
  private var screenScale: CGFloat
  private var timer: Timer?
  private var sprites: [StageSprite] = []
  private var debugCandidates: [WorldPoint] = [], debugRoutes: [[WorldPoint]] = [],
    debugCollisions: [[WorldPoint]] = []
  private var pairHit: StageSprite?
  private var quickButtons: [StageQuickButton] = []
  private var quickLayers: [CALayer] = []
  private var interestBubbles: [StageInterestBubble] = []
  private var interestLayers: [CALayer] = []
  private var toySprites: [StageSprite] = []
  private var foodSprites: [StageSprite] = []
  private var pairGroundY: Double?
  private var ballHit: (id: String, center: WorldPoint, radius: Double)?
  private var captureWandClicks = false
  private struct PawGeometry: Equatable {
    let center: WorldPoint, radius: Double
  }
  private struct SweepGeometry: Equatable {
    let from: WorldPoint, to: WorldPoint
  }
  private struct EffectGeometry: Equatable {
    let id: String
    let rect: CGRect
    let heart: Bool
    let sleeping: Bool
  }
  private var ropeGate = OverlayUpdateGate<[WorldPoint]>(initial: [])
  private var pawGate = OverlayUpdateGate<[PawGeometry]>(initial: [])
  private var sweepGate = OverlayUpdateGate<[SweepGeometry]>(initial: [])
  private var folderGate = OverlayUpdateGate<[WorldRect]>(initial: [])
  private var effectGate = OverlayUpdateGate<[EffectGeometry]>(initial: [])
  public private(set) var layerChangeCounts: [String: Int] = [:]
  private func recordLayerChange(_ category: String) {
    layerChangeCounts[category, default: 0] += 1
  }
  private var hovered: String?
  private var mousePressed = false, paused = false, locked = false
  private var inputMonitoring = true
  public var isCapturingPointer: Bool { mousePressed }
  private let debugLayer = CAShapeLayer(), debugText = CATextLayer(), heartLayer = CAShapeLayer(),
    ropeLayer = CAShapeLayer(), pawLayer = CAShapeLayer(), pawSweepLayer = CAShapeLayer(),
    folderLayer = CAShapeLayer()
  private var sleepText: [String: CATextLayer] = [:]
  public private(set) var foregroundRevision: UInt64 = 0
  public var foregroundIDs: [String] { (toySprites + foodSprites).map(\.id) }
  public var hasForegroundSprites: Bool { !toySprites.isEmpty || !foodSprites.isEmpty }
  public var hasInteractiveContent: Bool { ballHit != nil || !foodSprites.isEmpty || captureWandClicks }
  public var hearts: Set<String> = [] {
    didSet { if hearts != oldValue { foregroundRevision &+= 1 } }
  }
  public var sleeping: Set<String> = [] {
    didSet { if sleeping != oldValue { foregroundRevision &+= 1 } }
  }
  public var onEvent: ((StageEvent) -> Void)?
  public var onInputTrace: ((String) -> Void)?
  public var debugEnabled = false {
    didSet {
      debugLayer.isHidden = !debugEnabled
      debugText.isHidden = !debugEnabled
      pawLayer.isHidden = !debugEnabled
      pawSweepLayer.isHidden = !debugEnabled
      folderLayer.isHidden = !debugEnabled
    }
  }
  public var debugSummary = ""
  public func afterNextFrameCompleted(_ callback: @escaping @Sendable (Bool) -> Void) {
    nextFrameCompletion = callback
  }
  public var drawableStats: (count: Int, p95: Double, max: Double) {
    surface?.drawableStats ?? (0, 0, 0)
  }
  public var submissionsPerSecond: [Int] { surface?.submissionsPerSecond ?? [] }
  public var totalSubmissions: Int { surface?.totalSubmissions ?? 0 }
  public var diagnosticGeometry: String {
    "screen=\(screenFrame) scale=\(screenScale) drawable=\(surface.map { String(describing: $0.layer.drawableSize) } ?? "unallocated")"
  }
  public private(set) var available: WorldRect
  public init(screen: NSScreen) throws {
    screenFrame = screen.frame
    screenScale = screen.backingScaleFactor
    let visible = screen.visibleFrame
    available = WorldRect(
      minX: visible.minX, minY: visible.minY, maxX: visible.maxX, maxY: visible.maxY)
    panel = CatPanel(
      contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: false)
    super.init()
    panel.isReleasedWhenClosed = false
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.ignoresMouseEvents = true
    panel.level = .statusBar
    panel.collectionBehavior = [
      .canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary,
    ]
    let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
    view.wantsLayer = true
    view.layer?.isOpaque = false
    debugLayer.fillColor = NSColor.clear.cgColor
    debugLayer.strokeColor = NSColor.systemYellow.cgColor
    debugLayer.lineWidth = 1
    debugText.foregroundColor = NSColor.white.cgColor
    debugText.backgroundColor = NSColor.black.withAlphaComponent(0.7).cgColor
    debugText.fontSize = 12
    debugText.contentsScale = screen.backingScaleFactor
    heartLayer.fillColor = NSColor.systemPink.cgColor
    view.layer?.addSublayer(heartLayer)
    ropeLayer.fillColor = NSColor.clear.cgColor
    ropeLayer.strokeColor = NSColor.darkGray.cgColor
    ropeLayer.lineWidth = 2
    ropeLayer.lineCap = .round
    view.layer?.addSublayer(ropeLayer)
    pawLayer.fillColor = NSColor.systemRed.withAlphaComponent(0.35).cgColor
    pawLayer.strokeColor = NSColor.systemRed.cgColor
    pawLayer.lineWidth = 1
    pawLayer.isHidden = true
    view.layer?.addSublayer(pawLayer)
    pawSweepLayer.fillColor = NSColor.clear.cgColor
    pawSweepLayer.strokeColor = NSColor.systemYellow.cgColor
    pawSweepLayer.lineWidth = 3
    pawSweepLayer.isHidden = true
    view.layer?.addSublayer(pawSweepLayer)
    folderLayer.fillColor = NSColor.clear.cgColor
    folderLayer.strokeColor = NSColor.systemRed.cgColor
    folderLayer.lineWidth = 2
    folderLayer.isHidden = true
    view.layer?.addSublayer(folderLayer)
    debugLayer.isHidden = true
    debugText.isHidden = true
    view.layer?.addSublayer(debugLayer)
    view.layer?.addSublayer(debugText)
    panel.contentView = view
    panel.pressed = { [weak self] event in self?.onDown(event) }
    panel.released = { [weak self] event in self?.onUp(event) }
    panel.dragged = { [weak self] in self?.onDrag($0) }
  }
  public func updateScreen(_ screen: NSScreen) {
    foregroundRevision &+= 1
    screenFrame = screen.frame
    screenScale = screen.backingScaleFactor
    ropeGate.invalidate()
    pawGate.invalidate()
    sweepGate.invalidate()
    folderGate.invalidate()
    effectGate.invalidate()
    let visible = screen.visibleFrame
    available = WorldRect(
      minX: visible.minX, minY: visible.minY, maxX: visible.maxX, maxY: visible.maxY)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    panel.setFrame(screen.frame, display: false)
    panel.contentView?.frame = NSRect(origin: .zero, size: screen.frame.size)
    surface?.updateScreen(size: screen.frame.size, scale: screen.backingScaleFactor)
    debugText.contentsScale = screen.backingScaleFactor
    CATransaction.commit()
  }
  public func setDebugGeometry(
    candidates: [WorldPoint], routes: [[WorldPoint]], collisions: [[WorldPoint]]
  ) {
    debugCandidates = candidates
    debugRoutes = routes
    debugCollisions = collisions
  }
  public func show(monitorInput: Bool = true) {
    inputMonitoring = monitorInput
    panel.orderFrontRegardless()
    if inputMonitoring { startInputTimer() }
  }
  private func startInputTimer() {
    guard timer == nil, !paused, !locked, inputMonitoring else { return }
    timer = Timer.scheduledTimer(
      timeInterval: 1.0 / 60, target: self, selector: #selector(checkMouse), userInfo: nil,
      repeats: true)
  }
  /// Empty displays remain click-through without an input polling timer.
  public func setInputMonitoring(_ enabled: Bool) {
    guard inputMonitoring != enabled else { return }
    inputMonitoring = enabled
    if enabled {
      startInputTimer()
    } else {
      timer?.invalidate()
      timer = nil
      panel.ignoresMouseEvents = true
    }
  }
  public func close() {
    timer?.invalidate()
    timer = nil
    panel.close()
    sprites = []
  }
  public func hideForInactiveSession() {
    timer?.invalidate()
    timer = nil
    panel.ignoresMouseEvents = true
    panel.orderOut(nil)
  }
  public func setPaused(_ value: Bool) {
    paused = value
    if value {
      timer?.invalidate()
      timer = nil
      mousePressed = false
      hovered = nil
      panel.ignoresMouseEvents = true
    } else {
      startInputTimer()
    }
  }
  /// A lock-screen surface must never receive or observe user input.
  public func setLocked(_ value: Bool) {
    locked = value
    panel.canBecomeVisibleWithoutLogin = value
    if value {
      timer?.invalidate()
      timer = nil
      mousePressed = false
      hovered = nil
      setQuickActionButtons([])
      panel.ignoresMouseEvents = true
    } else {
      startInputTimer()
    }
  }
  /// Quick actions are overlays above all sprites, outside each cat's mask.
  public func setQuickActionButtons(_ buttons: [StageQuickButton]) {
    guard buttons != quickButtons else { return }
    quickButtons = buttons
    recordLayerChange("quick")
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    quickLayers.forEach { $0.removeFromSuperlayer() }
    quickLayers.removeAll()
    for button in buttons {
      let shape = CAShapeLayer()
      shape.frame = CGRect(
        x: button.frame.minX - screenFrame.minX,
        y: button.frame.minY - screenFrame.minY,
        width: button.frame.maxX - button.frame.minX, height: button.frame.maxY - button.frame.minY)
      shape.path = CGPath(ellipseIn: shape.bounds, transform: nil)
      shape.fillColor = NSColor.white.withAlphaComponent(0.7).cgColor
      shape.opacity = button.enabled ? 1 : 0.4
      let label = CATextLayer()
      label.frame = CGRect(x: 0, y: 3, width: shape.bounds.width, height: 23)
      label.string = button.symbol
      label.fontSize = button.symbol == "放下" ? 11 : 18
      label.alignmentMode = .center
      label.contentsScale = panel.screen?.backingScaleFactor ?? 2
      shape.addSublayer(label)
      panel.contentView?.layer?.addSublayer(shape)
      quickLayers.append(shape)
    }
    CATransaction.commit()
  }
  /// Thought bubbles are decorative and never participate in hit testing.
  public func setInterestBubbles(_ bubbles: [StageInterestBubble]) {
    guard bubbles != interestBubbles else { return }
    interestBubbles = bubbles
    recordLayerChange("interest")
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    interestLayers.forEach { $0.removeFromSuperlayer() }
    interestLayers.removeAll()
    for bubble in bubbles {
      let root = CALayer()
      root.frame = CGRect(x: bubble.center.x - screenFrame.minX - 17,
                          y: bubble.center.y - screenFrame.minY - 17,
                          width: 34, height: 34)
      root.opacity = Float(min(1, max(0, bubble.opacity)))
      let cloud = CAShapeLayer()
      cloud.frame = root.bounds
      cloud.path = CGPath(ellipseIn: cloud.bounds, transform: nil)
      cloud.fillColor = NSColor.white.withAlphaComponent(0.7).cgColor
      root.addSublayer(cloud)
      let emoji = CATextLayer()
      emoji.frame = CGRect(x: bubble.interested ? 0 : -4, y: 5, width: 34, height: 24)
      emoji.string = bubble.symbol
      emoji.fontSize = 20
      emoji.alignmentMode = .center
      emoji.contentsScale = screenScale
      emoji.opacity = bubble.interested ? 1 : 0.4
      root.addSublayer(emoji)
      if !bubble.interested {
        let dots = CATextLayer()
        dots.frame = CGRect(x: 20, y: 5, width: 14, height: 14)
        dots.string = "…"; dots.fontSize = 11; dots.contentsScale = screenScale
        dots.foregroundColor = NSColor.darkGray.cgColor
        root.addSublayer(dots)
      }
      for (x, y, d) in [(9.0, -4.0, 5.0), (6.0, -8.0, 3.0)] {
        let dot = CAShapeLayer()
        dot.frame = CGRect(x: x, y: y, width: d, height: d)
        dot.path = CGPath(ellipseIn: dot.bounds, transform: nil)
        dot.fillColor = NSColor.white.withAlphaComponent(0.7).cgColor
        root.addSublayer(dot)
      }
      panel.contentView?.layer?.addSublayer(root)
      interestLayers.append(root)
    }
    CATransaction.commit()
  }
  /// Decorative wand and lure are deliberately excluded from hit testing.
  public func setToys(
    _ sprites: [StageSprite], ball: (id: String, center: WorldPoint, radius: Double)?,
    rope: [WorldPoint]
  ) {
    if toySprites.count != sprites.count
      || !zip(toySprites, sprites).allSatisfy({
        $0.hasSameRenderState(as: $1)
      })
    {
      foregroundRevision &+= 1
    }
    toySprites = sprites
    ballHit = ball
    guard ropeGate.shouldUpdate(rope) else { return }
    recordLayerChange("rope")
    let path = CGMutablePath()
    if let first = rope.first {
      func point(_ p: WorldPoint) -> CGPoint {
        CGPoint(x: p.x - screenFrame.minX, y: p.y - screenFrame.minY)
      }
      path.move(to: point(first))
      for i in 1..<rope.count {
        let current = point(rope[i])
        let previous = point(rope[i - 1])
        path.addQuadCurve(
          to: CGPoint(x: (previous.x + current.x) / 2, y: (previous.y + current.y) / 2),
          control: previous)
      }
      if let last = rope.last { path.addLine(to: point(last)) }
    }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    ropeLayer.path = path
    CATransaction.commit()
  }
  /// Food does not participate in hit testing; depth uses its ground point.
  public func setFoodSprites(_ sprites: [StageSprite]) {
    if foodSprites.count != sprites.count
      || !zip(foodSprites, sprites).allSatisfy({
        $0.hasSameRenderState(as: $1)
      })
    {
      foregroundRevision &+= 1
    }
    foodSprites = sprites
  }

  public func setFolders(_ folders: [WorldFolder]) {
    guard folderGate.shouldUpdate(folders.map(\.bounds)) else { return }
    recordLayerChange("folders")
    let path = CGMutablePath()
    for folder in folders {
      let r = folder.bounds
      path.addRect(
        CGRect(
          x: r.minX - screenFrame.minX, y: r.minY - screenFrame.minY, width: r.maxX - r.minX,
          height: r.maxY - r.minY))
    }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    folderLayer.path = path
    CATransaction.commit()
  }
  public func setPaws(_ paws: [(center: WorldPoint, radius: Double)]) {
    guard pawGate.shouldUpdate(paws.map { PawGeometry(center: $0.center, radius: $0.radius) })
    else {
      return
    }
    recordLayerChange("paws")
    let path = CGMutablePath()
    for paw in paws {
      path.addEllipse(
        in: CGRect(
          x: paw.center.x - screenFrame.minX - paw.radius,
          y: paw.center.y - screenFrame.minY - paw.radius, width: paw.radius * 2,
          height: paw.radius * 2))
    }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    pawLayer.path = path
    CATransaction.commit()
  }
  public func setPawSweeps(_ sweeps: [(from: WorldPoint, to: WorldPoint)]) {
    guard sweepGate.shouldUpdate(sweeps.map { SweepGeometry(from: $0.from, to: $0.to) }) else {
      return
    }
    recordLayerChange("paw_sweeps")
    let path = CGMutablePath()
    for sweep in sweeps {
      path.move(to: CGPoint(x: sweep.from.x - screenFrame.minX, y: sweep.from.y - screenFrame.minY))
      path.addLine(to: CGPoint(x: sweep.to.x - screenFrame.minX, y: sweep.to.y - screenFrame.minY))
    }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    pawSweepLayer.path = path
    CATransaction.commit()
  }
  public func present(
    _ sprites: [StageSprite], transition: StagePairTransition? = nil, pair: StageSprite? = nil,
    pairShadows: [StageSprite] = []
  ) throws {
    // Pair is always above individual actors for both draw and hit testing.
    self.sprites = sprites + (pair.map { [$0] } ?? []) + (transition.map { [$0.pair] } ?? [])
    pairHit = transition?.pair ?? pair
    pairGroundY =
      transition.map { min($0.first.foot.y, $0.second.foot.y) }
      ?? pairShadows.map { $0.foot.y }.min()
    if surface == nil {
      guard let root = panel.contentView?.layer else {
        throw StageDecodeError.message("screen layer unavailable")
      }
      let created = try MetalSurface(size: screenFrame.size, scale: screenScale)
      root.insertSublayer(created.layer, at: 0)
      surface = created
    }
    guard let surface else { throw StageDecodeError.message("Metal surface unavailable") }
    let completion = nextFrameCompletion
    try surface.render(
      sprites, screenOrigin: screenFrame.origin, transition: transition, pair: pair,
      pairShadows: pairShadows, foreground: toySprites + foodSprites, onCompleted: completion)
    nextFrameCompletion = nil
    drawEffects()
    if debugEnabled { drawDebug() }
  }
  private func topHit() -> String? {
    let point = NSEvent.mouseLocation
    let p = WorldPoint(x: point.x, y: point.y)
    if let button = quickButtons.first(where: { button in
      let x = (button.frame.minX + button.frame.maxX) / 2
      let y = (button.frame.minY + button.frame.maxY) / 2
      return hypot(p.x - x, p.y - y) <= 14
    }) {
      return "quick:" + button.actor + ":" + button.symbol
    }
    if let held = (sprites + foodSprites).last(where: { $0.frontmost && $0.hit(p) }) { return held.id }
    var hits: [(id: String, y: Double)] = sprites.compactMap { sprite in
      guard sprite.hit(p) else { return nil }
      let depth =
        sprite.id == pairHit?.id
        ? (pairGroundY ?? sprite.foot.y) : (sprite.groundFoot?.y ?? sprite.foot.y)
      return (sprite.id, depth)
    }
    hits += foodSprites.compactMap { sprite in
      sprite.hit(p) ? (sprite.id, sprite.groundFoot?.y ?? sprite.foot.y) : nil
    }
    if let ballHit, ToyHit.circle(point: p, center: ballHit.center, radius: ballHit.radius),
      let sprite = toySprites.first(where: { $0.id == ballHit.id })
    {
      hits.append((ballHit.id, sprite.groundFoot?.y ?? sprite.foot.y))
    }
    return hits.min { $0.y < $1.y }?.id
  }
  /// While the wand is held, the next left click is ours; otherwise use normal hit testing.
  public func setWandClickCapture(_ enabled: Bool) {
    captureWandClicks = enabled
    if !enabled && !mousePressed { panel.ignoresMouseEvents = topHit() == nil }
    if enabled { panel.ignoresMouseEvents = false }
  }
  @objc private func checkMouse() {
    guard !paused, !locked else { return }
    // Recover capture even if macOS dropped a mouseUp during a display change.
    if mousePressed && NSEvent.pressedMouseButtons & 1 == 0 { onUp(nil) }
    let hit = topHit()
    let shouldIgnore = hit == nil && !mousePressed && !captureWandClicks
    if panel.ignoresMouseEvents != shouldIgnore {
      panel.ignoresMouseEvents = shouldIgnore
      recordLayerChange("mouse_input_region")
    }
    let point = NSEvent.mouseLocation
    onEvent?(
      .pointerMove(
        character: hit, point: WorldPoint(x: point.x, y: point.y),
        time: ProcessInfo.processInfo.systemUptime))
    if hit != hovered {
      if let hovered { onEvent?(.hover(character: hovered, inside: false)) }
      if let hit { onEvent?(.hover(character: hit, inside: true)) }
      hovered = hit
    }
  }
  private func onDown(_ event: NSEvent) {
    guard !locked else { return }
    let hit = topHit()
    onInputTrace?("mouseDown hit=\(hit ?? "none") received=\(ProcessInfo.processInfo.systemUptime)")
    let target = StageClickPolicy.target(
      hit: hit, wandHeld: captureWandClicks, clickCount: event.clickCount,
      ballID: ballHit?.id)
    guard let target else { return }
    mousePressed = true
    let p = NSEvent.mouseLocation
    if target == .ballDoubleClick, let id = ballHit?.id {
      onEvent?(.doubleClick(character: id))
    } else {
      let id = target == .wandDismiss ? "__wand_click__" : hit!
      onEvent?(
        .pointerDown(
          character: id, point: WorldPoint(x: p.x, y: p.y),
          time: ProcessInfo.processInfo.systemUptime))
    }
  }
  private func onUp(_ event: NSEvent?) {
    guard !locked else { return }
    onInputTrace?(
      "mouseUp source=\(event == nil ? "button-state-fallback" : "event") eventTimestamp=\(event?.timestamp.description ?? "none") received=\(ProcessInfo.processInfo.systemUptime) pressed=\(mousePressed)"
    )
    guard mousePressed else { return }
    mousePressed = false
    let p = NSEvent.mouseLocation
    onEvent?(
      .pointerUp(
        character: topHit(), point: WorldPoint(x: p.x, y: p.y),
        time: ProcessInfo.processInfo.systemUptime))
  }
  private func onDrag(_ event: NSEvent) {
    guard !locked else { return }
    onInputTrace?(
      "mouseDragged eventTimestamp=\(event.timestamp) received=\(ProcessInfo.processInfo.systemUptime)"
    )
    guard mousePressed else { return }
    let p = panel.convertPoint(toScreen: event.locationInWindow)
    onEvent?(
      .pointerMove(character: topHit(), point: WorldPoint(x: p.x, y: p.y), time: event.timestamp))
  }
  private func drawEffects() {
    let geometry = sprites.compactMap { sprite -> EffectGeometry? in
      let heart = hearts.contains(sprite.id)
      let asleep = sleeping.contains(sprite.id)
      guard heart || asleep else { return nil }
      return EffectGeometry(id: sprite.id, rect: sprite.rect, heart: heart, sleeping: asleep)
    }
    guard effectGate.shouldUpdate(geometry) else { return }
    recordLayerChange("effects")
    let path = CGMutablePath()
    let ox = screenFrame.origin.x
    let oy = screenFrame.origin.y
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    // Hide labels for sprites removed by a scene transition as well.
    for label in sleepText.values { label.isHidden = true }
    for sprite in sprites {
      let rect = sprite.rect
      let x = rect.midX - ox
      let y = rect.maxY - oy + 8
      if hearts.contains(sprite.id) {
        path.move(to: CGPoint(x: x, y: y))
        path.addCurve(
          to: CGPoint(x: x, y: y + 15), control1: CGPoint(x: x - 20, y: y + 11),
          control2: CGPoint(x: x - 8, y: y + 25))
        path.addCurve(
          to: CGPoint(x: x, y: y), control1: CGPoint(x: x + 8, y: y + 25),
          control2: CGPoint(x: x + 20, y: y + 11))
        path.closeSubpath()
      }
      if sleeping.contains(sprite.id) {
        let label = sleepText[sprite.id] ?? CATextLayer()
        label.string = "Zzz"
        label.fontSize = 20
        label.foregroundColor = NSColor.white.cgColor
        label.contentsScale = panel.screen?.backingScaleFactor ?? 2
        label.frame = CGRect(x: x + 20, y: y, width: 65, height: 26)
        if label.superlayer == nil {
          panel.contentView?.layer?.addSublayer(label)
          sleepText[sprite.id] = label
        }
        label.isHidden = false
      } else {
        sleepText[sprite.id]?.isHidden = true
      }
    }
    heartLayer.path = path
    CATransaction.commit()
  }
  private func drawDebug() {
    recordLayerChange("debug")
    let path = CGMutablePath()
    for sprite in sprites {
      let rect = sprite.rect
      let ox = screenFrame.origin.x
      let oy = screenFrame.origin.y
      let foot = CGPoint(x: sprite.foot.x - ox, y: sprite.foot.y - oy)
      path.move(to: CGPoint(x: foot.x - 5, y: foot.y))
      path.addLine(to: CGPoint(x: foot.x + 5, y: foot.y))
      path.move(to: CGPoint(x: foot.x, y: foot.y - 5))
      path.addLine(to: CGPoint(x: foot.x, y: foot.y + 5))
      for y in 0..<64 {
        for x in 0..<64 where sprite.mask.alpha[y * 64 + x] != 0 {
          if x > 0 && x < 63 && y > 0 && y < 63 && sprite.mask.alpha[y * 64 + x - 1] != 0
            && sprite.mask.alpha[y * 64 + x + 1] != 0 && sprite.mask.alpha[(y - 1) * 64 + x] != 0
            && sprite.mask.alpha[(y + 1) * 64 + x] != 0
          {
            continue
          }
          let sx = sprite.facing == .left ? 63 - x : x
          let xx = rect.minX - ox + (Double(sx) + 0.5) * rect.width / 64
          let yy = rect.minY - oy + (63.5 - Double(y)) * rect.height / 64
          path.addRect(CGRect(x: xx, y: yy, width: 1, height: 1))
        }
      }
    }
    func local(_ p: WorldPoint) -> CGPoint {
      CGPoint(x: p.x - screenFrame.minX, y: p.y - screenFrame.minY)
    }
    for p in debugCandidates {
      let q = local(p)
      path.addEllipse(in: CGRect(x: q.x - 2, y: q.y - 2, width: 4, height: 4))
    }
    for route in debugRoutes where !route.isEmpty {
      path.move(to: local(route[0]))
      for p in route.dropFirst() { path.addLine(to: local(p)) }
    }
    for polygon in debugCollisions where !polygon.isEmpty {
      path.move(to: local(polygon[0]))
      for p in polygon.dropFirst() { path.addLine(to: local(p)) }
      path.closeSubpath()
    }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    debugLayer.path = path
    let lineCount =
      debugSummary.split(separator: "\n", omittingEmptySubsequences: false).count + sprites.count
    debugText.frame = CGRect(x: 8, y: 8, width: 640, height: CGFloat(18 * lineCount))
    debugText.string = ([debugSummary] + sprites.map { "\($0.id) \($0.label)" }).joined(
      separator: "\n")
    CATransaction.commit()
  }
}
