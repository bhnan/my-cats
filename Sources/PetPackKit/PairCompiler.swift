import Foundation

public enum PairCompiler {
  private struct Template {
    let id: String
    let first: String
    let last: String
    let loop: Bool
    let capability: String
    let group: String
  }
  private static let templates: [Template] = [
    .init(
      id: "cuddle_in", first: "S", last: "D", loop: false, capability: "joint.cuddle.in",
      group: "cuddle"),
    .init(
      id: "cuddle_loop", first: "D", last: "D", loop: true, capability: "joint.cuddle.loop",
      group: "cuddle"),
    .init(
      id: "cuddle_out", first: "D", last: "S", loop: false, capability: "joint.cuddle.out",
      group: "cuddle"),
    .init(
      id: "groom_each_other", first: "T", last: "T", loop: false, capability: "joint.groom",
      group: "groom"),
    .init(
      id: "play_fight", first: "U", last: "U", loop: false, capability: "joint.playfight",
      group: "playfight"),
  ]
  private static let hubFiles = [
    "S": "pair_sleep_apart.png", "T": "pair_sit_side.png", "U": "pair_face_off.png",
    "D": "pair_cuddle.png",
  ]
  private struct Hub {
    let image: RasterImage
    let mask: AlphaMask
  }
  private struct Summary {
    let template: Template
    let first: PairMatch?
    let last: PairMatch?
    let firstIoU: Double
    let lastIoU: Double
    let fps: Double
    let frames: Int
    let loop: MotionAnalysis.Loop?
    let edgeFrames: [Int]
    let specks: AlphaMask.SpeckStats
  }
  private static func average(_ scales: [PairScale]) -> Double {
    scales.reduce(0) { $0 + $1.pairToSingle } / Double(scales.count)
  }
  private static func difference(_ scales: [PairScale]) -> Double {
    abs(scales[0].pairToSingle - scales[1].pairToSingle) / average(scales)
  }
  private static func manual(
    _ placements: [PairPlacement]?, _ scales: [PairOverrideScale]?, ids: Set<String>,
    references: [PairReference], width: Int, height: Int, field: String
  ) throws -> PairMatch? {
    guard placements != nil || scales != nil else { return nil }
    guard let placements, let scales, placements.count == 2, scales.count == 2,
      Set(placements.map(\.character)) == ids, Set(scales.map(\.character)) == ids,
      scales.allSatisfy({ $0.relativeHeight > 0 })
    else {
      throw PackValidationError(
        field, "manual endpoint needs placements and positive relative heights for both characters")
    }
    var absolute: [PairPlacement] = []
    var converted: [PairScale] = []
    for placement in placements {
      guard (0...1).contains(placement.foot.x), (0...1).contains(placement.foot.y),
        let reference = references.first(where: { $0.id == placement.character }),
        let raw = reference.rawPoses[placement.pose],
        let compiled = reference.poses[placement.pose],
        let ratio = scales.first(where: { $0.character == placement.character })?.relativeHeight
      else {
        throw PackValidationError(
          field,
          "manual placement requires normalized foot, valid pose and original single-character pose"
        )
      }
      let rawHeight =
        Double(try MaskGeometry.extent(MaskGeometry.mask(of: raw)).height) / Double(raw.height)
      let compiledHeight = Double(try MaskGeometry.extent(MaskGeometry.mask(of: compiled)).height)
      let observedHeight = rawHeight * ratio * Double(height)
      guard observedHeight > 0 else {
        throw PackValidationError(field, "invalid manual relative height")
      }
      converted.append(
        PairScale(character: placement.character, pairToSingle: compiledHeight / observedHeight))
      absolute.append(
        PairPlacement(
          character: placement.character,
          foot: PackPoint(
            x: placement.foot.x * Double(width), y: placement.foot.y * Double(height)),
          pose: placement.pose, facing: placement.facing))
    }
    return PairMatch(
      placements: absolute, scales: converted, confidence: -1, rawScaleRatios: [:], splitColumn: -1,
      splitForeground: 0)
  }
  private static func fitCanvas(_ image: RasterImage, scale: Double, width: Int, height: Int) throws
    -> RasterImage
  {
    let targetWidth = max(1, Int((Double(image.width) * scale).rounded()))
    let targetHeight = max(1, Int((Double(image.height) * scale).rounded()))
    guard targetWidth <= width, targetHeight <= height else {
      throw PackValidationError("pair.canvas", "scaled image exceeds common canvas")
    }
    let scaled = try image.resized(width: targetWidth, height: targetHeight)
    let left = (width - targetWidth) / 2
    let top = (height - targetHeight) / 2
    var out = [UInt8](repeating: 0, count: width * height * 4)
    for y in 0..<targetHeight {
      let source = y * targetWidth * 4
      let dest = ((y + top) * width + left) * 4
      out.replaceSubrange(
        dest..<(dest + targetWidth * 4), with: scaled.bgra[source..<(source + targetWidth * 4)])
    }
    return RasterImage(width: width, height: height, bgra: out)
  }
  private static func outputPlacement(
    _ placement: PairPlacement, scale: Double, offsetX: Double, offsetY: Double
  ) -> PairPlacement {
    PairPlacement(
      character: placement.character,
      foot: PackPoint(x: placement.foot.x * scale + offsetX, y: placement.foot.y * scale + offsetY),
      pose: placement.pose, facing: placement.facing)
  }
  private static func relative(_ match: PairMatch?, _ baseline: PairMatch?) -> [String: Double]? {
    guard let match, let baseline else { return nil }
    var result: [String: Double] = [:]
    for (id, value) in match.rawScaleRatios {
      if let base = baseline.rawScaleRatios[id], base > 0 { result[id] = value / base }
    }
    return result.isEmpty ? nil : result
  }
  @discardableResult public static func compile(
    input: URL, outputRoot: URL, characterIDs: [String]? = nil, characterRoot: URL? = nil
  ) throws -> URL {
    let fm = FileManager.default
    let all = try fm.contentsOfDirectory(
      at: characterRoot ?? outputRoot, includingPropertiesForKeys: nil
    ).filter { $0.pathExtension == "character" }.sorted {
      $0.lastPathComponent < $1.lastPathComponent
    }
    let packages = try all.filter { directory in
      guard let characterIDs else { return true }
      return characterIDs.contains(
        try PackCodec.readCharacter(
          Data(contentsOf: directory.appendingPathComponent("character.json"))
        ).value.id)
    }
    if let characterIDs, Set(characterIDs).count != 2 {
      throw PackValidationError("pair.characters", "expected two distinct character ids")
    }
    guard packages.count == 2 else {
      throw PackValidationError("pair.characters", "compile exactly two character packages first")
    }
    let ids = try packages.map {
      try PackCodec.readCharacter(Data(contentsOf: $0.appendingPathComponent("character.json")))
        .value.id
    }.sorted()
    let pairID = ids.joined(separator: "+")
    do {
      return try compileImpl(
        input: input, outputRoot: outputRoot, packages: packages, ids: ids, pairID: pairID)
    } catch {
      let entry = QualityEntry(
        clip: pairID, firstIoU: nil, lastIoU: nil, loopIoU: nil, edgeFrames: [], result: .fail,
        reasons: [String(describing: error)], firstThumbnail: nil, lastThumbnail: nil,
        pawThumbnail: nil)
      try? ReportWriter.write(
        QualityReport(format: "mycats.report/1", entries: [entry], result: .fail),
        to: outputRoot.appendingPathComponent("\(pairID).pair.failed"))
      throw error
    }
  }
  private static func compileImpl(
    input: URL, outputRoot: URL, packages: [URL], ids: [String], pairID: String
  ) throws -> URL {
    let fm = FileManager.default
    let sourceRoot = input.deletingLastPathComponent()
    let available = Set(try fm.contentsOfDirectory(atPath: input.path))
    var filenames: [String: String] = [:]
    for template in templates {
      if available.contains(template.id + ".mp4") {
        filenames[template.id] = template.id + ".mp4"
      } else if available.contains(template.id + ".mov") {
        filenames[template.id] = template.id + ".mov"
      } else {
        throw PackValidationError("pair.\(template.id).file", "missing MP4 or MOV")
      }
    }
    let hasRaw = ids.allSatisfy {
      fm.fileExists(atPath: sourceRoot.appendingPathComponent($0).path)
    }
    let references = try PairMatcher.references(
      packageDirectories: packages, sourceRoot: hasRaw ? sourceRoot : nil)
    let sourceOverride = input.appendingPathComponent("overrides.json")
    let existingOverride = outputRoot.appendingPathComponent("\(pairID).pair/overrides.json")
    let overrideURL = fm.fileExists(atPath: sourceOverride.path) ? sourceOverride : existingOverride
    let overrides =
      try fm.fileExists(atPath: overrideURL.path)
      ? PackCodec.readOverrides(Data(contentsOf: overrideURL)).value : nil
    if let overrides {
      for key in (overrides.pairClips ?? [:]).keys
      where !templates.contains(where: { $0.id == key }) {
        throw PackValidationError("overrides.pairClips.\(key)", "unknown clip")
      }
      guard overrides.gaitSpeeds.isEmpty else {
        throw PackValidationError("overrides.gaitSpeeds", "gait speed is not applicable to a pair")
      }
      for (key, value) in overrides.clips {
        guard let template = templates.first(where: { $0.id == key }) else {
          throw PackValidationError("overrides.clips.\(key)", "unknown pair clip")
        }
        guard value.firstFit == nil, value.lastFit == nil, value.pawPoints == nil,
          value.knownIssues == nil
        else {
          throw PackValidationError(
            "overrides.clips.\(key)", "use pairClips for pair placements and relative sizes")
        }
        if value.loopRange != nil && !template.loop {
          throw PackValidationError("overrides.clips.\(key).loopRange", "clip is not a loop")
        }
      }
    }
    var hubs: [String: Hub] = [:]
    for (name, file) in hubFiles {
      let original = try RasterImage.readPNG(input.appendingPathComponent(file))
      try InputValidation.image(
        width: original.width, height: original.height, aspect: .landscape16x9,
        minimumShortSide: 1024)
      var image = try original.resized(width: 360, height: 203)
      let mask = try image.extractForeground()
      hubs[name] = Hub(image: image, mask: mask)
    }
    var baseline: [String: PairMatch] = [:]
    for name in ["S", "T", "U"] {
      baseline[name] = try? PairMatcher.match(
        image: hubs[name]!.image, mask: hubs[name]!.mask, references: references)
    }
    var summaries: [Summary] = []
    for template in templates {
      let video = try VideoDecoder.decode(
        input.appendingPathComponent(filenames[template.id]!), aspect: .landscape16x9)
      guard let firstVideo = video.frames.first else {
        throw PackValidationError("pair.\(template.id).frames", "no frames")
      }
      let source = try firstVideo.detectMatteSource()
      var motion: [MotionFrame] = []
      var firstFrame: AnalyzedFrame?
      var lastFrame: AnalyzedFrame?
      var edges: [Int] = []
      var specks = AlphaMask.SpeckStats()
      for (index, original) in video.frames.enumerated() {
        var image = original
        let extracted = try image.extractForegroundWithStats(source: source)
        let mask = extracted.mask
        specks.add(extracted.stats)
        if !mask.touchedEdges().isEmpty { edges.append(index) }
        motion.append(ClipAnalysis.sample(original, mask))
        let frame = AnalyzedFrame(image: image, mask: mask)
        if index == 0 { firstFrame = frame }
        lastFrame = frame
      }
      let first = firstFrame!
      let last = lastFrame!
      let override = overrides?.pairClips?[template.id]
      let firstManual = try manual(
        override?.first, override?.firstScales, ids: Set(ids), references: references,
        width: first.image.width, height: first.image.height,
        field: "overrides.pairClips.\(template.id).first")
      let lastManual = try manual(
        override?.last, override?.lastScales, ids: Set(ids), references: references,
        width: last.image.width, height: last.image.height,
        field: "overrides.pairClips.\(template.id).last")
      if template.first == "D" && firstManual != nil {
        throw PackValidationError(
          "overrides.pairClips.\(template.id).first",
          "D is an internal pose, not a single-character entrance")
      }
      if template.last == "D" && lastManual != nil {
        throw PackValidationError(
          "overrides.pairClips.\(template.id).last",
          "D is an internal pose, not a single-character exit")
      }
      let firstMatch: PairMatch? =
        template.first == "D"
        ? nil
        : (try firstManual
          ?? PairMatcher.match(image: first.image, mask: first.mask, references: references))
      let lastMatch: PairMatch? =
        template.last == "D"
        ? nil
        : (try lastManual
          ?? PairMatcher.match(image: last.image, mask: last.mask, references: references))
      let firstIoU = MotionAnalysis.iou(first.mask, hubs[template.first]!.mask)
      let lastIoU = MotionAnalysis.iou(last.mask, hubs[template.last]!.mask)
      var loop: MotionAnalysis.Loop?
      if template.loop {
        let iou = MotionAnalysis.iou(motion[0].mask, motion[motion.count - 1].mask)
        if iou >= 0.97 {
          loop = MotionAnalysis.Loop(range: 0..<motion.count, iou: iou, meanRGBDifference: 0)
        } else {
          loop = MotionAnalysis.findLoop(motion, search: 0..<motion.count)
        }
        if let custom = overrides?.clips[template.id]?.loopRange {
          guard custom.start >= 0, custom.end <= motion.count, custom.end - custom.start >= 12
          else {
            throw PackValidationError(
              "overrides.clips.\(template.id).loopRange", "invalid interval")
          }
          loop = MotionAnalysis.Loop(
            range: custom.start..<custom.end,
            iou: MotionAnalysis.iou(
              motion[custom.start].mask, motion[min(custom.end, motion.count - 1)].mask),
            meanRGBDifference: 0)
        }
        if loop == nil {
          throw PackValidationError(
            "pair.\(template.id).loopRange", "cannot find loop; provide override")
        }
      }
      summaries.append(
        Summary(
          template: template, first: firstMatch, last: lastMatch, firstIoU: firstIoU,
          lastIoU: lastIoU, fps: video.sourceFrameRate, frames: motion.count, loop: loop,
          edgeFrames: edges, specks: specks))
    }
    guard let cuddle = summaries.first(where: { $0.template.id == "cuddle_in" })?.first,
      let groom = summaries.first(where: { $0.template.id == "groom_each_other" })?.first,
      let fight = summaries.first(where: { $0.template.id == "play_fight" })?.first
    else { throw PackValidationError("pair.entry", "missing entrance positions") }
    let groupScale = [
      "cuddle": average(cuddle.scales), "groom": average(groom.scales),
      "playfight": average(fight.scales),
    ]
    let largest = groupScale.values.max()!
    let canvasWidth = Int(ceil(360 * largest / 2)) * 2
    let canvasHeight = Int(ceil(203 * largest / 2)) * 2
    let staging = outputRoot.appendingPathComponent(
      ".\(pairID).pair-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: staging, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: staging) }
    var hubPaths: [String: String] = [:]
    for (name, hub) in hubs {
      let group = name == "T" ? "groom" : (name == "U" ? "playfight" : "cuddle")
      let image = try fitCanvas(
        hub.image, scale: groupScale[group]!, width: canvasWidth, height: canvasHeight)
      let file = "hubs/\(name).png"
      try image.writePNG(staging.appendingPathComponent(file))
      hubPaths[name] = file
    }
    let entryByGroup: [String: PairMatch] = ["cuddle": cuddle, "groom": groom, "playfight": fight]
    var clips: [PairClip] = []
    var masks: [CharacterMask] = []
    var reports: [QualityEntry] = []
    for summary in summaries {
      let template = summary.template
      let scale = groupScale[template.group]!
      let offsetX = (Double(canvasWidth) - 360 * scale) / 2
      let offsetY = (Double(canvasHeight) - 203 * scale) / 2
      let video = try VideoDecoder.decode(
        input.appendingPathComponent(filenames[template.id]!), aspect: .landscape16x9,
        analysisWidth: 720)
      guard video.frames.count == summary.frames else {
        throw PackValidationError(
          "pair.\(template.id).frames", "analysis and encoding counts differ")
      }
      let source = try video.frames[0].detectMatteSource()
      func rendered(_ index: Int) throws -> RasterImage {
        var image = video.frames[index]
        var mask = try image.extractForeground(source: source)
        if !mask.touchedEdges().isEmpty { _ = Alignment.fadeEdges(image: &image, mask: &mask) }
        return try fitCanvas(
          image, scale: scale * 360 / Double(image.width), width: canvasWidth, height: canvasHeight)
      }
      let interval = summary.loop?.range ?? (0..<summary.frames)
      let name = template.loop ? "loop" : "once"
      let file = "clips/\(template.id)/\(name).mov"
      var maskFrames: [AlphaMask] = []
      try SegmentEncoder.encode(
        output: staging.appendingPathComponent(file), width: canvasWidth, height: canvasHeight,
        frameCount: interval.count
      ) { index in
        let image = try rendered(interval.lowerBound + index)
        maskFrames.append(MaskGeometry.mask(of: image))
        return image
      }
      let maskFile = "masks/\(template.id).bin"
      try fm.createDirectory(
        at: staging.appendingPathComponent("masks"), withIntermediateDirectories: true)
      try MaskFile.encode(maskFrames).write(
        to: staging.appendingPathComponent(maskFile), options: .atomic)
      masks.append(
        CharacterMask(
          clip: template.id, file: maskFile, format: MaskFile.format, frames: maskFrames.count,
          width: 64, height: 64))
      let firstFile = "thumbnails/\(template.id)-first.png"
      let lastFile = "thumbnails/\(template.id)-last.png"
      try rendered(0).writePNG(staging.appendingPathComponent(firstFile))
      try rendered(summary.frames - 1).writePNG(staging.appendingPathComponent(lastFile))
      let groupEntry = entryByGroup[template.group]!
      let normalizedScales = groupEntry.scales.map {
        PairScale(character: $0.character, pairToSingle: $0.pairToSingle / scale)
      }
      let first = summary.first?.placements.map {
        outputPlacement($0, scale: scale, offsetX: offsetX, offsetY: offsetY)
      }
      let last = summary.last?.placements.map {
        outputPlacement($0, scale: scale, offsetX: offsetX, offsetY: offsetY)
      }
      let entryFade = summary.first.map { difference($0.scales) > 0.08 ? 6 : 3 }
      let exitFade = summary.last.map { difference($0.scales) > 0.08 ? 6 : 3 }
      let loopFade = summary.loop.map { $0.iou >= 0.97 ? 0 : ($0.iou >= 0.93 ? 3 : 6) }
      clips.append(
        PairClip(
          id: template.id, capabilities: [template.capability],
          segments: [PackSegment(name: name, file: file, frames: interval.count)], first: first,
          last: last, entryCrossfadeFrames: entryFade, exitCrossfadeFrames: exitFade,
          loopRange: summary.loop.map {
            PackFrameRange(start: $0.range.lowerBound, end: $0.range.upperBound)
          }, loopSeamCrossfadeFrames: loopFade, scales: normalizedScales, scaleGroup: template.group
        ))
      let entryRef = template.first == "D" ? nil : baseline[template.first]
      let exitRef = template.last == "D" ? nil : baseline[template.last]
      var deltas: [String: PackPoint] = [:]
      if let last {
        let entry = groupEntry.placements.map {
          outputPlacement($0, scale: scale, offsetX: offsetX, offsetY: offsetY)
        }
        for point in last {
          if let initial = entry.first(where: { $0.character == point.character }) {
            deltas[point.character] = PackPoint(
              x: point.foot.x - initial.foot.x, y: point.foot.y - initial.foot.y)
          }
        }
      }
      var metrics = PairQuality(
        firstConfidence: summary.first.flatMap { $0.confidence >= 0 ? $0.confidence : nil },
        lastConfidence: summary.last.flatMap { $0.confidence >= 0 ? $0.confidence : nil },
        firstSizeDifference: summary.first.map { difference($0.scales) },
        lastSizeDifference: summary.last.map { difference($0.scales) },
        firstRelativeToHub: relative(summary.first, entryRef),
        lastRelativeToHub: relative(summary.last, exitRef),
        exitFootDeltas: deltas.isEmpty ? nil : deltas)
      if template.group == "cuddle" {
        let a = hubs["D"]!.mask.alpha.filter { $0 >= 128 }.count
        let b = hubs["S"]!.mask.alpha.filter { $0 >= 128 }.count
        if b > 0 { metrics.dToSAreaScale = sqrt(Double(a) / Double(b)) }
      }
      var reasons: [String] = []
      var state: QualityEntry.Result = .pass
      if template.group == "cuddle", let estimate = metrics.dToSAreaScale {
        reasons.append("D/S 前景面积开方得到等效尺度 \(String(format:"%.3f",estimate))；未分离遮挡角色")
      }
      if summary.firstIoU < 0.9 || summary.lastIoU < 0.9 {
        state = .warning
        reasons.append("与双宠姿势参考重合偏低；站位来自视频实际出入口")
      }
      if let first = summary.first, difference(first.scales) > 0.08 {
        state = .warning
        reasons.append("两只单宠缩放差超过 8%，需切换淡入淡出")
      }
      if let last = summary.last, difference(last.scales) > 0.08 {
        state = .warning
        reasons.append("出口两只缩放差超过 8%")
      }
      if let loop = summary.loop, loop.iou < 0.93 {
        state = .warning
        reasons.append("循环接缝低于 0.93")
      }
      if !summary.edgeFrames.isEmpty {
        state = .warning
        reasons.append("存在出画帧，边缘渐隐")
      }
      if abs(summary.fps - 24) > 0.01 {
        state = .warning
        reasons.append("已从原帧率 \(summary.fps) 重采样到 24")
      }
      var report = QualityEntry(
        clip: template.id, firstIoU: summary.firstIoU, lastIoU: summary.lastIoU,
        loopIoU: summary.loop?.iou, edgeFrames: summary.edgeFrames, result: state, reasons: reasons,
        firstThumbnail: firstFile, lastThumbnail: lastFile, pawThumbnail: nil)
      report.firstPoseThumbnail = hubPaths[template.first]
      report.lastPoseThumbnail = hubPaths[template.last]
      report.specks = RemovedSpecks(
        distanceOnly: summary.specks.distanceOnly, belowOnly: summary.specks.belowOnly,
        both: summary.specks.both, removedPixels: summary.specks.removedPixels)
      report.pair = metrics
      report.sourceFrameRate = summary.fps
      report.loopRange = summary.loop.map {
        PackFrameRange(start: $0.range.lowerBound, end: $0.range.upperBound)
      }
      reports.append(report)
    }
    let package = PairPackage(
      format: "mycats.pair/1", id: pairID, characters: ids,
      canvas: PackSize(width: canvasWidth, height: canvasHeight), hubs: hubPaths, clips: clips,
      masks: masks)
    let data = try PackCodec.encode(package)
    _ = try PackCodec.readPair(data)
    try data.write(to: staging.appendingPathComponent("pair.json"), options: .atomic)
    if fm.fileExists(atPath: overrideURL.path) {
      try fm.copyItem(at: overrideURL, to: staging.appendingPathComponent("overrides.json"))
    }
    try ReportWriter.write(
      QualityReport(
        format: "mycats.report/1", entries: reports,
        result: reports.contains(where: { $0.result == .warning }) ? .warning : .pass), to: staging)
    _ = try PackageValidator.validate(at: staging)
    let output = outputRoot.appendingPathComponent("\(pairID).pair")
    let backup = outputRoot.appendingPathComponent(".\(pairID).pair-backup-\(UUID().uuidString)")
    if fm.fileExists(atPath: output.path) { try fm.moveItem(at: output, to: backup) }
    do {
      try fm.moveItem(at: staging, to: output)
      try? fm.removeItem(at: backup)
    } catch {
      if fm.fileExists(atPath: backup.path) { try? fm.moveItem(at: backup, to: output) }
      throw error
    }
    return output
  }
}
