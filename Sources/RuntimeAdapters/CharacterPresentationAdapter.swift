import Body
import Core
import CoreVideo
import Foundation
import PetPackKit
import Stage

@MainActor public final class CharacterPresentationAdapter {
  public let controller: CharacterController
  public let root: URL, decoder: PersistentDecoder, provider: AsyncFrameProvider
  public var package: CharacterPackage { controller.package }
  public var masks: [String: [AlphaMask]] { controller.masks }
  public var scale: Double { controller.scale }
  public var folderFootprints: [String: WorldRect] { controller.folderFootprints }
  public var bounds: WorldRect { controller.bounds }
  public var mover: CharacterMover {
    get { controller.mover }
    set { controller.mover = newValue }
  }
  public private(set) var lastPresentation: CharacterPresentation?
  private var handlingTerminal: FrameReference?
  private var handlingVisual: (frame: HandlingMotion.Frame, sway: Bool)?
  public var platformFrontmost = false
  public func setHandlingVisual(_ frame: HandlingMotion.Frame?, sway: Bool) {
    handlingVisual = frame.map { ($0, sway) }
  }
  private var lastReference: FrameReference?, lastPixel: CVPixelBuffer?,
    fadeReference: FrameReference?, fadePixel: CVPixelBuffer?
  public init(
    package: CharacterPackage, root: URL, masks: [String: [AlphaMask]], bounds: WorldRect,
    origin: WorldPoint, destination: WorldPoint, demo: Bool, sittingHeight: Double = 160
  ) throws {
    self.root = root
    let decoder = try PersistentDecoder(package: package, root: root)
    self.decoder = decoder
    provider = AsyncFrameProvider(decoder: decoder, package: package)
    controller = try CharacterController(
      package: package, masks: masks, bounds: bounds, origin: origin, destination: destination,
      demo: demo, sittingHeight: sittingHeight,
      log: { FileHandle.standardOutput.write(Data(($0 + "\n").utf8)) })
  }
  public func updateSize(_ height: Double, available: WorldRect) throws {
    try controller.updateSize(height, available: available)
  }
  public func tick(steps: Int) throws -> StageSprite? {
    guard steps > 0 else { return nil }
    var output: PlaybackScheduler.Frame?
    for _ in 0..<steps { output = try controller.advance() }
    if let terminal = handlingTerminal {
      guard let clip = package.clips.first(where: { $0.id == terminal.clip }),
        let segment = clip.segments.first(where: { $0.name == terminal.segment })
      else { return nil }
      return try render(
        .init(current: terminal, outgoing: nil, opacity: 1, segmentFrames: segment.frames))
    }
    guard let output else { return nil }
    return try render(output)
  }
  /// Keep the authored final outro frame pending until it has actually decoded.
  public func handlingTerminalDisplayed(clip id: String) -> Bool {
    guard let clip = package.clips.first(where: { $0.id == id }),
      let segment = clip.segments.last, segment.frames > 0
    else { return false }
    let index = segment.frames - 1
    let offset = clip.segments.dropLast().reduce(0) { $0 + $1.frames }
    let ref = FrameReference(
      clip: id, segment: segment.name, frame: index, maskFrame: offset + index)
    if lastPresentation?.frame == ref {
      handlingTerminal = nil
      return true
    }
    handlingTerminal = ref
    return false
  }
  public func clearHandlingTerminal() { handlingTerminal = nil }
  /// Restore world position at a pair clip's authored exit while preserving the
  /// last displayed single-cat image for a geometrically aligned crossfade.
  public func restorePairExit(_ foot: WorldPoint, facing: Facing, sprite: StageSprite) throws
    -> StageSprite
  {
    try mover.restoreFromPair(foot: foot, facing: facing)
    if let ref = lastPresentation?.frame {
      lastPresentation = CharacterPresentation(
        id: package.id, foot: foot, facing: facing, frame: ref)
    }
    return StageSprite(
      id: sprite.id, foot: foot, facing: facing, canvas: sprite.canvas, anchor: sprite.anchor,
      scale: sprite.scale, frame: sprite.frame, outgoing: sprite.outgoing, blend: sprite.blend,
      mask: sprite.mask, label: sprite.label, reference: sprite.reference,
      mirrorAxisX: sprite.mirrorAxisX, turnProgress: nil)
  }
  private func render(_ output: PlaybackScheduler.Frame) throws -> StageSprite? {
    if let error = provider.error { throw StageDecodeError.message("background decoder: \(error)") }
    let requested = output.current
    var ref = requested
    if output.outgoing == nil {
      fadeReference = nil
      fadePixel = nil
    } else if fadeReference != output.outgoing {
      fadeReference = output.outgoing
      if output.outgoing == lastReference {
        fadePixel = lastPixel
      } else if let out = output.outgoing {
        fadePixel = provider.frame(clip: out.clip, segment: out.segment, index: out.frame, ahead: 0)
      }
    }
    if let out = output.outgoing, fadePixel == nil {
      fadePixel = provider.frame(clip: out.clip, segment: out.segment, index: out.frame, ahead: 0)
    }
    let next =
      try ref.frame >= max(0, output.segmentFrames - 4) ? mover.scheduler.predictedNext : nil
    let exact = provider.frame(clip: ref.clip, segment: ref.segment, index: ref.frame, next: next)
    let isHandlingClip =
      package.clips.first(where: { $0.id == ref.clip })?.capabilities
      .contains(where: { $0.hasPrefix("handle.") }) == true
    let pixels: CVPixelBuffer
    if isHandlingClip && lastReference?.clip != ref.clip {
      guard let first = provider.frame(clip: ref.clip, segment: ref.segment, index: 0, ahead: 0)
      else { return nil }
      pixels = first
      ref = FrameReference(
        clip: ref.clip, segment: ref.segment, frame: 0,
        maskFrame: requested.maskFrame - requested.frame)
    } else if let exact {
      pixels = exact
    } else if isHandlingClip,
      let (index, prior) = provider.cachedAtOrBefore(
        clip: ref.clip, segment: ref.segment, index: ref.frame)
    {
      pixels = prior
      ref = FrameReference(
        clip: ref.clip, segment: ref.segment, frame: index,
        maskFrame: requested.maskFrame - requested.frame + index)
    } else {
      return nil
    }
    if output.outgoing != nil && fadePixel == nil { return nil }
    if lastReference?.clip != ref.clip || lastReference?.segment != ref.segment
      || (lastReference?.frame ?? -1) > ref.frame
    {
      FileHandle.standardOutput.write(
        Data(
          "\(Date().ISO8601Format()) FRAME \(package.id) \(ref.clip)/\(ref.segment)/\(ref.frame) fade=\(output.outgoing != nil) mono=\(String(format:"%.6f",ProcessInfo.processInfo.systemUptime))\n"
            .utf8))
    }
    lastReference = ref
    lastPixel = pixels
    guard let clip = package.clips.first(where: { $0.id == ref.clip }),
      let pose = package.poses.first(where: { $0.name == clip.fromPose }),
      let mask = masks[ref.clip], mask.indices.contains(ref.maskFrame)
    else { throw StageDecodeError.message("missing frame metadata \(ref.clip)") }
    let gripPose = handlingVisual != nil && pose.anchor == "grip" && pose.grip != nil
    let anchor = gripPose ? pose.grip! : pose.foot
    let position: WorldPoint
    if let handlingVisual {
      position = gripPose ? handlingVisual.frame.grip : handlingVisual.frame.foot
    } else {
      position = mover.foot
    }
    lastPresentation = CharacterPresentation(
      id: package.id, foot: position, facing: mover.facing, frame: ref)
    let axis = pose.mirrorAxisX ?? pose.foot.x
    let anchorX =
      mover.facing == .left ? Double(package.canvas.width) + anchor.x - 2 * axis : anchor.x
    let pivot = WorldPoint(
      x: 2 * anchorX / Double(package.canvas.width) - 1,
      y: 1 - 2 * anchor.y / Double(package.canvas.height))
    let rotation =
      (gripPose && handlingVisual?.sway == true)
      ? (handlingVisual?.frame.angleDegrees ?? 0) * Double.pi / 180 : 0
    return StageSprite(
      id: package.id, foot: position, facing: mover.facing, canvas: package.canvas,
      anchor: anchor, scale: scale, frame: pixels, outgoing: fadePixel, blend: output.opacity,
      mask: mask[ref.maskFrame], label: "\(ref.clip) / \(ref.segment) / \(ref.frame)",
      reference: ref, mirrorAxisX: axis, turnProgress: mover.turnProgress,
      rotation: rotation, groundFoot: handlingVisual?.frame.shadow,
      rotationPivot: gripPose ? pivot : nil, frontmost: handlingVisual != nil || platformFrontmost)
  }
}

extension CharacterPresentationAdapter: SocialCharacterView {
  public var socialID: String { package.id }
  public var socialFoot: WorldPoint { mover.foot }
  public var socialFacing: Facing { mover.facing }
  public var socialPose: String { mover.scheduler.pose }
  public var socialBounds: WorldRect { bounds }
  public var socialScale: Double { scale }
  public var socialBodyLength: Double { package.body.length }
  public func estimatedArrivalSeconds(to point: WorldPoint) throws -> Double {
    try mover.estimateArrival(to: point).totalSeconds
  }
  public func estimatedFolderArrivalSeconds(to point: WorldPoint, available: WorldRect, sleeping: Bool) throws -> Double {
    if bounds.contains(point) { return try estimatedArrivalSeconds(to: point) }
    guard let area = controller.folderTransitBounds(available: available, sleeping: sleeping),
      area.contains(point), area.contains(mover.foot) else { throw BodyError.invalidRoute }
    var copy = mover
    try copy.updateGeometry(displayScale: scale, bounds: area)
    return try copy.estimateArrival(to: point).totalSeconds
  }
}

extension CharacterPresentationAdapter: CharacterBodyControl {
  public var isMoving: Bool { mover.isMoving }
  public func stopMotion() throws { try mover.stop() }
  public func stopMotionAtGaitPose() throws { try mover.stopForHeldTarget() }
  public func move(to point: WorldPoint, retarget: Bool) throws {
    if mover.isMoving {
      if retarget { try mover.retarget(to: point) }
    } else {
      try mover.move(to: point)
    }
  }
  public func face(_ direction: Facing) throws { try mover.face(direction) }
  public func play(_ clipID: String) throws { try mover.play(clipID) }
  public func strikePreparationSeconds(clipID: String) throws -> Double {
    let path = try ActionGraph(character: package).path(from: mover.scheduler.pose, toClip: clipID)
    return path.dropLast().compactMap { id in package.clips.first(where: { $0.id == id }) }
      .reduce(0.5) { $0 + Double($1.segments.reduce(0) { $0 + $1.frames }) / 24 }
  }
}
