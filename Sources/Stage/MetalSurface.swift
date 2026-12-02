import AppKit
import Core
import CoreVideo
import Foundation
import Metal
import PetPackKit
import QuartzCore

public struct StageSprite {
  public let id: String
  public let foot: WorldPoint
  public let facing: Facing
  public let canvas: PackSize
  public let anchor: PackPoint
  public let mirrorAxisX: Double
  public let turnProgress: Double?
  public let scale: Double
  public let frame: CVPixelBuffer
  public let outgoing: CVPixelBuffer?
  public let blend: Double
  public let mask: AlphaMask
  public let label: String
  public let castsShadow: Bool
  public let rotation: Double
  /// Rotation pivot in normalized sprite coordinates, origin at its center.
  public let rotationPivot: WorldPoint?
  public let frontmost: Bool
  /// Ground anchor is distinct from the rendered center for airborne toys.
  public let groundFoot: WorldPoint?
  public let shadowScale: Double
  /// Optional unscaled width, for objects whose shadow extends beyond their sprite.
  public let shadowWidth: Double?
  public let reference: FrameReference?
  public init(
    id: String, foot: WorldPoint, facing: Facing, canvas: PackSize, anchor: PackPoint,
    scale: Double, frame: CVPixelBuffer, outgoing: CVPixelBuffer?, blend: Double, mask: AlphaMask,
    label: String, reference: FrameReference? = nil, mirrorAxisX: Double? = nil,
    turnProgress: Double? = nil, castsShadow: Bool = true, rotation: Double = 0,
    groundFoot: WorldPoint? = nil, shadowScale: Double = 1, shadowWidth: Double? = nil,
    rotationPivot: WorldPoint? = nil, frontmost: Bool = false
  ) {
    self.id = id
    self.foot = foot
    self.facing = facing
    self.canvas = canvas
    self.anchor = anchor
    self.mirrorAxisX = mirrorAxisX ?? anchor.x
    self.turnProgress = turnProgress
    self.scale = scale
    self.frame = frame
    self.outgoing = outgoing
    self.blend = blend
    self.mask = mask
    self.label = label
    self.reference = reference
    self.castsShadow = castsShadow
    self.rotation = rotation
    self.rotationPivot = rotationPivot
    self.frontmost = frontmost
    self.groundFoot = groundFoot
    self.shadowScale = shadowScale
    self.shadowWidth = shadowWidth
  }
  /// Compare all state used for drawing and hit testing. Buffer identity is
  /// deliberately conservative: a newly decoded surface is never suppressed.
  public func hasSameRenderState(as other: StageSprite) -> Bool {
    id == other.id && foot == other.foot && facing == other.facing
      && canvas == other.canvas && anchor == other.anchor && mirrorAxisX == other.mirrorAxisX
      && turnProgress == other.turnProgress && scale == other.scale
      && frame === other.frame && outgoing === other.outgoing && blend == other.blend
      && mask == other.mask && label == other.label && castsShadow == other.castsShadow
      && rotation == other.rotation && rotationPivot == other.rotationPivot
      && frontmost == other.frontmost && groundFoot == other.groundFoot
      && shadowScale == other.shadowScale && shadowWidth == other.shadowWidth
      && reference == other.reference
  }
  public var rect: CGRect {
    let anchorX = facing == .left ? Double(canvas.width) + anchor.x - 2 * mirrorAxisX : anchor.x
    return CGRect(
      x: foot.x - anchorX * scale, y: foot.y - (Double(canvas.height) - anchor.y) * scale,
      width: Double(canvas.width) * scale, height: Double(canvas.height) * scale)
  }
  /// Axis-aligned extent of the displayed binary mask in world coordinates.
  /// Quick actions are suppressed while rotating, so this is used unrotated.
  public var visibleMaskBounds: WorldRect? {
    guard mask.width == 64, mask.height == 64, mask.alpha.count == 4096 else { return nil }
    var left = 64
    var right = -1
    var top = 64
    var bottom = -1
    for y in 0..<64 {
      for x in 0..<64 where mask.alpha[y * 64 + x] != 0 {
        left = min(left, x)
        right = max(right, x)
        top = min(top, y)
        bottom = max(bottom, y)
      }
    }
    guard right >= left, bottom >= top else { return nil }
    let r = rect
    let minX = facing == .left ? 63 - right : left
    let maxX = facing == .left ? 64 - left : right + 1
    return WorldRect(
      minX: r.minX + Double(minX) * r.width / 64,
      minY: r.maxY - Double(bottom + 1) * r.height / 64,
      maxX: r.minX + Double(maxX) * r.width / 64,
      maxY: r.maxY - Double(top) * r.height / 64)
  }
  public func hit(_ point: WorldPoint) -> Bool {
    let r = rect
    guard r.width > 0, r.height > 0 else { return false }
    let pivot = rotationPivot ?? WorldPoint(x: 0, y: 0)
    let center = WorldPoint(x: r.midX + pivot.x * r.width / 2, y: r.midY + pivot.y * r.height / 2)
    let dx = point.x - center.x
    let dy = point.y - center.y
    let c = cos(rotation)
    let s = sin(rotation)
    let unrotated = WorldPoint(x: center.x + c * dx + s * dy, y: center.y - s * dx + c * dy)
    guard r.contains(CGPoint(x: unrotated.x, y: unrotated.y)) else { return false }
    var x = (unrotated.x - r.minX) / r.width
    if facing == .left { x = 1 - x }
    let y = 1 - (unrotated.y - r.minY) / r.height
    let px = min(63, max(0, Int(x * 64)))
    let py = min(63, max(0, Int(y * 64)))
    return mask.alpha[py * 64 + px] != 0
  }
}
/// Larger screen-space ground y is farther away; ties retain insertion order.
public enum StageGroundDepth {
  static func backToFront<T>(_ values: [T], depth: (T) -> Double) -> [T] {
    values.enumerated().sorted {
      let a = depth($0.element)
      let b = depth($1.element)
      return a == b ? $0.offset < $1.offset : a > b
    }.map(\.element)
  }
  public static func shadowScale(height: Double, diameter: Double) -> Double {
    1 / (1 + max(0, height) / max(1, diameter))
  }
  public static func ballShadowWidth(radius: Double) -> Double {
    2 * max(0, radius) * 1.2
  }
}
/// One draw mixes the composed single-cat scene with the pair scene.
/// `amount` is 0 for the single scene and 1 for the pair scene.
public struct StagePairTransition {
  public let first: StageSprite, second: StageSprite, pair: StageSprite, amount: Double
  public init(first: StageSprite, second: StageSprite, pair: StageSprite, amount: Double) {
    self.first = first
    self.second = second
    self.pair = pair
    self.amount = min(1, max(0, amount))
  }
}
enum StageShadowOwners {
  static func select(sprite: StageSprite, pair: StageSprite?, pairShadows: [StageSprite])
    -> [StageSprite]
  {
    sprite.id == pair?.id && !pairShadows.isEmpty ? pairShadows : [sprite]
  }
}
private final class HeldTextures: @unchecked Sendable {
  let values: [CVMetalTexture]
  init(_ values: [CVMetalTexture]) { self.values = values }
}

/// The GPU can finish before WindowServer presents the drawable. Only retire
/// an old lock-screen surface after presentation, or report a GPU failure.
private final class FramePresentationGate: @unchecked Sendable {
  private let lock = NSLock()
  private var callback: (@Sendable (Bool) -> Void)?
  init(_ callback: @escaping @Sendable (Bool) -> Void) { self.callback = callback }
  func finish(_ success: Bool) {
    lock.lock()
    let action = callback
    callback = nil
    lock.unlock()
    action?(success)
  }
}

@MainActor final class MetalSurface {
  private struct Shared {
    let device: MTLDevice, queue: MTLCommandQueue
    let cache: CVMetalTextureCache
    let pipeline: MTLRenderPipelineState, rotated: MTLRenderPipelineState,
      pair: MTLRenderPipelineState, shadow: MTLRenderPipelineState
  }
  private static var shared: Shared?
  let layer: CAMetalLayer
  private let queue: MTLCommandQueue, pipeline: MTLRenderPipelineState,
    rotatedPipeline: MTLRenderPipelineState, pairPipeline: MTLRenderPipelineState,
    shadowPipeline: MTLRenderPipelineState, cache: CVMetalTextureCache
  private var size: CGSize
  private var drawableMilliseconds = TimingHistogram(), submissionCounter = SubmissionCounter()
  private var turnTrackers: [String: TurnFadeTracker] = [:],
    previousSprites: [String: StageSprite] = [:], turnOrigins: [String: StageSprite] = [:]
  var submissionsPerSecond: [Int] { submissionCounter.bins }
  private(set) var totalSubmissions = 0
  var drawableStats: (count: Int, p95: Double, max: Double) {
    (drawableMilliseconds.count, drawableMilliseconds.quantile(0.95), drawableMilliseconds.max)
  }
  init(size: CGSize, scale: CGFloat) throws {
    self.size = size
    if Self.shared == nil {
      guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue()
      else {
        throw StageDecodeError.message("Metal device unavailable")
      }
      var cv: CVMetalTextureCache?
      guard
        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cv)
          == kCVReturnSuccess, let cv
      else { throw StageDecodeError.message("CVMetalTextureCacheCreate failed") }
      let library = try device.makeLibrary(source: StageShaders.source, options: nil)
      Self.shared = try Shared(
        device: device, queue: queue, cache: cv,
        pipeline: StageShaders.make(device: device, library: library, fragment: "cat"),
        rotated: StageShaders.make(
          device: device, library: library, fragment: "cat", vertex: "vertex_rotated"),
        pair: StageShaders.make(device: device, library: library, fragment: "pair_transition"),
        shadow: StageShaders.make(device: device, library: library, fragment: "shadow"))
    }
    guard let shared = Self.shared else {
      throw StageDecodeError.message("Metal resources unavailable")
    }
    queue = shared.queue
    cache = shared.cache
    pipeline = shared.pipeline
    rotatedPipeline = shared.rotated
    pairPipeline = shared.pair
    shadowPipeline = shared.shadow
    let layer = CAMetalLayer()
    layer.device = shared.device
    layer.pixelFormat = .bgra8Unorm
    layer.isOpaque = false
    layer.frame = CGRect(origin: .zero, size: size)
    layer.contentsScale = scale
    layer.drawableSize = CGSize(width: size.width * scale, height: size.height * scale)
    layer.framebufferOnly = true
    self.layer = layer
  }
  func updateScreen(size: CGSize, scale: CGFloat) {
    self.size = size
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layer.frame = CGRect(origin: .zero, size: size)
    layer.contentsScale = scale
    layer.drawableSize = CGSize(width: size.width * scale, height: size.height * scale)
    CATransaction.commit()
  }
  func render(
    _ sprites: [StageSprite], screenOrigin: CGPoint, transition: StagePairTransition? = nil,
    pair: StageSprite? = nil, pairShadows: [StageSprite] = [], foreground: [StageSprite] = [],
    onCompleted: (@Sendable (Bool) -> Void)? = nil
  ) throws {
    let started = ProcessInfo.processInfo.systemUptime
    guard let drawable = layer.nextDrawable(), let command = queue.makeCommandBuffer() else {
      throw StageDecodeError.message("Metal drawable unavailable")
    }
    drawableMilliseconds.record((ProcessInfo.processInfo.systemUptime - started) * 1000)
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = drawable.texture
    pass.colorAttachments[0].loadAction = .clear
    pass.colorAttachments[0].storeAction = .store
    pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
    guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else {
      throw StageDecodeError.message("Metal encoder unavailable")
    }
    func normalized(_ rect: CGRect, mirror: Bool = false) -> SIMD4<Float> {
      SIMD4(
        Float((rect.midX - screenOrigin.x) / size.width * 2 - 1),
        Float((rect.midY - screenOrigin.y) / size.height * 2 - 1),
        Float(rect.width / size.width) * (mirror ? -1 : 1), Float(rect.height / size.height))
    }
    var held: [CVMetalTexture] = []
    func texture(_ pixels: CVPixelBuffer) throws -> MTLTexture {
      var image: CVMetalTexture?
      let status = CVMetalTextureCacheCreateTextureFromImage(
        kCFAllocatorDefault, cache, pixels, nil, .bgra8Unorm, CVPixelBufferGetWidth(pixels),
        CVPixelBufferGetHeight(pixels), 0, &image)
      guard status == kCVReturnSuccess, let image, let value = CVMetalTextureGetTexture(image)
      else { throw StageDecodeError.message("CVMetalTexture: \(status)") }
      held.append(image)
      return value
    }
    func drawSprite(_ sprite: StageSprite) throws {
      // A pair sprite's foot is the canvas origin, not either cat's foot.
      // Keep the individual shadows at their actual feet across the whole joint.
      let shadowOwners = StageShadowOwners.select(
        sprite: sprite, pair: pair, pairShadows: pairShadows)
      for owner in shadowOwners where owner.castsShadow {
        let shadowWidth = max(
          1,
          (owner.shadowWidth ?? max(20, Double(owner.canvas.width) * owner.scale * 0.46))
            * owner.shadowScale)
        let anchor = owner.groundFoot ?? owner.foot
        let shadowHeight = 10 * owner.shadowScale
        let shadow = CGRect(
          x: anchor.x - shadowWidth / 2, y: anchor.y - shadowHeight / 2,
          width: shadowWidth, height: shadowHeight)
        encoder.setRenderPipelineState(shadowPipeline)
        var sr = normalized(shadow)
        encoder.setVertexBytes(&sr, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
        var shadowAlpha = Float(owner.shadowScale)
        encoder.setFragmentBytes(&shadowAlpha, length: MemoryLayout<Float>.stride, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
      }
      var tracker = turnTrackers[sprite.id] ?? TurnFadeTracker()
      let wasFacing = tracker.facing
      let turn = tracker.advance(to: sprite.facing, amount: sprite.turnProgress)
      if let wasFacing, wasFacing != sprite.facing {
        turnOrigins[sprite.id] = turn == nil ? nil : previousSprites[sprite.id]
      }
      if turn == nil && sprite.turnProgress == nil { turnOrigins[sprite.id] = nil }
      turnTrackers[sprite.id] = tracker
      let origin = turn.flatMap { _ in turnOrigins[sprite.id] }
      let oldRect = origin?.rect ?? sprite.rect
      let drawRect = origin == nil ? sprite.rect : sprite.rect.union(oldRect)
      func map(_ rect: CGRect) -> SIMD4<Float> {
        SIMD4(
          Float((rect.minX - drawRect.minX) / drawRect.width),
          Float((drawRect.maxY - rect.maxY) / drawRect.height), Float(rect.width / drawRect.width),
          Float(rect.height / drawRect.height))
      }
      encoder.setRenderPipelineState(sprite.rotation == 0 ? pipeline : rotatedPipeline)
      var rect = normalized(drawRect)
      encoder.setVertexBytes(&rect, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
      if sprite.rotation != 0 {
        let pivot = sprite.rotationPivot ?? WorldPoint(x: 0, y: 0)
        var rotation = SIMD4<Float>(
          Float(sprite.rotation), Float(size.width / size.height), Float(pivot.x), Float(pivot.y))
        encoder.setVertexBytes(&rotation, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
      }
      let oldPixels = origin?.frame ?? sprite.outgoing ?? sprite.frame
      encoder.setFragmentTexture(try texture(sprite.frame), index: 0)
      encoder.setFragmentTexture(try texture(oldPixels), index: 1)
      func isStraight(_ pixels: CVPixelBuffer) -> Bool {
        guard let mode = CVBufferCopyAttachment(pixels, kCVImageBufferAlphaChannelModeKey, nil)
        else { return false }
        return CFEqual(mode, kCVImageBufferAlphaChannelMode_StraightAlpha)
      }
      var amount = Float(turn?.amount ?? sprite.blend)
      var currentMap = map(sprite.rect)
      var oldMap = map(oldRect)
      var flags = SIMD4<Float>(
        sprite.facing == .left ? 1 : 0, (origin?.facing ?? sprite.facing) == .left ? 1 : 0,
        isStraight(sprite.frame) ? 1 : 0, isStraight(oldPixels) ? 1 : 0)
      encoder.setFragmentBytes(&amount, length: MemoryLayout<Float>.size, index: 0)
      encoder.setFragmentBytes(&currentMap, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
      encoder.setFragmentBytes(&oldMap, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
      encoder.setFragmentBytes(&flags, length: MemoryLayout<SIMD4<Float>>.stride, index: 3)
      previousSprites[sprite.id] = sprite
      if turn?.amount == 1 { turnOrigins[sprite.id] = nil }
      encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }
    func drawTransition(_ transition: StagePairTransition) throws {
      let single = [transition.first, transition.second].sorted { $0.foot.y > $1.foot.y }
      // Keep the two floor shadows stable throughout entry and exit.
      for sprite in single {
        let width = max(20, Double(sprite.canvas.width) * sprite.scale * 0.46)
        let shadow = CGRect(
          x: sprite.foot.x - width / 2, y: sprite.foot.y - 5, width: width, height: 10)
        encoder.setRenderPipelineState(shadowPipeline)
        var rect = normalized(shadow)
        encoder.setVertexBytes(&rect, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
        var shadowAlpha: Float = 1
        encoder.setFragmentBytes(&shadowAlpha, length: MemoryLayout<Float>.stride, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
      }
      let a = single[0]
      let b = single[1]
      let pair = transition.pair
      let drawRect = a.rect.union(b.rect).union(pair.rect)
      func map(_ r: CGRect) -> SIMD4<Float> {
        SIMD4(
          Float((r.minX - drawRect.minX) / drawRect.width),
          Float((drawRect.maxY - r.maxY) / drawRect.height), Float(r.width / drawRect.width),
          Float(r.height / drawRect.height))
      }
      func isStraight(_ pixels: CVPixelBuffer) -> Float {
        guard let mode = CVBufferCopyAttachment(pixels, kCVImageBufferAlphaChannelModeKey, nil)
        else { return 0 }
        return CFEqual(mode, kCVImageBufferAlphaChannelMode_StraightAlpha) ? 1 : 0
      }
      encoder.setRenderPipelineState(pairPipeline)
      var rect = normalized(drawRect)
      var amount = Float(transition.amount)
      var mapA = map(a.rect)
      var mapB = map(b.rect)
      var mapPair = map(pair.rect)
      var flips = SIMD4<Float>(
        a.facing == .left ? 1 : 0, b.facing == .left ? 1 : 0, pair.facing == .left ? 1 : 0, 0)
      var straight = SIMD4<Float>(
        isStraight(a.frame), isStraight(b.frame), isStraight(pair.frame), 0)
      encoder.setVertexBytes(&rect, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
      encoder.setFragmentTexture(try texture(a.frame), index: 0)
      encoder.setFragmentTexture(try texture(b.frame), index: 1)
      encoder.setFragmentTexture(try texture(pair.frame), index: 2)
      encoder.setFragmentBytes(&amount, length: MemoryLayout<Float>.stride, index: 0)
      encoder.setFragmentBytes(&mapA, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
      encoder.setFragmentBytes(&mapB, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
      encoder.setFragmentBytes(&mapPair, length: MemoryLayout<SIMD4<Float>>.stride, index: 3)
      encoder.setFragmentBytes(&flips, length: MemoryLayout<SIMD4<Float>>.stride, index: 4)
      encoder.setFragmentBytes(&straight, length: MemoryLayout<SIMD4<Float>>.stride, index: 5)
      encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }
    enum GroundItem {
      case sprite(StageSprite, Double)
      case transition(StagePairTransition, Double)
    }
    var items = sprites.filter { !$0.frontmost }.map {
      GroundItem.sprite($0, $0.groundFoot?.y ?? $0.foot.y)
    }
    if let pair {
      let y = pairShadows.map { $0.foot.y }.min() ?? pair.foot.y
      items.append(.sprite(pair, y))
    }
    items += foreground.filter { $0.groundFoot != nil && !$0.frontmost }.map {
      .sprite($0, $0.groundFoot!.y)
    }
    if let transition {
      items.append(.transition(transition, min(transition.first.foot.y, transition.second.foot.y)))
    }
    func depth(_ item: GroundItem) -> Double {
      switch item {
      case .sprite(_, let y), .transition(_, let y): return y
      }
    }
    for item in StageGroundDepth.backToFront(items, depth: depth) {
      switch item {
      case .sprite(let sprite, _): try drawSprite(sprite)
      case .transition(let transition, _): try drawTransition(transition)
      }
    }
    for sprite in sprites where sprite.frontmost { try drawSprite(sprite) }
    for sprite in foreground where sprite.frontmost || sprite.groundFoot == nil {
      try drawSprite(sprite)
    }
    encoder.endEncoding()
    let gate = onCompleted.map(FramePresentationGate.init)
    if let gate { drawable.addPresentedHandler { _ in gate.finish(true) } }
    command.present(drawable)
    let keep = HeldTextures(held)
    command.addCompletedHandler { buffer in
      _ = keep.values.count
      if buffer.status != .completed || buffer.error != nil { gate?.finish(false) }
    }
    command.commit()
    totalSubmissions += 1
    submissionCounter.record(at: ProcessInfo.processInfo.systemUptime)
  }
}
