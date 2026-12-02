import Core
import CoreVideo
import Foundation
import Mind
import PetPackKit
import Stage

/// Decodes pair frames off the main thread and presents the frame selected by
/// the shared global 24 Hz clock. The timeline starts only after prewarming.
@MainActor public final class PairPlayer {
  public let package: PairPackage, root: URL, decoder: PersistentDecoder,
    provider: AsyncFrameProvider
  private let masks: [String: [AlphaMask]]
  private(set) var lastSprite: StageSprite?
  public init(package: PairPackage, root: URL) throws {
    self.package = package
    self.root = root
    decoder = try PersistentDecoder(pair: package, root: root)
    provider = AsyncFrameProvider(decoder: decoder, pair: package)
    var all: [String: [AlphaMask]] = [:]
    for mask in package.masks {
      all[mask.clip] = try MaskFile.decode(Data(contentsOf: root.appendingPathComponent(mask.file)))
    }
    masks = all
  }
  public func prewarm(_ timeline: PairTimeline) -> Bool {
    guard let first = timeline.frame(at: 0) else { return false }
    return provider.frame(
      clip: first.reference.clip, segment: first.reference.segment, index: first.reference.frame)
      != nil
  }
  public func sprite(timeline: PairTimeline, elapsed: Int, layout: PairLayout) throws -> (
    StageSprite, Double
  )? {
    guard let frame = timeline.frame(at: elapsed) else { return nil }
    let ref = frame.reference
    let next = frame.next
    if let error = provider.error { throw StageDecodeError.message("pair decode: \(error)") }
    guard
      let pixel = provider.frame(
        clip: ref.clip, segment: ref.segment, index: ref.frame,
        next: next.map { (clip: $0.clip, segment: $0.segment) })
    else { return nil }
    let outgoing = frame.outgoing.flatMap {
      provider.frame(clip: $0.clip, segment: $0.segment, index: $0.frame, ahead: 0)
    }
    guard let clipMasks = masks[ref.clip], clipMasks.indices.contains(ref.maskFrame) else {
      throw StageDecodeError.message("missing pair mask \(ref.clip):\(ref.maskFrame)")
    }
    let sprite = StageSprite(
      id: package.id, foot: layout.origin, facing: layout.mirrored ? .left : .right,
      canvas: package.canvas, anchor: PackPoint(x: 0, y: Double(package.canvas.height)),
      scale: layout.scale, frame: pixel, outgoing: outgoing, blend: frame.seamAmount,
      mask: clipMasks[ref.maskFrame], label: "\(ref.clip) / \(ref.segment) / \(ref.frame)",
      reference: ref, mirrorAxisX: Double(package.canvas.width) / 2)
    lastSprite = sprite
    return (sprite, frame.pairAmount)
  }
}
