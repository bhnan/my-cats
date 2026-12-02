import Darwin
import Foundation
import Testing

@testable import PetPackKit

@Test func cacheCopiesSourcesSkipsUnchangedAndRebuildsPatchedToy() throws {
  let fm = FileManager.default
  let root = fm.temporaryDirectory.appendingPathComponent("mycats-cache-\(UUID().uuidString)")
  defer { try? fm.removeItem(at: root) }
  let source = root.appendingPathComponent("source/toys")
  let patch = root.appendingPathComponent("patch/toys")
  let output = root.appendingPathComponent("packs")
  try fm.createDirectory(at: source, withIntermediateDirectories: true)
  try fm.createDirectory(at: patch, withIntermediateDirectories: true)
  func toy(_ red: UInt8) -> RasterImage {
    let w = 512
    let h = 512
    var pixels = [UInt8](repeating: 0, count: w * h * 4)
    for i in 0..<(w * h) {
      pixels[i * 4] = 64
      pixels[i * 4 + 1] = 177
      pixels[i * 4 + 2] = 0
      pixels[i * 4 + 3] = 255
    }
    for y in 180..<300 {
      for x in 180..<300 {
        let i = (y * w + x) * 4
        pixels[i] = 40
        pixels[i + 1] = 70
        pixels[i + 2] = red
      }
    }
    return RasterImage(width: w, height: h, bgra: pixels)
  }
  let sourceFile = source.appendingPathComponent("toy_yarn_ball.png")
  let patchFile = patch.appendingPathComponent("toy_yarn_ball.png")
  try toy(150).writePNG(sourceFile)
  try toy(200).writePNG(patchFile)
  let original = try Data(contentsOf: sourceFile)
  let sourceRoot = source.deletingLastPathComponent()
  try Data("source notes".utf8).write(to: sourceRoot.appendingPathComponent("README.md"))
  try ImportCache.compile(input: sourceRoot, outputRoot: output)
  let manifestURL = output.appendingPathComponent("sources/manifest.json")
  func manifest() throws -> SourceManifest {
    try JSONDecoder().decode(SourceManifest.self, from: Data(contentsOf: manifestURL))
  }
  let first = try manifest()
  let key = "toy:toy_yarn_ball"
  #expect(first.files["README.md"] != nil)
  #expect(first.files["toys/toy_yarn_ball.png"]?.sha256 == (try ImportCache.sha256(sourceFile)))
  #expect(first.files["toys/toy_yarn_ball.png"]?.source == sourceFile.path)
  Thread.sleep(forTimeInterval: 1.1)
  try ImportCache.compile(input: source, outputRoot: output)
  let unchanged = try manifest()
  #expect(unchanged.packages[key] == first.packages[key])
  try ImportCache.compile(input: patch, outputRoot: output)
  let changed = try manifest()
  #expect(changed.packages[key]?.fingerprint != first.packages[key]?.fingerprint)
  #expect(changed.files["toys/toy_yarn_ball.png"]?.source == patchFile.path)
  #expect(try Data(contentsOf: sourceFile) == original)
  #expect(
    try ImportCache.sha256(output.appendingPathComponent("sources/toys/toy_yarn_ball.png"))
      == ImportCache.sha256(patchFile))
}

@Test func concurrentImportUsesAnAdvisoryLock() throws {
  let fm = FileManager.default
  let root = fm.temporaryDirectory.appendingPathComponent("mycats-lock-\(UUID().uuidString)")
  defer { try? fm.removeItem(at: root) }
  let output = root.appendingPathComponent("packs")
  let sources = output.appendingPathComponent("sources")
  let input = root.appendingPathComponent("input")
  try fm.createDirectory(at: sources, withIntermediateDirectories: true)
  try fm.createDirectory(at: input, withIntermediateDirectories: true)
  let fd = open(sources.appendingPathComponent(".compile.lock").path, O_RDWR | O_CREAT, 0o600)
  #expect(fd >= 0)
  defer {
    _ = flock(fd, LOCK_UN)
    close(fd)
  }
  #expect(flock(fd, LOCK_EX | LOCK_NB) == 0)
  #expect(throws: PackValidationError("sources.lock", "another import is running")) {
    try ImportCache.compile(input: input, outputRoot: output)
  }
}

@Test func cacheCopiesSymlinkContentsRatherThanTheLink() throws {
  let fm = FileManager.default
  let root = fm.temporaryDirectory.appendingPathComponent("mycats-link-\(UUID().uuidString)")
  defer { try? fm.removeItem(at: root) }
  let source = root.appendingPathComponent("source/toys")
  let output = root.appendingPathComponent("packs")
  try fm.createDirectory(at: source, withIntermediateDirectories: true)
  let w = 512
  let h = 512
  var pixels = [UInt8](repeating: 0, count: w * h * 4)
  for i in 0..<(w * h) {
    pixels[i * 4] = 64
    pixels[i * 4 + 1] = 177
    pixels[i * 4 + 3] = 255
  }
  for y in 200..<300 {
    for x in 200..<300 {
      let i = (y * w + x) * 4
      pixels[i] = 40
      pixels[i + 1] = 70
      pixels[i + 2] = 150
    }
  }
  let real = root.appendingPathComponent("original.png")
  let link = source.appendingPathComponent("toy_yarn_ball.png")
  try RasterImage(width: w, height: h, bgra: pixels).writePNG(real)
  try fm.createSymbolicLink(at: link, withDestinationURL: real)
  try ImportCache.compile(input: source, outputRoot: output)
  let cached = output.appendingPathComponent("sources/toys/toy_yarn_ball.png")
  #expect(try cached.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false)
  #expect(try ImportCache.sha256(cached) == ImportCache.sha256(real))
}

@Test func existingPairIdentitySurvivesThirdCharacterImport() throws {
  #expect(
    try ImportCache.resolvePairCharacters(cats: ["xiashu", "xiaodongxi"], existingPairs: []) == [
      "xiaodongxi", "xiashu",
    ])
  #expect(
    try ImportCache.resolvePairCharacters(
      cats: ["xiashu", "xiaodongxi", "xiashu2"], existingPairs: [["xiashu", "xiaodongxi"]]) == [
        "xiaodongxi", "xiashu",
      ])
  #expect(throws: (any Error).self) {
    try ImportCache.resolvePairCharacters(cats: ["a", "b", "c"], existingPairs: [])
  }
  #expect(throws: (any Error).self) {
    try ImportCache.resolvePairCharacters(
      cats: ["a", "b", "c"], existingPairs: [["a", "b"], ["b", "c"]])
  }
}

@Test func categorizedImportKeepsSourcesAndTypedPackageRoots() throws {
  let fm = FileManager.default
  let root = fm.temporaryDirectory.appendingPathComponent("mycats-categories-\(UUID().uuidString)")
  defer { try? fm.removeItem(at: root) }
  let input = root.appendingPathComponent("input/toys")
  let output = root.appendingPathComponent("support")
  try fm.createDirectory(at: input, withIntermediateDirectories: true)
  let w = 512
  let h = 512
  var pixels = [UInt8](repeating: 0, count: w * h * 4)
  for i in 0..<(w * h) {
    pixels[i * 4] = 64
    pixels[i * 4 + 1] = 177
    pixels[i * 4 + 3] = 255
  }
  for y in 200..<300 {
    for x in 200..<300 {
      let i = (y * w + x) * 4
      pixels[i] = 40
      pixels[i + 1] = 70
      pixels[i + 2] = 150
    }
  }
  let file = input.appendingPathComponent("toy_yarn_ball.png")
  try RasterImage(width: w, height: h, bgra: pixels).writePNG(file)
  try ImportCache.compile(input: input, outputRoot: output, categorized: true)
  #expect(
    fm.fileExists(atPath: output.appendingPathComponent("toys/toy_yarn_ball.toy/toy.json").path))
  #expect(fm.fileExists(atPath: output.appendingPathComponent("sources/manifest.json").path))
  #expect(
    fm.fileExists(atPath: output.appendingPathComponent("sources/toys/toy_yarn_ball.png").path))
  #expect(!fm.fileExists(atPath: output.appendingPathComponent("toy_yarn_ball.toy").path))
}

@Test func importRecognizesStandaloneFoodAndCachesIt() throws {
  let fm = FileManager.default
  let root = fm.temporaryDirectory.appendingPathComponent("mycats-food-import-\(UUID().uuidString)")
  defer { try? fm.removeItem(at: root) }
  let input = root.appendingPathComponent("new-food")
  let output = root.appendingPathComponent("support")
  try fm.createDirectory(at: input, withIntermediateDirectories: true)
  let w = 512
  var pixels = [UInt8](repeating: 0, count: w * w * 4)
  for i in 0..<(w * w) {
    pixels[i * 4] = 64
    pixels[i * 4 + 1] = 177
    pixels[i * 4 + 3] = 255
  }
  for y in 200..<300 {
    for x in 200..<300 {
      let i = (y * w + x) * 4
      pixels[i] = 40
      pixels[i + 1] = 70
      pixels[i + 2] = 150
    }
  }
  try RasterImage(width: w, height: w, bgra: pixels).writePNG(
    input.appendingPathComponent("food_treat.png"))
  try ImportCache.compile(input: input, outputRoot: output, categorized: true)
  let package = output.appendingPathComponent("toys/food_treat.toy")
  #expect(fm.fileExists(atPath: package.appendingPathComponent("toy.json").path))
  #expect(try PackageValidator.validate(at: package).isEmpty)
  #expect(fm.fileExists(atPath: output.appendingPathComponent("sources/toys/food_treat.png").path))
}
