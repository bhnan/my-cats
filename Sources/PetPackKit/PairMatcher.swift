import Foundation

public struct PairReference {
  public let id: String
  public let poses: [String: RasterImage]
  public let rawPoses: [String: RasterImage]
}
public struct PairMatch {
  /// Placements in the analysis image's pixel coordinates.
  public let placements: [PairPlacement]
  /// Multipliers from analysis image pixels to each single-cat canvas.
  public let scales: [PairScale]
  public let confidence: Double
  public let rawScaleRatios: [String: Double]
  public let splitColumn: Int
  public let splitForeground: Int
}
public enum PairMatcher {
  public static func references(packageDirectories: [URL], sourceRoot: URL? = nil) throws
    -> [PairReference]
  {
    try packageDirectories.map { root in
      let p = try PackCodec.readCharacter(
        Data(contentsOf: root.appendingPathComponent("character.json"))
      ).value
      var poses: [String: RasterImage] = [:]
      for pose in p.poses {
        poses[pose.name] = try RasterImage.readPNG(root.appendingPathComponent(pose.image))
      }
      var raw: [String: RasterImage] = [:]
      if let sourceRoot {
        for name in poses.keys {
          guard let file = CatTemplate.poseFiles[name] else { continue }
          var image = try RasterImage.readPNG(
            sourceRoot.appendingPathComponent(p.id).appendingPathComponent(file)
          ).resized(width: 360, height: 360)
          _ = try image.extractForeground()
          raw[name] = image
        }
      }
      return PairReference(id: p.id, poses: poses, rawPoses: raw)
    }
  }
  private static func mirror(_ image: RasterImage) -> RasterImage {
    var out = image.bgra
    for y in 0..<image.height {
      for x in 0..<image.width {
        let src = (y * image.width + (image.width - 1 - x)) * 4
        let dst = (y * image.width + x) * 4
        for c in 0..<4 { out[dst + c] = image.bgra[src + c] }
      }
    }
    return RasterImage(width: image.width, height: image.height, bgra: out)
  }
  private static func embed(_ image: RasterImage, width: Int, height: Int) throws -> RasterImage {
    let resized = try image.resized(width: height, height: height)
    let x0 = (width - height) / 2
    var out = [UInt8](repeating: 0, count: width * height * 4)
    for y in 0..<height {
      for x in 0..<height {
        let a = (y * height + x) * 4
        let b = (y * width + x + x0) * 4
        for c in 0..<4 { out[b + c] = resized.bgra[a + c] }
      }
    }
    return RasterImage(width: width, height: height, bgra: out)
  }
  public static func match(image: RasterImage, mask: AlphaMask, references: [PairReference]) throws
    -> PairMatch
  {
    guard references.count == 2, Set(references.map(\.id)).count == 2 else {
      throw PackValidationError("pair.characters", "two distinct reference characters required")
    }
    let split = try PairSeparation.split(mask)
    var histograms: [String: [[Double]]] = [:]
    for reference in references {
      histograms[reference.id] = try reference.poses.keys.sorted().map { name in
        let pose = reference.poses[name]!
        return try PairSeparation.histogram(image: pose, mask: MaskGeometry.mask(of: pose))
      }
    }
    let left = try PairSeparation.histogram(image: image, mask: split.left)
    let right = try PairSeparation.histogram(image: image, mask: split.right)
    let assignment = try PairSeparation.assign(left: left, right: right, references: histograms)
    let sides = [(assignment.leftID, split.left), (assignment.rightID, split.right)]
    var placements: [PairPlacement] = []
    var scales: [PairScale] = []
    var rawRatios: [String: Double] = [:]
    for (id, observed) in sides {
      let reference = references.first { $0.id == id }!
      var best: (name: String, mirrored: Bool, fit: MaskFitting.Similarity, mask: AlphaMask)?
      for name in reference.poses.keys.sorted() {
        let embedded = try embed(reference.poses[name]!, width: image.width, height: image.height)
        for mirrored in [false, true] {
          let pose = mirrored ? mirror(embedded) : embedded
          let refMask = MaskGeometry.mask(of: pose)
          if let fit = MaskFitting.fit(reference: refMask, observed: observed),
            best == nil || fit.iou > best!.fit.iou
          {
            best = (name, mirrored, fit, refMask)
          }
        }
      }
      guard let best else { throw PackValidationError("pair.\(id).pose", "unable to fit pose") }
      let foot = try Alignment.foot(best.mask)
      let cx = Double(image.width) / 2
      let cy = Double(image.height) / 2
      let pos = PackPoint(
        x: cx + (foot.x - cx) * best.fit.scale + best.fit.translateX,
        y: cy + (foot.y - cy) * best.fit.scale + best.fit.translateY)
      let facing: PairPlacement.Facing =
        best.name == "front" ? .front : (best.mirrored ? .left : .right)
      placements.append(PairPlacement(character: id, foot: pos, pose: best.name, facing: facing))
      if let rawPose = reference.rawPoses[best.name] {
        let embedded = try embed(rawPose, width: image.width, height: image.height)
        let oriented = best.mirrored ? mirror(embedded) : embedded
        if let rawFit = MaskFitting.fit(
          reference: MaskGeometry.mask(of: oriented), observed: observed)
        {
          rawRatios[id] = rawFit.scale
        }
      }
      let referenceWidth = reference.poses[best.name]!.width
      scales.append(
        PairScale(
          character: id,
          pairToSingle: Double(referenceWidth) / Double(image.height) / best.fit.scale))
    }
    return PairMatch(
      placements: placements, scales: scales, confidence: assignment.confidence,
      rawScaleRatios: rawRatios, splitColumn: split.x, splitForeground: split.columnForeground)
  }
}
