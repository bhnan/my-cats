import Foundation

public enum CharacterCompiler {
  private struct PoseData {
    let name: String
    let image: RasterImage
    let mask: AlphaMask
    let foot: PackPoint
  }
  private struct Summary {
    let template: TemplateClip
    let firstFit: MaskFitting.Similarity
    let lastFit: MaskFitting.Similarity
    let frameCount: Int
    let frameRate: Double
    let duration: Double
    let moving: Range<Int>?
    let stable: Range<Int>?
    let loop: MotionAnalysis.Loop?
    let shortLoop: MotionAnalysis.Loop?
    let longLoop: MotionAnalysis.Loop?
    let trim: Range<Int>
    let colorFallback: Bool
    let appendixFirstIoU: Double?
    let appendixLastIoU: Double?
    let fade: Int
    let edges: [Int]
    let specks: AlphaMask.SpeckStats
    let reasons: [String]
    let knownIssues: [String]
    let result: QualityEntry.Result
  }
  private static func range(_ x: Range<Int>?) -> PackFrameRange? {
    x.map { PackFrameRange(start: $0.lowerBound, end: $0.upperBound) }
  }
  private static func fitValue(_ fit: MaskFitting.Similarity, layout: CanvasLayout) -> OverrideFit {
    // Report the observed displacement expressed in final canvas pixel units.
    OverrideFit(
      scale: fit.scale, translateX: fit.translateX / fit.scale * layout.scale,
      translateY: fit.translateY / fit.scale * layout.scale)
  }
  private static func durationRange(_ id: String) -> ClosedRange<Double>? {
    switch id {
    case "idle", "groom", "sleep": return 3...5
    case "tapped", "swat": return 1.5...3
    case "petted", "lie_down", "wake_up": return 2...4
    case "stand_up", "sit_down", "walk", "bat": return 1...2
    case "sniff", "pounce", "jump_catch": return 2...3
    case "run": return 0.8...1.2
    default: return nil
    }
  }
  /// Upper duration targets from 002 assets tables, by character. Old clips
  /// retain their 001 target ranges.
  static func targetDuration(_ id: String, character: String) -> Double? {
    let common: [String: Double] = [
      "dangle": 3, "held": 3, "alert": 3, "eat": 3,
      "stalk_in": 1, "stalk": 2, "ambush": 2.5, "cower_in": 1, "cower": 3,
      "cower_out": 3, "beg": 3, "sniff_air": 2, "flinch": 1,
      "startle": 1.5, "startle_sleep": 1.5, "zoom_start": 2, "zoom_run": 1,
      "skid": 1.5, "jump_up": 1, "jump_air": 1, "jump_land": 1, "zoom_end": 3,
      "squirm_out": 2,
    ]
    let xiaodongxi = character == "xiaodongxi"
    switch id {
    case "pickup_sit", "pickup_stand", "hold_sit", "hold_stand": return xiaodongxi ? 2 : 1.5
    case "pickup_sleep", "hold_sleep": return id == "hold_sleep" && xiaodongxi ? 2.5 : 2
    case "land": return xiaodongxi ? 3.5 : 1.5
    case "hold_down": return xiaodongxi ? 3 : 1.5
    case "eat_start": return xiaodongxi ? 1.2 : 1.5
    case "eat_end": return xiaodongxi ? 3 : 2
    case "alert": return xiaodongxi ? 3 : 2
    default: return common[id] ?? durationRange(id)?.upperBound
    }
  }
  private static func frameState(_ s: Summary, poses: [String: PoseData], index: Int)
    -> AlignmentState
  {
    let start = poses[s.template.fromPose]!
    let end = poses[s.template.toPose]!
    // A jump retains the same camera transform at both ends.
    let last = s.template.inPlaceJump || s.template.type == "jump" ? s.firstFit : s.lastFit
    return Alignment.state(
      first: s.firstFit, last: last, firstFoot: start.foot, lastFoot: end.foot,
      index: max(0, min(s.trim.count - 1, index - s.trim.lowerBound)), count: s.trim.count)
  }
  private static func scaled(_ state: AlignmentState, by factor: Double) -> AlignmentState {
    AlignmentState(
      scale: state.scale, translateX: state.translateX * factor,
      translateY: state.translateY * factor,
      anchor: PackPoint(x: state.anchor.x * factor, y: state.anchor.y * factor))
  }
  private static func scaled(_ layout: CanvasLayout, by factor: Double) -> CanvasLayout {
    CanvasLayout(
      width: layout.width, height: layout.height, scale: layout.scale / factor,
      offsetX: layout.offsetX, offsetY: layout.offsetY)
  }
  private static func reportError(_ error: Error, id: String, outputRoot: URL) {
    let out = outputRoot.appendingPathComponent("\(id).failed", isDirectory: true)
    let entry = QualityEntry(
      clip: id, firstIoU: nil, lastIoU: nil, loopIoU: nil, edgeFrames: [], result: .fail,
      reasons: [String(describing: error)], firstThumbnail: nil, lastThumbnail: nil,
      pawThumbnail: nil)
    try? ReportWriter.write(
      QualityReport(format: "mycats.report/1", entries: [entry], result: .fail), to: out)
  }
  /// Compiles one cat template directory. Writes failures separately to
  /// <id>.failed/ without replacing a previously validated package.
  @discardableResult public static func compile(input: URL, outputRoot: URL) throws -> URL {
    var id = input.lastPathComponent
    do {
      let sourceURL = input.appendingPathComponent("character.json")
      let source =
        try FileManager.default.fileExists(atPath: sourceURL.path)
        ? PackCodec.readCharacterSource(Data(contentsOf: sourceURL)) : nil
      if let source { id = source.value.id }
      return try compileImpl(input: input, outputRoot: outputRoot, id: id, source: source)
    } catch {
      reportError(error, id: id, outputRoot: outputRoot)
      throw error
    }
  }
  private static func compileImpl(
    input: URL, outputRoot: URL, id: String, source: PackReadResult<CharacterSource>?
  ) throws -> URL {
    let fm = FileManager.default
    let files = Set(try fm.contentsOfDirectory(atPath: input.path))
    let phase2 = files.contains("personality.json") || files.contains("base_dangle.png")
    let personalityV2: [String: PackJSON]?
    if phase2 {
      let url = input.appendingPathComponent("personality.json")
      if fm.fileExists(atPath: url.path) {
        let value = try JSONDecoder().decode([String: PackJSON].self, from: Data(contentsOf: url))
        guard value["format"] == .string("meowyard.personality/1") else {
          throw PackValidationError("personality.format", "expected meowyard.personality/1")
        }
        personalityV2 = value
      } else {
        personalityV2 = [
          "scriptWeights": .object([:]), "startle": .number(0),
          "holdToleranceSec": .number(0), "foodGait": .string("walk"),
        ]
      }
    } else {
      personalityV2 = nil
    }
    let templates: [TemplateClip]
    let poseFiles: [String: String]
    let purposes: [String: CharacterPose.Purpose]
    if let source {
      templates = source.value.clips.map { clip in
        TemplateClip(
          id: clip.id, fromPose: clip.fromPose, toPose: clip.toPose, type: clip.type.rawValue,
          capability: clip.capabilities[0], sourceFile: clip.file,
          additionalCapabilities: Array(clip.capabilities.dropFirst()),
          declaredGaitSpeed: clip.gaitSpeed, strikeDirection: clip.strikeDirection,
          inPlaceJump: clip.inPlaceJump ?? false)
      }
      poseFiles = Dictionary(uniqueKeysWithValues: source.value.poses.map { ($0.name, $0.image) })
      purposes = Dictionary(uniqueKeysWithValues: source.value.poses.map { ($0.name, $0.purpose) })
    } else {
      templates = try CatTemplate.select(availableFiles: files)
      poseFiles = CatTemplate.poseFiles
      purposes = [
        "front": .rest, "side": .move, "sleep": .sleep, "dangle": .held,
        "held": .held, "eat": .eat, "crouch": .low, "leap": .air,
      ]
    }
    if let jump = templates.first(where: { $0.type == "jump" }) {
      throw PackValidationError(
        "clips.\(jump.id).type", "jump takeoff/air/land segmentation is not available in M2")
    }
    let sourceOverride = input.appendingPathComponent("overrides.json")
    let existingOverride = outputRoot.appendingPathComponent("\(id).character/overrides.json")
    let overrideURL = fm.fileExists(atPath: sourceOverride.path) ? sourceOverride : existingOverride
    let overrides =
      try fm.fileExists(atPath: overrideURL.path)
      ? PackCodec.readOverrides(Data(contentsOf: overrideURL)).value : nil
    if let overrides {
      let ids = Set(templates.map(\.id))
      for key in overrides.clips.keys where !ids.contains(key) {
        throw PackValidationError("overrides.clips.\(key)", "unknown clip")
      }
      for key in overrides.gaitSpeeds.keys
      where !templates.contains(where: { $0.id == key && $0.type == "gait" }) {
        throw PackValidationError("overrides.gaitSpeeds.\(key)", "unknown gait")
      }
      if !(overrides.pairClips ?? [:]).isEmpty {
        throw PackValidationError(
          "overrides.pairClips", "pair overrides are not applicable to a character")
      }
      for (key, value) in overrides.clips
      where value.pawPoints != nil
        && !templates.contains(where: { $0.id == key && $0.type == "strike" })
      {
        throw PackValidationError(
          "overrides.clips.\(key).pawPoints", "paw override requires a strike clip")
      }
    }
    let used = Set(templates.flatMap { [$0.fromPose, $0.toPose] })
    var poses: [String: PoseData] = [:]
    var allBounds: AlignmentBounds?
    for name in used.sorted() {
      let path = input.appendingPathComponent(poseFiles[name]!)
      let original = try RasterImage.readPNG(path)
      try InputValidation.image(
        width: original.width, height: original.height, aspect: .square, minimumShortSide: 1024)
      var image = try original.resized(width: 360, height: 360)
      let mask = try image.extractForeground()
      let foot = try name == "leap" ? Alignment.lowestRowMidpoint(mask) : Alignment.foot(mask)
      let pose = PoseData(name: name, image: image, mask: mask, foot: foot)
      poses[name] = pose
      let state = AlignmentState(scale: 1, translateX: 0, translateY: 0, anchor: foot)
      guard let bounds = Alignment.bounds(mask: mask, state: state) else {
        throw PackValidationError("poses.\(name)", "empty foreground")
      }
      if allBounds == nil { allBounds = bounds } else { allBounds!.include(bounds) }
    }
    var summaries: [Summary] = []
    for template in templates {
      let video = try VideoDecoder.decode(
        input.appendingPathComponent(template.filename), aspect: .square)
      let override = overrides?.clips[template.id]
      let analysis = try ClipAnalysis.analyze(
        video: video, template: template, firstPose: poses[template.fromPose]!.mask,
        lastPose: poses[template.toPose]!.mask, allowMissingLoop: override?.loopRange != nil)
      func chosen(
        _ value: OverrideFit?, default fallback: MaskFitting.Similarity, reference: AlphaMask,
        observed: AlphaMask, field: String
      ) throws -> MaskFitting.Similarity {
        guard let value else { return fallback }
        guard value.scale > 0 else {
          throw PackValidationError(field + ".scale", "must be positive")
        }
        let dx = value.translateX * Double(observed.width)
        let dy = value.translateY * Double(observed.height)
        let score = MaskFitting.score(
          reference: reference, observed: observed, scale: value.scale, translateX: dx,
          translateY: dy)
        return MaskFitting.Similarity(
          scale: value.scale, translateX: dx, translateY: dy, iou: score)
      }
      var first = try chosen(
        override?.firstFit, default: analysis.firstFit, reference: poses[template.fromPose]!.mask,
        observed: analysis.frames.first!.mask, field: "overrides.clips.\(template.id).firstFit")
      var last = try chosen(
        override?.lastFit, default: analysis.lastFit, reference: poses[template.toPose]!.mask,
        observed: analysis.frames.last!.mask, field: "overrides.clips.\(template.id).lastFit")
      var trim = 0..<analysis.frames.count
      var colorFallback = analysis.gaitColorThreshold != nil
      if phase2 && ["once", "strike"].contains(template.type) {
        func fitAt(_ index: Int, pose: AlphaMask, override: OverrideFit?) -> MaskFitting.Similarity?
        {
          let frame = analysis.frames[index].mask
          if let override {
            let dx = override.translateX * Double(frame.width)
            let dy = override.translateY * Double(frame.height)
            return MaskFitting.Similarity(
              scale: override.scale, translateX: dx, translateY: dy,
              iou: MaskFitting.score(
                reference: pose, observed: frame, scale: override.scale,
                translateX: dx, translateY: dy))
          }
          return MaskFitting.fit(reference: pose, observed: frame)
        }
        let result = TransitionTrim.choose(
          frames: analysis.motion,
          firstOverlap: {
            fitAt($0, pose: poses[template.fromPose]!.mask, override: override?.firstFit)?.iou ?? 0
          },
          lastOverlap: {
            fitAt($0, pose: poses[template.toPose]!.mask, override: override?.lastFit)?.iou ?? 0
          })
        trim = result.range
        colorFallback = result.usedColorFallback
        if let custom = override?.trim {
          guard custom.leadingFrames >= 0, custom.trailingFrames >= 0,
            custom.leadingFrames + custom.trailingFrames < analysis.frames.count
          else {
            throw PackValidationError("overrides.clips.\(template.id).trim", "invalid trim")
          }
          trim = custom.leadingFrames..<(analysis.frames.count - custom.trailingFrames)
        }
        if let pawPoints = override?.pawPoints, !pawPoints.isEmpty {
          let firstPaw = pawPoints.map(\.frame).min()!
          let lastPaw = pawPoints.map(\.frame).max()!
          guard firstPaw >= 0 && lastPaw < analysis.frames.count else {
            throw PackValidationError(
              "overrides.clips.\(template.id).pawPoints", "source frame outside clip")
          }
          trim = min(trim.lowerBound, firstPaw)..<max(trim.upperBound, lastPaw + 1)
        }
        guard
          let a = fitAt(
            trim.lowerBound, pose: poses[template.fromPose]!.mask, override: override?.firstFit),
          let b = fitAt(
            trim.upperBound - 1, pose: poses[template.toPose]!.mask, override: override?.lastFit)
        else {
          throw PackValidationError("clips.\(template.id).trim", "cannot fit trimmed boundaries")
        }
        first = a
        last = b
        if (trim.lowerBound > 0 || trim.upperBound < analysis.frames.count)
          && (first.iou < 0.93 || last.iou < 0.93)
        {
          trim = 0..<analysis.frames.count
          guard
            let originalFirst = fitAt(
              0, pose: poses[template.fromPose]!.mask, override: override?.firstFit),
            let originalLast = fitAt(
              analysis.frames.count - 1, pose: poses[template.toPose]!.mask,
              override: override?.lastFit)
          else {
            throw PackValidationError("clips.\(template.id).trim", "cannot fit original boundaries")
          }
          first = originalFirst
          last = originalLast
        }
      }
      var loop = analysis.loop
      if let custom = override?.loopRange {
        guard template.type == "gait" || template.type == "loop" else {
          throw PackValidationError(
            "overrides.clips.\(template.id).loopRange", "clip is not a loop or gait")
        }
        guard custom.start >= 0, custom.end > custom.start, custom.end <= analysis.motion.count,
          custom.end - custom.start >= 12
        else {
          throw PackValidationError(
            "overrides.clips.\(template.id).loopRange", "invalid frame interval")
        }
        let seamIndex = min(custom.end, analysis.motion.count - 1)
        let score = MotionAnalysis.iou(
          analysis.motion[custom.start].mask, analysis.motion[seamIndex].mask)
        loop = MotionAnalysis.Loop(
          range: custom.start..<custom.end, iou: score, meanRGBDifference: 0)
      }
      let fade = (loop?.iou ?? 1) >= 0.97 ? 0 : ((loop?.iou ?? 1) >= 0.93 ? 3 : 6)
      var reasons: [String] = []
      var result: QualityEntry.Result = .pass
      if first.iou < 0.90 || last.iou < 0.90 {
        result = .fail
        reasons.append("首尾拟合低于 0.90")
      } else if first.iou < 0.94 || last.iou < 0.94 {
        result = .warning
        reasons.append("首尾拟合低于 0.94，衔接淡入淡出 4 帧")
      }
      if phase2 && ["once", "strike"].contains(template.type)
        && (first.iou < 0.93 || last.iou < 0.93)
      {
        if result == .pass { result = .warning }
        reasons.append("原始首尾拟合不足 0.93，无法在保持 0.93 的前提下剪除")
      }
      if let loop, loop.iou < 0.93 {
        if result != .fail { result = .warning }
        reasons.append("循环接缝低于 0.93，淡入淡出 6 帧")
      }
      if !analysis.edgeFrames.isEmpty {
        if result == .pass { result = .warning }
        reasons.append("存在出画帧，边缘渐隐 3%")
      }
      if let expected = durationRange(template.id), !expected.contains(video.duration) {
        if result == .pass { result = .warning }
        reasons.append("原时长 \(String(format:"%.3f",video.duration)) 秒不在素材表范围")
      }
      if abs(video.sourceFrameRate - 24) > 0.01 {
        if result == .pass { result = .warning }
        reasons.append("原帧率 \(String(format:"%.3f",video.sourceFrameRate))，已按时间最近帧重采样到 24 fps")
      }
      if let threshold = analysis.gaitColorThreshold {
        reasons.append(
          "低动作量步态使用颜色变化阈值 \(threshold)；夏树 stalk 实测遮罩峰值 0.00933、颜色平滑值最低约 0.00247，阈值 0.002 避免将其运动误判静止"
        )
        if result == .pass { result = .warning }
      }
      if override != nil { reasons.append("已应用人工覆盖") }
      if template.type == "strike" {
        let direction =
          template.strikeDirection
          ?? String(template.capability.split(separator: ".").last ?? "forward")
        if override?.pawPoints != nil {
          reasons.append("爪子轨迹：已手动核对")
        } else if PawReview.needsReview(id: template.id, direction: direction) {
          if result == .pass { result = .warning }
          reasons.append("需要核对爪子轨迹")
        } else {
          reasons.append("爪子轨迹：自动方向投影")
        }
      }
      let knownIssues = override?.knownIssues ?? []
      if !knownIssues.isEmpty && result == .pass { result = .warning }
      func appendixIoU(poseName: String, observed: AlphaMask) -> Double {
        let legacy = ["front", "side", "sleep"].contains(poseName)
        return MaskFitting.score(
          reference: poses[poseName]!.mask, observed: observed,
          scale: legacy ? 0.7 : 1, translateX: 0, translateY: 0)
      }
      let isAppendixClip = phase2 && CatTemplate.phase2Clips.contains { $0.id == template.id }
      let appendixFirst =
        isAppendixClip
        ? appendixIoU(poseName: template.fromPose, observed: analysis.frames.first!.mask) : nil
      let appendixLast =
        isAppendixClip
        ? appendixIoU(poseName: template.toPose, observed: analysis.frames.last!.mask) : nil
      let summary = Summary(
        template: template, firstFit: first, lastFit: last, frameCount: analysis.frames.count,
        frameRate: video.sourceFrameRate, duration: video.duration, moving: analysis.movingRange,
        stable: analysis.stableRange, loop: loop, shortLoop: analysis.shortLoop,
        longLoop: analysis.longLoop, trim: trim, colorFallback: colorFallback,
        appendixFirstIoU: appendixFirst, appendixLastIoU: appendixLast, fade: fade,
        edges: analysis.edgeFrames,
        specks: analysis.specks, reasons: reasons, knownIssues: knownIssues, result: result)
      for (index, frame) in analysis.frames.enumerated() where trim.contains(index) {
        let state = frameState(summary, poses: poses, index: index)
        if let bounds = Alignment.bounds(mask: frame.mask, state: state) {
          if allBounds == nil { allBounds = bounds } else { allBounds!.include(bounds) }
        }
      }
      summaries.append(summary)
    }
    if let failed = summaries.first(where: { $0.result == .fail }) {
      throw PackValidationError(
        "clips.\(failed.template.id).fit",
        "first IoU \(failed.firstFit.iou), last IoU \(failed.lastFit.iou); below 0.90")
    }
    guard let bounds = allBounds else { throw PackValidationError("canvas", "no content") }
    let layout = try Alignment.layout(bounds: bounds)
    let output = outputRoot.appendingPathComponent("\(id).character", isDirectory: true)
    try fm.createDirectory(at: outputRoot, withIntermediateDirectories: true)
    let staging = outputRoot.appendingPathComponent(
      ".\(id).character-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: staging, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: staging) }
    let gripSittingHeight =
      try poses["front"].map { Double(try MaskGeometry.extent($0.mask).height) * layout.scale } ?? 0
    if let grips = overrides?.grips {
      for name in grips.keys where name != "dangle" && name != "held" {
        throw PackValidationError(
          "overrides.grips.\(name)", "only dangle and held poses support grip")
      }
    }
    var poseRecords: [CharacterPose] = []
    var poseMasks: [String: AlphaMask] = [:]
    for name in used.sorted() {
      let pose = poses[name]!
      let original = try RasterImage.readPNG(input.appendingPathComponent(poseFiles[name]!))
      var high = try original.resized(width: 640, height: 640)
      _ = try high.extractForeground()
      let factor = 640.0 / 360.0
      let state = AlignmentState(
        scale: 1, translateX: 0, translateY: 0,
        anchor: PackPoint(x: pose.foot.x * factor, y: pose.foot.y * factor))
      let image = Alignment.render(high, state: state, layout: scaled(layout, by: factor))
      let mask = MaskGeometry.mask(of: image)
      let file = "hubs/\(name).png"
      try image.writePNG(staging.appendingPathComponent(file))
      poseMasks[name] = mask
      let collision = PackCollision(
        kind: .polygon, radius: nil, points: try MaskGeometry.convexHull(mask))
      let purpose = purposes[name]!
      let foot = layout.point(PackPoint(x: 0, y: 0))
      guard let axis = MirrorAxis.find(mask: mask, footX: foot.x) else {
        throw PackValidationError("poses.\(name).mirrorAxisX", "empty foreground mask")
      }
      let grip: PackPoint?
      if phase2 && (name == "dangle" || name == "held") {
        grip =
          try overrides?.grips?[name]
          ?? GripPoint.find(
            mask, pose: name == "dangle" ? .dangle : .held,
            sittingHeight: gripSittingHeight)
        guard let grip, grip.x >= 0, grip.y >= 0, grip.x < Double(mask.width),
          grip.y < Double(mask.height)
        else {
          throw PackValidationError("poses.\(name).grip", "outside canvas")
        }
        var marked = image
        for dy in -6...6 {
          for dx in -6...6 where dx * dx + dy * dy <= 36 {
            let x = Int(grip.x) + dx
            let y = Int(grip.y) + dy
            if x >= 0 && x < marked.width && y >= 0 && y < marked.height {
              let i = (y * marked.width + x) * 4
              marked.bgra[i] = 0
              marked.bgra[i + 1] = 255
              marked.bgra[i + 2] = 255
              marked.bgra[i + 3] = 255
            }
          }
        }
        try marked.writePNG(staging.appendingPathComponent("thumbnails/\(name)-grip.png"))
      } else {
        grip = nil
      }
      poseRecords.append(
        CharacterPose(
          name: name, purpose: purpose, image: file, foot: foot, collision: collision,
          mirrorAxisX: axis.x, anchor: phase2 ? (grip == nil ? "foot" : "grip") : nil, grip: grip))
    }
    guard
      let walking = templates.first(where: {
        $0.type == "gait" && $0.capabilities.contains("move.walk")
      }),
      let idle = templates.first(where: { $0.type == "loop" && $0.capabilities.contains("idle") }),
      let walkingPose = poses[walking.fromPose], let idlePose = poses[idle.fromPose]
    else { throw PackValidationError("clips", "idle and walk poses are required") }
    let bodyWidth = Double(try MaskGeometry.extent(walkingPose.mask).width) * layout.scale
    let sittingHeight = Double(try MaskGeometry.extent(idlePose.mask).height) * layout.scale
    var records: [CharacterClip] = []
    var maskRecords: [CharacterMask] = []
    var reports: [QualityEntry] = []
    for summary in summaries {
      let template = summary.template
      let video = try VideoDecoder.decode(
        input.appendingPathComponent(template.filename), aspect: .square, analysisWidth: 640)
      guard video.frames.count == summary.frameCount else {
        throw PackValidationError(
          "clips.\(template.id).frames", "analysis and encoding frame counts differ")
      }
      let source = try video.frames[0].detectMatteSource()
      let factor = 640.0 / 360.0
      let renderLayout = scaled(layout, by: factor)
      func rendered(_ index: Int) throws -> RasterImage {
        var image = video.frames[index]
        var mask = try image.extractForeground(source: source)
        if !mask.touchedEdges().isEmpty { _ = Alignment.fadeEdges(image: &image, mask: &mask) }
        return Alignment.render(
          image, state: scaled(frameState(summary, poses: poses, index: index), by: factor),
          layout: renderLayout)
      }
      var ranges: [(String, Range<Int>)] = []
      if template.type == "gait", let moving = summary.moving, let loop = summary.loop {
        guard moving.lowerBound <= loop.range.lowerBound, loop.range.upperBound <= moving.upperBound
        else {
          throw PackValidationError(
            "clips.\(template.id).loopRange", "loop must lie within moving range")
        }
        if moving.lowerBound < loop.range.lowerBound {
          ranges.append(("intro", moving.lowerBound..<loop.range.lowerBound))
        }
        ranges.append(("loop", loop.range))
        if loop.range.upperBound < moving.upperBound {
          ranges.append(("outro", loop.range.upperBound..<moving.upperBound))
        }
      } else if template.type == "loop", let loop = summary.loop {
        ranges = [("loop", loop.range)]
      } else {
        ranges = [("once", summary.trim)]
      }
      var segments: [PackSegment] = []
      var maskFrames: [AlphaMask] = []
      var sourceIndices: [Int] = []
      var interruptible = template.type == "loop"
      var exitEligible: [Bool] = []
      for (name, interval) in ranges {
        let file = "clips/\(template.id)/\(name).mov"
        try SegmentEncoder.encode(
          output: staging.appendingPathComponent(file), width: 640, height: 640,
          frameCount: interval.count
        ) { i in
          let image = try rendered(interval.lowerBound + i)
          let mask = MaskGeometry.mask(of: image)
          maskFrames.append(mask)
          sourceIndices.append(interval.lowerBound + i)
          if name == "loop" && template.type == "loop" {
            let eligible = MotionAnalysis.iou(mask, poseMasks[template.fromPose]!) >= 0.93
            exitEligible.append(eligible)
            if !eligible { interruptible = false }
          }
          return image
        }
        segments.append(PackSegment(name: name, file: file, frames: interval.count))
      }
      let maskFile = "masks/\(template.id).bin"
      try fm.createDirectory(
        at: staging.appendingPathComponent("masks", isDirectory: true),
        withIntermediateDirectories: true)
      try MaskFile.encode(maskFrames).write(
        to: staging.appendingPathComponent(maskFile), options: .atomic)
      maskRecords.append(
        CharacterMask(
          clip: template.id, file: maskFile, format: MaskFile.format, frames: maskFrames.count,
          width: 64, height: 64))
      let firstFile = "thumbnails/\(template.id)-first.png"
      let lastFile = "thumbnails/\(template.id)-last.png"
      try rendered(summary.trim.lowerBound).writePNG(staging.appendingPathComponent(firstFile))
      try rendered(summary.trim.upperBound - 1).writePNG(staging.appendingPathComponent(lastFile))
      var strike: PackStrike?
      var pawFile: String?
      if template.type == "strike" {
        let direction =
          template.strikeDirection
          ?? String(template.capability.split(separator: ".").last ?? "forward")
        if let points = overrides?.clips[template.id]?.pawPoints {
          let requested = points.sorted { $0.frame < $1.frame }
          guard !requested.isEmpty, Set(requested.map(\.frame)).count == requested.count,
            requested.allSatisfy({
              $0.frame >= 0 && $0.frame < summary.frameCount && (0...1).contains($0.point.x)
                && (0...1).contains($0.point.y)
            })
          else {
            throw PackValidationError(
              "overrides.clips.\(template.id).pawPoints",
              "expected unique source frames and normalized points")
          }
          var ordered: [PackFramePoint] = []
          var ranges: [PackFrameRange] = []
          for group in try PawReview.interpolate(requested) {
            let mapped = try group.map { point -> PackFramePoint in
              guard let outputIndex = sourceIndices.firstIndex(of: point.frame) else {
                throw PackValidationError(
                  "overrides.clips.\(template.id).pawPoints",
                  "source frame \(point.frame) is not in output segments")
              }
              let state = frameState(summary, poses: poses, index: point.frame)
              let cx = 180.0
              let cy = 180.0
              let canonical = PackPoint(
                x: (point.point.x * 360 - cx - state.translateX) / state.scale + cx
                  - state.anchor.x,
                y: (point.point.y * 360 - cy - state.translateY) / state.scale + cy - state.anchor.y
              )
              return PackFramePoint(frame: outputIndex, point: layout.point(canonical))
            }
            guard let first = mapped.first, let last = mapped.last,
              last.frame - first.frame + 1 == mapped.count
            else {
              throw PackValidationError(
                "overrides.clips.\(template.id).pawPoints", "group crosses a missing output frame")
            }
            ranges.append(PackFrameRange(start: first.frame, end: last.frame + 1))
            ordered += mapped
          }
          strike = PackStrike(activeRanges: ranges, pawPoints: ordered, direction: direction)
        } else {
          strike = try PawTracker.track(
            initial: maskFrames[0], pose: poseMasks[template.fromPose]!, frames: maskFrames,
            bodyLength: bodyWidth, direction: direction)
        }
        guard let strike else {
          throw PackValidationError(
            "clips.\(template.id).strike", "no paw excursion detected; provide an override")
        }
        var image = try rendered(summary.trim.lowerBound)
        for point in strike.pawPoints {
          let x = Int(point.point.x)
          let y = Int(point.point.y)
          for dy in -3...3 {
            for dx in -3...3 where dx * dx + dy * dy <= 9 {
              let xx = x + dx
              let yy = y + dy
              if xx >= 0 && xx < 640 && yy >= 0 && yy < 640 {
                let p = (yy * 640 + xx) * 4
                image.bgra[p] = 0
                image.bgra[p + 1] = 255
                image.bgra[p + 2] = 255
                image.bgra[p + 3] = 255
              }
            }
          }
        }
        let file = "thumbnails/\(template.id)-paw.png"
        try image.writePNG(staging.appendingPathComponent(file))
        pawFile = file
      }
      var transitions: [PackTransition] = []
      let firstFade = summary.firstFit.iou < 0.94 ? 4 : 0
      let lastFade = summary.lastFit.iou < 0.94 ? 4 : 0
      transitions.append(
        PackTransition(from: template.fromPose, to: segments[0].name, crossfadeFrames: firstFade))
      transitions.append(
        PackTransition(from: segments.last!.name, to: template.toPose, crossfadeFrames: lastFade))
      if summary.loop != nil {
        transitions.append(PackTransition(from: "loop", to: "loop", crossfadeFrames: summary.fade))
      }
      let type = CharacterClip.Kind(rawValue: template.type)!
      let defaultSpeed =
        template.declaredGaitSpeed ?? (template.capabilities.contains("move.walk") ? 0.5 : 2)
      let speed = type == .gait ? (overrides?.gaitSpeeds[template.id] ?? defaultSpeed) : nil
      let clipTrim = ClipTrim(
        leadingFrames: summary.trim.lowerBound,
        trailingFrames: summary.frameCount - summary.trim.upperBound)
      let rate =
        targetDuration(template.id, character: id).map {
          TransitionTrim.automaticPlaybackRate(
            kind: type, frameCount: segments.reduce(0) { $0 + $1.frames }, targetSeconds: $0)
        } ?? 1
      let playbackRate = overrides?.clips[template.id]?.playbackRate ?? rate
      guard playbackRate >= 1 && playbackRate <= 2 && playbackRate.isFinite else {
        throw PackValidationError("overrides.clips.\(template.id).playbackRate", "must be in 1...2")
      }
      records.append(
        CharacterClip(
          id: template.id, type: type, fromPose: template.fromPose, toPose: template.toPose,
          capabilities: template.capabilities, segments: segments,
          loopRange: range(summary.loop?.range), transitions: transitions,
          interruptible: interruptible, gaitSpeed: speed, strike: strike,
          exitRanges: type == .loop ? ExitFrames.ranges(exitEligible) : nil,
          trim: phase2 ? clipTrim : nil, playbackRate: phase2 ? playbackRate : nil))
      var report = QualityEntry(
        clip: template.id, firstIoU: summary.firstFit.iou, lastIoU: summary.lastFit.iou,
        loopIoU: summary.loop?.iou, edgeFrames: summary.edges, result: summary.result,
        reasons: summary.reasons, firstThumbnail: firstFile, lastThumbnail: lastFile,
        pawThumbnail: pawFile)
      report.firstPoseThumbnail = "hubs/\(template.fromPose).png"
      report.lastPoseThumbnail = "hubs/\(template.toPose).png"
      if !summary.knownIssues.isEmpty { report.knownIssues = summary.knownIssues }
      report.firstFit = fitValue(summary.firstFit, layout: layout)
      report.lastFit = fitValue(summary.lastFit, layout: layout)
      if phase2 {
        report.trim = clipTrim
        report.playbackRate = playbackRate
        report.colorFallback = summary.colorFallback
        report.appendixFirstIoU = summary.appendixFirstIoU
        report.appendixLastIoU = summary.appendixLastIoU
      }
      report.sourceFrameRate = summary.frameRate
      report.specks = RemovedSpecks(
        distanceOnly: summary.specks.distanceOnly, belowOnly: summary.specks.belowOnly,
        both: summary.specks.both, removedPixels: summary.specks.removedPixels)
      report.movingRange = range(summary.moving)
      report.stableRange = range(summary.stable)
      report.loopRange = range(summary.loop?.range)
      if let short = summary.shortLoop {
        report.shortLoopCandidate = LoopCandidateReport(
          range: range(short.range)!, iou: short.iou, meanRGBDifference: short.meanRGBDifference,
          selected: short.range == summary.loop?.range)
      }
      if let long = summary.longLoop {
        report.longLoopCandidate = LoopCandidateReport(
          range: range(long.range)!, iou: long.iou, meanRGBDifference: long.meanRGBDifference,
          selected: long.range == summary.loop?.range)
      }
      reports.append(report)
    }
    if let warnings = source?.warnings, !warnings.isEmpty {
      reports.append(
        QualityEntry(
          clip: "$source", firstIoU: nil, lastIoU: nil, loopIoU: nil, edgeFrames: [],
          result: .warning, reasons: warnings, firstThumbnail: nil, lastThumbnail: nil,
          pawThumbnail: nil))
    }
    if let entry = HeldEffect.qualityEntry(personalityV2) { reports.append(entry) }
    let reportResult: QualityEntry.Result =
      reports.contains(where: { $0.result == .fail })
      ? .fail : (reports.contains(where: { $0.result == .warning }) ? .warning : .pass)
    let fallbacks = CatTemplate.missingVariantFallbacks(templates)
    let capabilities = Set(templates.flatMap(\.capabilities))
    var quickActions = ["🧶", "🪶"]  // Visibility additionally requires each toy package.
    if capabilities.contains("eat.in") && capabilities.contains("eat.loop")
      && capabilities.contains("eat.out")
    {
      quickActions.insert("🍗", at: 0)
    }
    if capabilities.contains("handle.hold.in") && capabilities.contains("handle.hold.loop")
      && capabilities.contains("handle.hold.out")
    {
      quickActions.append("🤗")
    }
    if capabilities.contains("zoom.in") && capabilities.contains("move.sprint")
      && capabilities.contains("zoom.out")
    {
      quickActions.append("⚡")
    }
    let package = CharacterPackage(
      format: phase2 ? "meowyard.character/2" : "mycats.character/1", id: id,
      name: source?.value.name ?? id,
      tags: source?.value.tags ?? ["cat"], canvas: PackSize(width: 640, height: 640),
      poses: poseRecords, clips: records, masks: maskRecords,
      body: CharacterBody(
        length: bodyWidth, sittingHeight: sittingHeight, maxJumpHeights: nil, maxJumpLengths: nil,
        jump: phase2 && templates.contains(where: { $0.capabilities.contains("move.jump") })
          ? CharacterJump(upSittingHeights: 2.5, forwardBodyLengths: 4) : nil),
      personality: phase2
        ? PersonalityMapping.legacyWeights(personalityV2 ?? [:])
        : (source?.value.personality ?? [:]),
      personalityV2: personalityV2,
      quickActions: phase2 ? quickActions : nil,
      fallbacks: phase2 ? fallbacks : nil)
    let data = try PackCodec.encode(package)
    _ = try PackCodec.readCharacter(data)
    try data.write(to: staging.appendingPathComponent("character.json"), options: .atomic)
    if fm.fileExists(atPath: overrideURL.path) {
      try fm.copyItem(at: overrideURL, to: staging.appendingPathComponent("overrides.json"))
    }
    try ReportWriter.write(
      QualityReport(format: "mycats.report/1", entries: reports, result: reportResult), to: staging)
    _ = try PackageValidator.validate(at: staging)
    let backup = outputRoot.appendingPathComponent(
      ".\(id).backup-\(UUID().uuidString)", isDirectory: true)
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
