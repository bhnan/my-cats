import Body
import Core
import Foundation
import Mind
import PetPackKit

/// Connects the pure handling motion to one Body controller. The host owns
/// priority reservation, pointer capture and the joint-action wait.
@MainActor public final class HandlingRuntime {
  public let actor: String
  public let mode: HandlingGesture.Kind
  private let cat: CharacterPresentationAdapter
  private let selection: HandlingClipSelector.Selection
  private let offset: WorldPoint
  private let trace: (String) -> Void
  private let requirePresentation: Bool
  private var awaitingEntryTerminal = false
  private var motion: HandlingMotion
  private var frame: HandlingMotion.Frame
  private var released = false, entryCompleted = false, loopRequested = false
  private var requestedOutro = false
  private var escapeGate: HoldEscape?
  private var escapeClip: String?
  public private(set) var escaped = false
  public private(set) var finished = false
  public private(set) var completedOutro: String?
  public var isBeingHeld: Bool { mode == .hold && !released && !finished }
  public var isReleased: Bool { released }
  public var gripPosition: WorldPoint { frame.grip }
  public init(
    cat: CharacterPresentationAdapter, mode: HandlingGesture.Kind,
    pointer: WorldPoint, at now: Double, bounds: WorldRect, parameters: HandlingMotion.Parameters,
    escapeRandomUnit: Double = Double.random(in: 0...1), requirePresentation: Bool = false,
    trace: @escaping (String) -> Void = { _ in }
  ) throws {
    self.actor = cat.package.id
    self.trace = trace
    self.requirePresentation = requirePresentation
    self.cat = cat
    cat.clearHandlingTerminal()
    self.mode = mode
    let bodyMode: HandlingClipSelector.Mode = mode == .lift ? .lift : .hold
    let selection = HandlingClipSelector.select(
      character: cat.package, pose: cat.mover.scheduler.pose, mode: bodyMode,
      activeClip: cat.mover.scheduler.activeClip)
    self.selection = selection
    let transitionSeconds: Double
    switch selection {
    case .unavailable: throw HandlingRuntimeError.unavailable
    case .staticLift:
      offset = WorldPoint(x: pointer.x - cat.mover.foot.x, y: pointer.y - cat.mover.foot.y)
      transitionSeconds = 0.5
      try cat.mover.freezeRestForHandling()
    case .animated(let intro, let loop, _, _):
      guard let clip = cat.package.clips.first(where: { $0.id == intro }),
        let pose = cat.package.poses.first(where: { $0.name == clip.toPose }), let grip = pose.grip
      else { throw HandlingRuntimeError.missingGrip }
      transitionSeconds = 0.1
      entryCompleted = intro == loop
      loopRequested = intro == loop
      let x = cat.mover.facing == .right ? grip.x : 2 * (pose.mirrorAxisX ?? pose.foot.x) - grip.x
      offset = WorldPoint(x: (x - pose.foot.x) * cat.scale, y: (pose.foot.y - grip.y) * cat.scale)
      if let segment = clip.segments.first {
        if intro == loop {
          _ = cat.provider.frame(clip: intro, segment: segment.name, index: 0)
        } else {
          cat.provider.prepareSampled(clip: intro, segment: segment.name, count: 6)
        }
      }
      try cat.mover.interruptForHandling(intro)
    }
    var motion = HandlingMotion(
      mode: mode == .lift ? .lift : .hold, foot: cat.mover.foot,
      gripOffset: offset, sittingHeight: cat.package.body.sittingHeight * cat.scale,
      bounds: bounds, pointer: pointer, at: now, parameters: parameters,
      transitionSeconds: transitionSeconds)
    frame = motion.advance(pointer: pointer, at: now)
    self.motion = motion
    cat.setHandlingVisual(frame, sway: !isStatic)
    if mode == .hold {
      escapeClip =
        cat.package.clips.first(where: { $0.capabilities.contains("handle.hold.escape") })?.id
      escapeGate = HoldEscape(
        personality: cat.package.personalityV2 ?? [:], startedAt: now,
        randomUnit: escapeRandomUnit, hasEscapeClip: escapeClip != nil)
    }
  }
  private var isStatic: Bool {
    if case .staticLift = selection { return true }
    return false
  }
  @discardableResult public func move(pointer: WorldPoint, at now: Double) throws -> Bool {
    guard !released, !finished else { return false }
    let previousFrame = frame
    let wasEscaped = escaped
    let wasFinished = finished
    frame = motion.advance(pointer: pointer, at: now)
    try cat.mover.setHandlingFoot(frame.shadow)
    cat.setHandlingVisual(frame, sway: !isStatic)
    if escapeGate?.shouldEscape(at: now, stillHeld: true) == true {
      escaped = true
      try release(at: now)
    }
    return frame != previousFrame || escaped != wasEscaped || finished != wasFinished
  }
  public func updateBounds(_ bounds: WorldRect) { motion.updateBounds(bounds) }
  /// Freeze the drop point even when the entry animation is still playing.
  public func release(at now: Double) throws {
    guard !released, !finished else { return }
    released = true
    trace("release receivedTime=\(now)")
    try cat.mover.setHandlingFoot(frame.shadow)
    let ground = cat.mover.foot
    frame = HandlingMotion.Frame(
      foot: ground, grip: .init(x: ground.x + offset.x, y: ground.y + offset.y), shadow: ground,
      angleDegrees: 0)
    cat.setHandlingVisual(frame, sway: false)
    if isStatic {
      cat.mover.unfreezeHandling()
      cat.setHandlingVisual(nil, sway: false)
      finished = true
    }
  }
  /// Call after the actor advances its shared-clock frame.
  public func advance() throws {
    guard !finished else { return }
    guard case .animated(let intro, let loop, let normalOutro, _) = selection else { return }
    let outro = escaped ? (escapeClip ?? normalOutro) : normalOutro
    let completed = cat.mover.takeCompletedHandlingClips()
    if completed.contains(intro) {
      entryCompleted = true
      awaitingEntryTerminal = requirePresentation && intro != loop
    }
    if awaitingEntryTerminal {
      guard cat.handlingTerminalDisplayed(clip: intro) else { return }
      awaitingEntryTerminal = false
      trace("in terminal ready clip=\(intro)")
    }
    if requestedOutro && completed.contains(outro) {
      cat.setHandlingVisual(nil, sway: false)
      finished = true
      completedOutro = outro
      trace("out completed clip=\(outro)")
      return
    }
    if released {
      if entryCompleted && !requestedOutro {
        if let clip = cat.package.clips.first(where: { $0.id == outro }),
          let segment = clip.segments.first
        {
          cat.provider.prepareSampled(clip: outro, segment: segment.name, count: 24)
        }
        try cat.mover.playHandlingTransition(outro)
        requestedOutro = true
        trace("out requested clip=\(outro)")
      }
    } else if entryCompleted && !loopRequested {
      try cat.mover.play(loop)
      loopRequested = true
    }
  }
  /// Pausing puts the cat down immediately without a transition.
  public func pause() throws {
    guard !finished else { return }
    try cat.mover.setHandlingFoot(frame.shadow)
    try cat.mover.freezeRestForHandling()
    cat.mover.unfreezeHandling()
    cat.setHandlingVisual(nil, sway: false)
    finished = true
  }
}
public enum HandlingRuntimeError: Error { case unavailable, missingGrip }
