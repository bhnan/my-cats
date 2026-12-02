import Foundation

public struct AnalyzedFrame {
  public let image: RasterImage
  public let mask: AlphaMask
}
public struct ClipAnalysisResult {
  public let frames: [AnalyzedFrame]
  public let motion: [MotionFrame]
  public let firstFit: MaskFitting.Similarity
  public let lastFit: MaskFitting.Similarity
  public let movingRange: Range<Int>?
  public let gaitColorThreshold: Double?
  public let stableRange: Range<Int>?
  public let loop: MotionAnalysis.Loop?
  public let shortLoop: MotionAnalysis.Loop?
  public let longLoop: MotionAnalysis.Loop?
  public let longLoopEligible: Bool
  public let crossfadeFrames: Int
  public let edgeFrames: [Int]
  public let specks: AlphaMask.SpeckStats
}

public enum ClipAnalysis {
  static func sample(_ original: RasterImage, _ mask: AlphaMask, size: Int = 120) -> MotionFrame {
    var a = [UInt8](repeating: 0, count: size * size)
    var rgb = [UInt8](repeating: 0, count: size * size * 3)
    for y in 0..<size {
      for x in 0..<size {
        let sx = min(
          original.width - 1, Int((Double(x) + 0.5) * Double(original.width) / Double(size)))
        let sy = min(
          original.height - 1, Int((Double(y) + 0.5) * Double(original.height) / Double(size)))
        let src = sy * original.width + sx
        let dst = y * size + x
        let p = src * 4
        a[dst] = mask.alpha[src]
        rgb[dst * 3] = original.bgra[p + 2]
        rgb[dst * 3 + 1] = original.bgra[p + 1]
        rgb[dst * 3 + 2] = original.bgra[p]
      }
    }
    return MotionFrame(mask: AlphaMask(width: size, height: size, alpha: a), rgb: rgb)
  }
  /// Frames and pose masks must share the analysis canvas size.
  public static func analyze(
    video: DecodedVideo, template: TemplateClip, firstPose: AlphaMask, lastPose: AlphaMask,
    allowMissingLoop: Bool = false
  ) throws -> ClipAnalysisResult {
    guard let first = video.frames.first else {
      throw PackValidationError("video.frames", "no decoded frames")
    }
    guard first.width == firstPose.width, first.height == firstPose.height,
      first.width == lastPose.width, first.height == lastPose.height
    else { throw PackValidationError("poses", "analysis canvas mismatch") }
    let source = try first.detectMatteSource()
    var analyzed: [AnalyzedFrame] = []
    var motion: [MotionFrame] = []
    var edges: [Int] = []
    var specks = AlphaMask.SpeckStats()
    for (index, original) in video.frames.enumerated() {
      var image = original
      let extracted = try image.extractForegroundWithStats(source: source)
      let mask = extracted.mask
      specks.add(extracted.stats)
      if !mask.touchedEdges().isEmpty { edges.append(index) }
      let sample = sample(original, mask)
      analyzed.append(AnalyzedFrame(image: image, mask: mask))
      motion.append(sample)
    }
    guard let start = analyzed.first, let end = analyzed.last,
      let fit0 = MaskFitting.fit(reference: firstPose, observed: start.mask),
      let fit1 = MaskFitting.fit(reference: lastPose, observed: end.mask)
    else { throw PackValidationError("clips.\(template.id).fit", "empty mask or cannot fit") }
    var loop: MotionAnalysis.Loop?
    var shortLoop: MotionAnalysis.Loop?
    var longLoop: MotionAnalysis.Loop?
    var longLoopEligible = false
    var moving: Range<Int>?
    var gaitColorThreshold: Double?
    var stable: Range<Int>?
    if template.type == "gait" {
      // 0.002 is 0.51/255: measured stalk RGB deltas begin at 0.00247.
      let ranges = MotionAnalysis.gaitRange(motion)
      let range = ranges.moving
      gaitColorThreshold = ranges.colorThreshold
      moving = range
      let steady = ranges.stable
      stable = steady
      shortLoop = MotionAnalysis.findLoop(motion, search: steady)
      if let short = shortLoop {
        let comparison = MotionAnalysis.findFullCycle(motion, search: steady, short: short)
        longLoop = comparison.candidate
        longLoopEligible = comparison.eligible
        loop = comparison.eligible ? comparison.candidate : short
      }
      if loop == nil && !allowMissingLoop {
        throw PackValidationError(
          "clips.\(template.id).loopRange", "no gait loop of 12–72 frames in stable range")
      }
    } else if template.type == "loop" {
      let score = MotionAnalysis.iou(motion[0].mask, motion[motion.count - 1].mask)
      if score >= 0.97 {
        loop = MotionAnalysis.Loop(range: 0..<motion.count, iou: score, meanRGBDifference: 0)
      } else {
        loop = MotionAnalysis.findLoop(motion, search: 0..<motion.count)
        if loop == nil && !allowMissingLoop {
          throw PackValidationError("clips.\(template.id).loopRange", "no loop of 12–72 frames")
        }
      }
    }
    let seam = loop?.iou ?? 1
    let crossfade = seam >= 0.97 ? 0 : (seam >= 0.93 ? 3 : 6)
    return ClipAnalysisResult(
      frames: analyzed, motion: motion, firstFit: fit0, lastFit: fit1, movingRange: moving,
      gaitColorThreshold: gaitColorThreshold, stableRange: stable, loop: loop, shortLoop: shortLoop,
      longLoop: longLoop,
      longLoopEligible: longLoopEligible, crossfadeFrames: crossfade, edgeFrames: edges,
      specks: specks)
  }
}
