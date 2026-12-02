import Core
import Foundation

public enum PairTimelineError: Error, CustomStringConvertible {
  case message(String)
  public var description: String {
    switch self {
    case .message(let message): return message
    }
  }
}

/// A finite pair sequence indexed by the same 24 Hz timeline as the cats.
/// The caller supplies elapsed ticks, so a late callback skips stale frames.
public struct PairTimeline: Sendable {
  /// A display-link callback is not itself a new pair frame.
  public static func shouldAdvance(sharedClockSteps: Int) -> Bool { sharedClockSteps > 0 }
  public struct Frame: Equatable, Sendable {
    public let reference: FrameReference
    /// 0 is two singles, 1 is the pair image.
    public let pairAmount: Double
    public let outgoing: FrameReference?
    public let seamAmount: Double
    public let next: FrameReference?
  }
  private struct Part: Sendable {
    let clip: PairClip, segment: PackSegment, maskOffset: Int
    var duration: Int { segment.frames }
  }
  private let parts: [Part], entryFade: Int, exitFade: Int
  public let scaleGroup: String, totalFrames: Int, exitTransitionStart: Int
  public let entry: [PairPlacement], exit: [PairPlacement]
  public init(package: PairPackage, capability: String, cuddleLoops: Int = 3) throws {
    func clip(_ capability: String) throws -> PairClip {
      guard let clip = package.clips.first(where: { $0.capabilities.contains(capability) }) else {
        throw PairTimelineError.message("missing pair capability: \(capability)")
      }
      return clip
    }
    let sequence: [PairClip]
    if capability == "joint.cuddle" {
      guard (3...6).contains(cuddleLoops) else {
        throw PairTimelineError.message("cuddle loops must be 3...6")
      }
      sequence =
        [try clip("joint.cuddle.in")]
        + Array(repeating: try clip("joint.cuddle.loop"), count: cuddleLoops) + [
          try clip("joint.cuddle.out")
        ]
    } else {
      sequence = [try clip(capability)]
    }
    guard let first = sequence.first, let last = sequence.last, let entry = first.first,
      let exit = last.last
    else { throw PairTimelineError.message("pair sequence lacks entrance or exit") }
    guard sequence.allSatisfy({ $0.scaleGroup == first.scaleGroup }) else {
      throw PairTimelineError.message("pair sequence uses different scale groups")
    }
    let expected = Dictionary(
      uniqueKeysWithValues: first.scales.map { ($0.character, $0.pairToSingle) })
    guard
      sequence.allSatisfy({
        Dictionary(uniqueKeysWithValues: $0.scales.map { ($0.character, $0.pairToSingle) })
          == expected
      })
    else { throw PairTimelineError.message("pair sequence has inconsistent scale factors") }
    var parts: [Part] = []
    for clip in sequence {
      var offset = 0
      for segment in clip.segments {
        guard segment.frames > 0 else { throw PairTimelineError.message("empty pair segment") }
        parts.append(Part(clip: clip, segment: segment, maskOffset: offset))
        offset += segment.frames
      }
    }
    guard !parts.isEmpty else { throw PairTimelineError.message("pair sequence is empty") }
    self.parts = parts
    self.entry = entry
    self.exit = exit
    scaleGroup = first.scaleGroup
    entryFade = first.entryCrossfadeFrames ?? 0
    exitFade = last.exitCrossfadeFrames ?? 0
    totalFrames = parts.reduce(0) { $0 + $1.duration }
    exitTransitionStart = max(0, totalFrames - exitFade)
  }
  /// In a cuddle chain the nearest authored safe exit is the end of the
  /// current loop iteration. The closing clip contains the two exit anchors.
  public func handlingExitPlan(at elapsed: Int) -> (loopEnd: Int, closingStart: Int)? {
    guard elapsed >= 0, elapsed < totalFrames else { return nil }
    var cursor = 0
    var loopEnd: Int?
    var closingStart: Int?
    for part in parts {
      let end = cursor + part.duration
      if elapsed >= cursor && elapsed < end && part.clip.capabilities.contains("joint.cuddle.loop") {
        loopEnd = end
      }
      if closingStart == nil && part.clip.capabilities.contains("joint.cuddle.out") {
        closingStart = cursor
      }
      cursor = end
    }
    guard let loopEnd, let closingStart else { return nil }
    return (loopEnd, closingStart)
  }
  public func frame(at elapsed: Int) -> Frame? {
    guard elapsed >= 0, elapsed < totalFrames else { return nil }
    var remaining = elapsed
    var index = 0
    while remaining >= parts[index].duration {
      remaining -= parts[index].duration
      index += 1
    }
    let part = parts[index]
    let ref = FrameReference(
      clip: part.clip.id, segment: part.segment.name, frame: remaining,
      maskFrame: part.maskOffset + remaining)
    let next: FrameReference?
    if index + 1 < parts.count {
      let p = parts[index + 1]
      next = FrameReference(
        clip: p.clip.id, segment: p.segment.name, frame: 0, maskFrame: p.maskOffset)
    } else {
      next = nil
    }
    var outgoing: FrameReference?
    var seam = 1.0
    if index > 0, remaining < (part.clip.loopSeamCrossfadeFrames ?? 0) {
      let previous = parts[index - 1]
      if previous.clip.id == part.clip.id && part.segment.name == "loop" {
        outgoing = FrameReference(
          clip: previous.clip.id, segment: previous.segment.name, frame: previous.duration - 1,
          maskFrame: previous.maskOffset + previous.duration - 1)
        seam = Double(remaining + 1) / Double(part.clip.loopSeamCrossfadeFrames!)
      }
    }
    var amount = 1.0
    if entryFade > 0 && elapsed < entryFade { amount = Double(elapsed + 1) / Double(entryFade) }
    if exitFade > 0 && elapsed >= totalFrames - exitFade {
      amount = min(amount, Double(totalFrames - elapsed - 1) / Double(exitFade))
    }
    return Frame(
      reference: ref, pairAmount: amount, outgoing: outgoing, seamAmount: seam, next: next)
  }
}
