@preconcurrency import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import Testing

@testable import PetPackKit

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_TEST_VIDEO"] != nil))
func optionalRealVideoDecoderCheck() throws {
  let path = try #require(ProcessInfo.processInfo.environment["MYCATS_TEST_VIDEO"])
  let video = try VideoDecoder.decode(URL(fileURLWithPath: path), aspect: .square)
  #expect(video.sourceWidth >= 720 && video.sourceHeight >= 720)
  #expect(video.duration > 0 && video.frames.count >= 12)
  #expect(video.frames[0].width == 360 && video.frames[0].height == 360)
  let source = try video.frames[0].detectMatteSource()
  if case .transparent = source { Issue.record("Expected green source for selected test video") }
  print(
    "VIDEO decoder frames=\(video.frames.count) fps=\(video.sourceFrameRate) duration=\(video.duration)"
  )
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_TEST_VIDEO"] != nil))
func optionalRealClipAnalysisCheck() throws {
  let path = try #require(ProcessInfo.processInfo.environment["MYCATS_TEST_VIDEO"])
  let url = URL(fileURLWithPath: path)
  let video = try VideoDecoder.decode(url, aspect: .square)
  var pose = try RasterImage.readPNG(
    url.deletingLastPathComponent().appendingPathComponent("base_side.png")
  ).resized(width: 360, height: 360)
  let mask = try pose.extractForeground()
  let template = try #require(CatTemplate.clips.first { $0.id == "walk" })
  let result = try ClipAnalysis.analyze(
    video: video, template: template, firstPose: mask, lastPose: mask)
  let loop = try #require(result.loop)
  print(
    "VIDEO analysis firstIoU=\(result.firstFit.iou) firstScale=\(result.firstFit.scale) firstTx=\(result.firstFit.translateX/360) firstTy=\(result.firstFit.translateY/360) lastIoU=\(result.lastFit.iou) loop=\(loop.range) seam=\(loop.iou) moving=\(String(describing:result.movingRange)) stable=\(String(describing:result.stableRange)) edge=\(result.edgeFrames.count)"
  )
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_TEST_CAT_DIR"] != nil))
func optionalRealCatAnalysisCheck() throws {
  let path = try #require(ProcessInfo.processInfo.environment["MYCATS_TEST_CAT_DIR"])
  let root = URL(fileURLWithPath: path, isDirectory: true)
  let available = Set(try FileManager.default.contentsOfDirectory(atPath: path))
  let templates = try CatTemplate.select(availableFiles: available)
  var poses: [String: AlphaMask] = [:]
  for (name, file) in CatTemplate.poseFiles where available.contains(file) {
    let original = try RasterImage.readPNG(root.appendingPathComponent(file))
    try InputValidation.image(
      width: original.width, height: original.height, aspect: .square, minimumShortSide: 1024)
    var scaled = try original.resized(width: 360, height: 360)
    poses[name] = try scaled.extractForeground()
  }
  for clip in templates {
    let video = try VideoDecoder.decode(root.appendingPathComponent(clip.filename), aspect: .square)
    let result = try ClipAnalysis.analyze(
      video: video, template: clip, firstPose: try #require(poses[clip.fromPose]),
      lastPose: try #require(poses[clip.toPose]))
    let edgesHalf = result.frames.filter { frame in
      let m = frame.mask
      let w = m.width
      let h = m.height
      return (0..<w).contains { m.alpha[$0] >= 128 || m.alpha[(h - 1) * w + $0] >= 128 }
        || (0..<h).contains { m.alpha[$0 * w] >= 128 || m.alpha[$0 * w + w - 1] >= 128 }
    }.count
    print(
      "CAT \(clip.id) edgesHalf=\(edgesHalf) first=\(result.firstFit.iou) last=\(result.lastFit.iou) scale=\(result.firstFit.scale) short=\(String(describing:result.shortLoop)) long=\(String(describing:result.longLoop)) eligible=\(result.longLoopEligible) loop=\(String(describing:result.loop?.range)) seam=\(String(describing:result.loop?.iou)) edges=\(result.edgeFrames.count)"
    )
  }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_TEST_PAIR"] != nil))
func optionalRealPairMatchCheck() throws {
  let path = try #require(ProcessInfo.processInfo.environment["MYCATS_TEST_PAIR"])
  let refs = try PairMatcher.references(
    packageDirectories: [
      URL(fileURLWithPath: "/tmp/mycats-m2-full-output/xiashu.character"),
      URL(fileURLWithPath: "/tmp/mycats-m2-full-output/xiaodongxi.character"),
    ],
    sourceRoot: URL(fileURLWithPath: ProcessInfo.processInfo.environment["HOME"]!)
      .appendingPathComponent("Projects/my-cats-assets/素材"))
  let video = try VideoDecoder.decode(URL(fileURLWithPath: path), aspect: .landscape16x9)
  var image = video.frames[0]
  let mask = try image.extractForeground()
  let result = try PairMatcher.match(image: image, mask: mask, references: refs)
  print(
    "PAIR confidence=\(result.confidence) split=\(result.splitColumn) foreground=\(result.splitForeground) placements=\(result.placements) scales=\(result.scales) rawRatios=\(result.rawScaleRatios)"
  )
  var reference = try RasterImage.readPNG(
    URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent(
      "pair_sit_side.png")
  ).resized(width: 360, height: 203)
  let referenceMask = try reference.extractForeground()
  let matched = try PairMatcher.match(image: reference, mask: referenceMask, references: refs)
  print("PAIR T rawRatios=\(matched.rawScaleRatios)")
  for name in ["pair_sleep_apart.png", "pair_cuddle.png"] {
    var img = try RasterImage.readPNG(
      URL(fileURLWithPath: path).deletingLastPathComponent().appendingPathComponent(name)
    ).resized(width: 360, height: 203)
    let m = try img.extractForeground()
    let e = try MaskGeometry.extent(m)
    print("PAIR REF \(name) extent=\(e.width)x\(e.height) pixels=\(m.alpha.filter{$0>=128}.count)")
  }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_AUDIT_CAT_DIR"] != nil))
func optionalStrikeRemovalContactSheets() throws {
  let path = try #require(ProcessInfo.processInfo.environment["MYCATS_AUDIT_CAT_DIR"])
  let root = URL(fileURLWithPath: path)
  let analysisSize = Int(ProcessInfo.processInfo.environment["MYCATS_AUDIT_SIZE"] ?? "240") ?? 240
  let destination = URL(fileURLWithPath: "/tmp/mycats-m2-strike-audit-\(analysisSize)")
    .appendingPathComponent(root.lastPathComponent)
  for name in ["bat", "swat", "pounce", "jump_catch"] {
    let video = try VideoDecoder.decode(
      root.appendingPathComponent(name + ".mp4"), aspect: .square, analysisWidth: analysisSize)
    let mode = try video.frames[0].detectMatteSource()
    let tile = 96
    let columns = 12
    let rows = (video.frames.count + columns - 1) / columns
    var sheet = [UInt8](repeating: 0, count: columns * tile * rows * tile * 4)
    var maxRemoved = 0
    var nonzeroFrames = 0
    for (index, original) in video.frames.enumerated() {
      var cleaned = original
      let extracted = try cleaned.extractForegroundWithStats(source: mode)
      let pixels = extracted.stats.removedPixels
      maxRemoved = max(maxRemoved, pixels)
      if pixels > 0 { nonzeroFrames += 1 }
      var overlay = cleaned
      for p in 0..<(original.width * original.height) {
        let off = p * 4
        let initial = ChromaKey.alpha(
          blue: original.bgra[off], green: original.bgra[off + 1], red: original.bgra[off + 2])
        if initial >= 13 && extracted.mask.alpha[p] == 0 {
          overlay.bgra[off] = 0
          overlay.bgra[off + 1] = 0
          overlay.bgra[off + 2] = 255
          overlay.bgra[off + 3] = 255
        } else {
          let a = Int(overlay.bgra[off + 3])
          overlay.bgra[off] = UInt8(min(255, Int(overlay.bgra[off]) + 255 - a))
          overlay.bgra[off + 2] = UInt8(min(255, Int(overlay.bgra[off + 2]) + 255 - a))
          overlay.bgra[off + 3] = 255
        }
      }
      let small = try overlay.resized(width: tile, height: tile)
      let ox = (index % columns) * tile
      let oy = (index / columns) * tile
      let sheetWidth = columns * tile
      for y in 0..<tile {
        let src = y * tile * 4
        let dst = ((oy + y) * sheetWidth + ox) * 4
        sheet.replaceSubrange(dst..<(dst + tile * 4), with: small.bgra[src..<(src + tile * 4)])
      }
    }
    try RasterImage(width: columns * tile, height: rows * tile, bgra: sheet).writePNG(
      destination.appendingPathComponent(name + ".png"))
    print(
      "AUDIT \(root.lastPathComponent)/\(name) frames=\(video.frames.count) withRemoval=\(nonzeroFrames) analysisSize=\(analysisSize) maxRemoved=\(maxRemoved)"
    )
  }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_GAIT_SHEETS"] != nil))
func optionalGaitComparisonSheets() throws {
  let root = URL(
    fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MYCATS_GAIT_SHEETS"]))
  let destination = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
    "Projects/my-cats-assets/spike/evidence")
  let glyphs: [Character: [String]] = [
    "S": ["111", "100", "111", "001", "111"], "L": ["100", "100", "100", "100", "111"],
    "0": ["111", "101", "101", "101", "111"], "1": ["010", "110", "010", "010", "111"],
    "2": ["111", "001", "111", "100", "111"], "3": ["111", "001", "111", "001", "111"],
    "4": ["101", "101", "111", "001", "001"], "5": ["111", "100", "111", "001", "111"],
    "6": ["111", "100", "111", "101", "111"], "7": ["111", "001", "010", "010", "010"],
    "8": ["111", "101", "111", "101", "111"], "9": ["111", "101", "111", "001", "111"],
    " ": ["000", "000", "000", "000", "000"],
  ]
  for (name, indices) in [("walk", [48, 65, 37, 74]), ("run", [29, 41, 17, 41])] {
    let video = try VideoDecoder.decode(root.appendingPathComponent(name + ".mp4"), aspect: .square)
    let source = try video.frames[0].detectMatteSource()
    let width = 720
    let height = 780
    let tile = 360
    var sheet = [UInt8](repeating: 255, count: width * height * 4)
    func put(_ x: Int, _ y: Int, _ r: UInt8, _ g: UInt8, _ b: UInt8) {
      guard x >= 0 && x < width && y >= 0 && y < height else { return }
      let p = (y * width + x) * 4
      sheet[p] = b
      sheet[p + 1] = g
      sheet[p + 2] = r
      sheet[p + 3] = 255
    }
    func label(_ text: String, x: Int, y: Int) {
      var xx = x
      for char in text {
        if let rows = glyphs[char] {
          for (yy, row) in rows.enumerated() {
            for (dx, ch) in row.enumerated() where ch == "1" {
              for a in 0..<3 { for b in 0..<3 { put(xx + dx * 3 + b, y + yy * 3 + a, 20, 20, 20) } }
            }
          }
        }
        xx += 12
      }
    }
    var samples: [MotionFrame] = []
    for frame in video.frames {
      var image = frame
      let mask = try image.extractForeground(source: source)
      samples.append(ClipAnalysis.sample(frame, mask))
    }
    for (panel, index) in indices.enumerated() {
      var image = video.frames[index]
      _ = try image.extractForeground(source: source)
      let ox = (panel % 2) * tile
      let header = (panel / 2) * 390
      let oy = header + 30
      for y in 0..<tile {
        for x in 0..<tile {
          let p = (y * tile + x) * 4
          let a = Int(image.bgra[p + 3])
          put(
            ox + x, oy + y, UInt8(min(255, Int(image.bgra[p + 2]) + 255 - a)), image.bgra[p + 1],
            UInt8(min(255, Int(image.bgra[p]) + 255 - a)))
        }
      }
      label((panel < 2 ? "S " : "L ") + String(index), x: ox + 12, y: header + 7)
    }
    try RasterImage(width: width, height: height, bgra: sheet).writePNG(
      destination.appendingPathComponent("xiaodongxi-" + name + "-seams.png"))
    let short = try MotionAnalysis.compare(samples, start: indices[0], end: indices[1])
    let long = try MotionAnalysis.compare(samples, start: indices[2], end: indices[3])
    print(
      "GAIT IMAGE \(name) short=\(short.range) iou=\(short.iou) rgb=\(short.meanRGBDifference) reference=\(long.range) iou=\(long.iou) rgb=\(long.meanRGBDifference)"
    )
  }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_PAW_REVIEW_ROOT"] != nil))
func optionalPawPointContactSheets() throws {
  let root = URL(
    fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MYCATS_PAW_REVIEW_ROOT"]))
  let destination = URL(fileURLWithPath: "/tmp/mycats-m2-paw-point-audit")
  for id in ["xiaodongxi", "xiashu"] {
    let package = root.appendingPathComponent(id + ".character")
    let character = try PackCodec.readCharacter(
      Data(contentsOf: package.appendingPathComponent("character.json"))
    ).value
    for clip in character.clips where clip.type == .strike {
      let strike = try #require(clip.strike)
      let points = Dictionary(uniqueKeysWithValues: strike.pawPoints.map { ($0.frame, $0.point) })
      let segment = try #require(clip.segments.first)
      let asset = AVURLAsset(url: package.appendingPathComponent(segment.file))
      let track = try #require(asset.tracks(withMediaType: .video).first)
      let reader = try AVAssetReader(asset: asset)
      let output = AVAssetReaderTrackOutput(
        track: track,
        outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
      reader.add(output)
      #expect(reader.startReading())
      let tile = 256
      let columns = 8
      let rows = max(1, (points.count + columns - 1) / columns)
      let sheetWidth = tile * columns
      let sheetHeight = tile * rows
      var sheet = [UInt8](repeating: 0, count: sheetWidth * sheetHeight * 4)
      var frameIndex = 0
      var activeIndex = 0
      while let sample = output.copyNextSampleBuffer() {
        guard let pixels = CMSampleBufferGetImageBuffer(sample) else { continue }
        let width = CVPixelBufferGetWidth(pixels)
        let height = CVPixelBufferGetHeight(pixels)
        let stride = CVPixelBufferGetBytesPerRow(pixels)
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        let base = try #require(CVPixelBufferGetBaseAddress(pixels)).assumingMemoryBound(
          to: UInt8.self)
        var bgra = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
          for x in 0..<width {
            let a = Int(base[y * stride + x * 4 + 3])
            let src = y * stride + x * 4
            let dst = (y * width + x) * 4
            bgra[dst] = UInt8(min(255, Int(base[src]) + 255 - a))
            bgra[dst + 1] = base[src + 1]
            bgra[dst + 2] = UInt8(min(255, Int(base[src + 2]) + 255 - a))
            bgra[dst + 3] = 255
          }
        }
        CVPixelBufferUnlockBaseAddress(pixels, .readOnly)
        if let point = points[frameIndex] {
          let x = Int(point.x)
          let y = Int(point.y)
          for dy in -9...9 {
            for dx in -9...9 where dx * dx + dy * dy <= 81 {
              let xx = x + dx
              let yy = y + dy
              if xx >= 0 && xx < width && yy >= 0 && yy < height {
                let p = (yy * width + xx) * 4
                bgra[p] = 0
                bgra[p + 1] = 255
                bgra[p + 2] = 255
                bgra[p + 3] = 255
              }
            }
          }
        }
        if points[frameIndex] != nil {
          let thumb = try RasterImage(width: width, height: height, bgra: bgra).resized(
            width: tile, height: tile)
          let ox = (activeIndex % columns) * tile
          let oy = (activeIndex / columns) * tile
          for y in 0..<tile {
            let src = y * tile * 4
            let dst = ((oy + y) * sheetWidth + ox) * 4
            sheet.replaceSubrange(dst..<(dst + tile * 4), with: thumb.bgra[src..<(src + tile * 4)])
          }
          activeIndex += 1
        }
        frameIndex += 1
      }
      #expect(frameIndex == segment.frames)
      try RasterImage(width: sheetWidth, height: sheetHeight, bgra: sheet).writePNG(
        destination.appendingPathComponent(id).appendingPathComponent(clip.id + ".png"))
      print(
        "PAW AUDIT \(id)/\(clip.id) frames=\(frameIndex) active=\(points.count) indices=\(points.keys.sorted())"
      )
    }
  }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_INCOMPATIBLE_PACKAGE"] != nil))
func optionalIncompatibleCharacterValidationFails() throws {
  let root = URL(
    fileURLWithPath: try #require(
      ProcessInfo.processInfo.environment["MYCATS_INCOMPATIBLE_PACKAGE"]))
  do {
    _ = try PackageValidator.validate(at: root)
    Issue.record("Expected incompatible character validation to fail")
  } catch {
    #expect(String(describing: error).contains("incompatible"))
    print("INCOMPATIBLE PACKAGE correctly rejected: \(error)")
  }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_N2_STALK"] != nil))
func optionalN2StalkMotionAnalysis() throws {
  let path = try #require(ProcessInfo.processInfo.environment["MYCATS_N2_STALK"])
  let root = URL(fileURLWithPath: path, isDirectory: true)
  let video = try VideoDecoder.decode(root.appendingPathComponent("stalk.mp4"), aspect: .square)
  var pose = try RasterImage.readPNG(root.appendingPathComponent("base_crouch.png")).resized(
    width: 360, height: 360)
  let mask = try pose.extractForeground()
  let template = try #require(CatTemplate.phase2Clips.first { $0.id == "stalk" })
  let result = try ClipAnalysis.analyze(
    video: video, template: template, firstPose: mask, lastPose: mask, allowMissingLoop: true)
  let motion = MotionAnalysis.quantities(result.motion)
  let colors = MotionAnalysis.colorQuantities(result.motion)
  print("N2 STALK COLOR smooth=\(colors.smooth)")
  print(
    "N2 STALK frames=\(result.frames.count) moving=\(String(describing: result.movingRange)) stable=\(String(describing: result.stableRange)) peak=\(motion.smooth.max() ?? 0) raw=\(motion.smooth)"
  )
}
@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_N2_FIT"] != nil))
func optionalN2OriginalPoseFit() throws {
  let path = try #require(ProcessInfo.processInfo.environment["MYCATS_N2_FIT"])
  let root = URL(fileURLWithPath: path, isDirectory: true)
  let video = try VideoDecoder.decode(root.appendingPathComponent("eat_start.mp4"), aspect: .square)
  var pose = try RasterImage.readPNG(root.appendingPathComponent("base_side.png")).resized(
    width: 360, height: 360)
  let ref = try pose.extractForeground()
  var first = try #require(video.frames.first)
  let source = try first.detectMatteSource()
  let observed = try first.extractForeground(source: source)
  let fit = try #require(MaskFitting.fit(reference: ref, observed: observed))
  let direct = MaskFitting.score(
    reference: ref, observed: observed, scale: 0.7, translateX: 0, translateY: 0)
  print("N2 ORIGINAL eat_start first best=\(fit.iou) scale=\(fit.scale) direct070=\(direct)")
}
@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_N2_HOLD"] != nil))
func optionalN2HoldEndFit() throws {
  let path = try #require(ProcessInfo.processInfo.environment["MYCATS_N2_HOLD"])
  let root = URL(fileURLWithPath: path, isDirectory: true)
  let video = try VideoDecoder.decode(root.appendingPathComponent("hold_sit.mp4"), aspect: .square)
  var pose = try RasterImage.readPNG(root.appendingPathComponent("base_held.png")).resized(
    width: 360, height: 360)
  let ref = try pose.extractForeground()
  var last = try #require(video.frames.last)
  let source = try video.frames[0].detectMatteSource()
  let observed = try last.extractForeground(source: source)
  let fit = try #require(MaskFitting.fit(reference: ref, observed: observed))
  let direct = MaskFitting.score(
    reference: ref, observed: observed, scale: 1, translateX: 0, translateY: 0)
  print(
    "N2 ORIGINAL hold_sit last best=\(fit.iou) scale=\(fit.scale) dx=\(fit.translateX) dy=\(fit.translateY) direct=\(direct)"
  )
}
@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_N2_ALERT"] != nil))
func optionalN2AlertMotionAnalysis() throws {
  let path = try #require(ProcessInfo.processInfo.environment["MYCATS_N2_ALERT"])
  let root = URL(fileURLWithPath: path, isDirectory: true)
  let video = try VideoDecoder.decode(root.appendingPathComponent("alert.mp4"), aspect: .square)
  var pose = try RasterImage.readPNG(root.appendingPathComponent("base_front.png")).resized(
    width: 360, height: 360)
  let mask = try pose.extractForeground()
  let template = try #require(CatTemplate.phase2Clips.first { $0.id == "alert" })
  let result = try ClipAnalysis.analyze(
    video: video, template: template, firstPose: mask, lastPose: mask)
  let m = MotionAnalysis.quantities(result.motion).smooth
  let c = MotionAnalysis.colorQuantities(result.motion).smooth
  let trim = TransitionTrim.choose(
    frames: result.motion, firstOverlap: { _ in 1 }, lastOverlap: { _ in 1 })
  print("N2 ALERT candidate trim=\(trim.range) colorFallback=\(trim.usedColorFallback)")
  print(
    "N2 ALERT mask active count=\(m.filter { $0 >= 0.02 }.count) range=\(MotionAnalysis.movingRange(result.motion)); color active count=\(c.filter { $0 >= 0.02 }.count) max=\(c.max() ?? 0)"
  )
}
