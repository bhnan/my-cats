import CoreMedia
import Foundation

public enum PackageValidator {
  /// Validates JSON, required referenced files and the binary mask payloads.
  /// Paths must stay inside the package even when symbolic links are involved.
  public static func validate(at root: URL) throws -> [String] {
    let fm = FileManager.default
    func read(_ name: String) throws -> Data {
      let url = root.appendingPathComponent(name)
      do { return try Data(contentsOf: url) } catch {
        throw PackValidationError(name, "cannot read file: \(error.localizedDescription)")
      }
    }
    func requireFile(_ relative: String, _ field: String) throws -> URL {
      let rootPath = root.standardizedFileURL.resolvingSymlinksInPath().path
      let url = root.appendingPathComponent(relative).standardizedFileURL.resolvingSymlinksInPath()
      guard url.path.hasPrefix(rootPath + "/") else {
        throw PackValidationError(field, "path escapes package")
      }
      var isDirectory: ObjCBool = false
      guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue
      else { throw PackValidationError(field, "file not found: \(relative)") }
      return url
    }
    func additionalWarnings() throws -> [String] {
      let report = try PackCodec.readReport(read("report.json"))
      guard report.value.result != .fail else {
        throw PackValidationError("report.result", "failed quality report")
      }
      var warnings = report.warnings
      if report.value.result == .warning {
        warnings.append("report.result: quality report contains warnings")
      }
      if fm.fileExists(atPath: root.appendingPathComponent("overrides.json").path) {
        warnings += try PackCodec.readOverrides(read("overrides.json")).warnings
      }
      _ = try requireFile("report.html", "report.html")
      return warnings
    }
    if fm.fileExists(atPath: root.appendingPathComponent("character.json").path) {
      let result = try PackCodec.readCharacter(read("character.json"))
      for (i, p) in result.value.poses.enumerated() {
        _ = try requireFile(p.image, "poses[\(i)].image")
      }
      var formats: [(field: String, description: CMFormatDescription)] = []
      for (i, c) in result.value.clips.enumerated() {
        for (j, segment) in c.segments.enumerated() {
          let field = "clips[\(i)].segments[\(j)].file"
          let url = try requireFile(segment.file, field)
          let description = try VideoSegmentValidator.validate(
            url, frames: segment.frames, width: result.value.canvas.width,
            height: result.value.canvas.height, field: field)
          formats.append((field, description))
        }
      }
      try VideoSegmentValidator.validateCompatible(formats)
      for (i, m) in result.value.masks.enumerated() {
        let url = try requireFile(m.file, "masks[\(i)].file")
        let frames = try MaskFile.decode(Data(contentsOf: url))
        guard frames.count == m.frames else {
          throw PackValidationError("masks[\(i)].frames", "manifest and mask file disagree")
        }
      }
      let legacy = result.value.clips.enumerated().compactMap { index, clip -> String? in
        guard clip.type == .loop && clip.exitRanges == nil else { return nil }
        return
          "clips[\(index)].exitRanges: missing in legacy package; runtime uses 8-frame fallback"
      }
      let heldWarnings = HeldEffect.warning(result.value.personalityV2).map { [$0] } ?? []
      return result.warnings + legacy + heldWarnings + (try additionalWarnings())
    }
    if fm.fileExists(atPath: root.appendingPathComponent("pair.json").path) {
      let result = try PackCodec.readPair(read("pair.json"))
      for (name, file) in result.value.hubs { _ = try requireFile(file, "hubs.\(name)") }
      for (i, c) in result.value.clips.enumerated() {
        for (j, segment) in c.segments.enumerated() {
          let field = "clips[\(i)].segments[\(j)].file"
          let url = try requireFile(segment.file, field)
          try VideoSegmentValidator.validate(
            url, frames: segment.frames, width: result.value.canvas.width,
            height: result.value.canvas.height, field: field)
        }
      }
      for (i, m) in result.value.masks.enumerated() {
        let url = try requireFile(m.file, "masks[\(i)].file")
        let frames = try MaskFile.decode(Data(contentsOf: url))
        guard frames.count == m.frames else {
          throw PackValidationError("masks[\(i)].frames", "manifest and mask file disagree")
        }
      }
      return result.warnings + (try additionalWarnings())
    }
    if fm.fileExists(atPath: root.appendingPathComponent("toy.json").path) {
      let result = try PackCodec.readToy(read("toy.json"))
      let image = try RasterImage.readPNG(requireFile(result.value.image, "image"))
      guard image.width == result.value.canvas.width, image.height == result.value.canvas.height
      else { throw PackValidationError("canvas", "does not match image dimensions") }
      return result.warnings + (try additionalWarnings())
    }
    throw PackValidationError("$", "package lacks character.json, pair.json or toy.json")
  }
}
