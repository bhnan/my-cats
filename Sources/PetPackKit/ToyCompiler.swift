import Foundation

public enum ToyCompiler {
  private struct Pixel: Comparable {
    var x: Int
    var y: Int
    static func < (a: Pixel, b: Pixel) -> Bool { a.x == b.x ? a.y < b.y : a.x < b.x }
  }
  private struct Geometry {
    var left: Int
    var right: Int
    var top: Int
    var bottom: Int
    var pixels: [Pixel]
    var boundary: [Pixel]
  }
  private static func geometry(_ mask: AlphaMask) throws -> Geometry {
    let w = mask.width
    let h = mask.height
    var left = w
    var right = -1
    var top = h
    var bottom = -1
    var pixels: [Pixel] = []
    var boundary: [Pixel] = []
    for y in 0..<h {
      for x in 0..<w where mask.alpha[y * w + x] >= 128 {
        left = min(left, x)
        right = max(right, x)
        top = min(top, y)
        bottom = max(bottom, y)
        let p = Pixel(x: x, y: y)
        pixels.append(p)
        if x == 0 || x == w - 1 || y == 0 || y == h - 1 || mask.alpha[y * w + x - 1] < 128
          || mask.alpha[y * w + x + 1] < 128 || mask.alpha[(y - 1) * w + x] < 128
          || mask.alpha[(y + 1) * w + x] < 128
        {
          boundary.append(p)
        }
      }
    }
    guard right >= 0 else { throw PackValidationError("image", "foreground is empty") }
    return Geometry(
      left: left, right: right, top: top, bottom: bottom, pixels: pixels, boundary: boundary)
  }
  private static func hull(_ raw: [Pixel]) -> [PackPoint] {
    let points = raw.sorted()
    func cross(_ o: Pixel, _ a: Pixel, _ b: Pixel) -> Int64 {
      Int64(a.x - o.x) * Int64(b.y - o.y) - Int64(a.y - o.y) * Int64(b.x - o.x)
    }
    func half(_ p: [Pixel]) -> [Pixel] {
      var out: [Pixel] = []
      for point in p {
        while out.count >= 2 && cross(out[out.count - 2], out[out.count - 1], point) <= 0 {
          out.removeLast()
        }
        out.append(point)
      }
      return out
    }
    guard points.count >= 3 else {
      return points.map { PackPoint(x: Double($0.x), y: Double($0.y)) }
    }
    var a = half(points)
    var b = half(points.reversed().map { $0 })
    a.removeLast()
    b.removeLast()
    return (a + b).map { PackPoint(x: Double($0.x) + 0.5, y: Double($0.y) + 0.5) }
  }
  private static func meanPoint(_ pixels: [Pixel]) -> PackPoint {
    let n = Double(pixels.count)
    return PackPoint(
      x: pixels.reduce(0.0) { $0 + Double($1.x) + 0.5 } / n,
      y: pixels.reduce(0.0) { $0 + Double($1.y) + 0.5 } / n)
  }
  private static func escape(_ text: String) -> String {
    text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
      .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
  }
  /// Compiles one conventionally named toy PNG into <id>.toy/.
  @discardableResult public static func compile(input: URL, outputRoot: URL) throws -> URL {
    let id = input.deletingPathExtension().lastPathComponent
    let kind: ToyPackage.Kind
    if id.hasPrefix("toy_") && id.hasSuffix("_ball") {
      kind = .ball
    } else if id.hasPrefix("toy_") && id.hasSuffix("_lure") {
      kind = .lure
    } else if id.hasPrefix("toy_") && id.hasSuffix("_stick") {
      kind = .stick
    } else if id == "food_treat" {
      kind = .food
    } else {
      throw PackValidationError("image", "unrecognized toy filename \(input.lastPathComponent)")
    }
    var image = try RasterImage.readPNG(input)
    if kind == .stick {
      try InputValidation.image(
        width: image.width, height: image.height, aspect: nil, minimumShortSide: 1024)
      guard image.width > image.height else {
        throw PackValidationError("image.aspect", "stick must be a horizontal image")
      }
    } else {
      try InputValidation.image(
        width: image.width, height: image.height, aspect: .square, minimumShortSide: 512)
    }
    let mask = try image.extractForeground()
    let g = try geometry(mask)
    let fm = FileManager.default
    let output = outputRoot.appendingPathComponent("\(id).toy", isDirectory: true)
    try fm.createDirectory(at: outputRoot, withIntermediateDirectories: true)
    let staging = outputRoot.appendingPathComponent(
      ".\(id).toy-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: staging, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: staging) }
    let collision: PackCollision?
    let anchors: [String: PackPoint]?
    let physics: ToyPhysics?
    let bodyType: ToyPackage.BodyType?
    switch kind {
    case .ball:
      let center = PackPoint(
        x: Double(g.left + g.right + 1) / 2, y: Double(g.top + g.bottom + 1) / 2)
      let radius = g.pixels.reduce(0.0) { r, p in
        max(r, hypot(Double(p.x) + 0.5 - center.x, Double(p.y) + 0.5 - center.y) + 0.5)
      }
      collision = PackCollision(kind: .circle, radius: radius, center: center, points: nil)
      anchors = nil
      bodyType = .dynamic
      physics = ToyPhysics(
        density: 1, restitution: 0.45, friction: 0.6, linearDamping: 0.1, angularDamping: 0.3,
        rollingResistance: 0.02)
    case .lure:
      collision = PackCollision(kind: .polygon, radius: nil, points: hull(g.boundary))
      anchors = ["attachment": meanPoint(g.pixels.filter { $0.y == g.top })]
      bodyType = .dynamic
      physics = ToyPhysics(
        density: 0.3, restitution: 0.1, friction: 0.4, linearDamping: 2, angularDamping: 3,
        rollingResistance: nil)
    case .stick:
      collision = nil
      anchors = [
        "handle": meanPoint(g.pixels.filter { $0.x == g.left }),
        "tip": meanPoint(g.pixels.filter { $0.x == g.right }),
      ]
      physics = nil
      bodyType = .kinematic
    case .food:
      collision = nil
      anchors = nil
      physics = nil
      bodyType = nil
    }
    let package = ToyPackage(
      format: "mycats.toy/1", id: id, type: kind, image: "image.png",
      canvas: PackSize(width: image.width, height: image.height), collision: collision,
      bodyType: bodyType, anchors: anchors, physics: physics,
      displaySizeBodies: kind == .food ? 0.18 : nil)
    let data = try PackCodec.encode(package)
    _ = try PackCodec.readToy(data)
    try image.writePNG(staging.appendingPathComponent("image.png"))
    try data.write(to: staging.appendingPathComponent("toy.json"), options: .atomic)
    let entry = QualityEntry(
      clip: id, firstIoU: nil, lastIoU: nil, loopIoU: nil, edgeFrames: [], result: .pass,
      reasons: [], firstThumbnail: nil, lastThumbnail: nil, pawThumbnail: nil)
    let report = QualityReport(format: "mycats.report/1", entries: [entry], result: .pass)
    try PackCodec.encode(report).write(
      to: staging.appendingPathComponent("report.json"), options: .atomic)
    let summary = kind == .food ? "已抠图；食物不参与物理。" : "已抠图并提取玩具几何。"
    let html = """
      <!doctype html><meta charset="utf-8"><title>\(escape(id)) — 质检报告</title>
      <h1>\(escape(id))</h1><p>通过：\(summary)</p><img src="image.png" alt="玩具抠图" style="max-width:400px;background:#f0f">
      """
    try Data(html.utf8).write(to: staging.appendingPathComponent("report.html"), options: .atomic)
    _ = try PackageValidator.validate(at: staging)
    let backup = outputRoot.appendingPathComponent(".\(id).toy-backup-\(UUID().uuidString)")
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
