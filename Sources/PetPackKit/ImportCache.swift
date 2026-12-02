import CryptoKit
import Darwin
import Foundation

public struct CachedSourceEntry: Codable, Equatable, Sendable {
  public var sha256: String
  public var source: String
  public var importedAt: String
}
public struct CachedPackageState: Codable, Equatable, Sendable {
  public var fingerprint: String
  public var compiledAt: String
}
public struct SourceManifest: Codable, Equatable, Sendable {
  public var format: String
  public var files: [String: CachedSourceEntry]
  public var packages: [String: CachedPackageState]
}

/// M2 package-granularity source cache. Original input directories are read-only.
public enum ImportCache {
  /// Bump this whenever an output-affecting compiler algorithm or schema changes.
  public static let compilerVersion = "mycats.m2/3.11-2"
  public static let characterAlgorithmVersion =
    "phase2-v2-trim-rate-grip-personality/1.4-a1"
  public static let segmentCodecVersion = "hevc-alpha-bt709-autorelease/1"
  private static let accepted = Set(["png", "mp4", "mov", "json", "md"])
  private static func digest(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }
  public static func sha256(_ url: URL) throws -> String {
    digest(try Data(contentsOf: url, options: .mappedIfSafe))
  }
  private static func now() -> String { ISO8601DateFormatter().string(from: Date()) }
  private static func safeComponent(_ name: String) -> Bool {
    !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\\")
      && !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
  }
  private static func files(in directory: URL) throws -> [URL] {
    let fm = FileManager.default
    guard
      let enumerator = fm.enumerator(
        at: directory, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
        options: [.skipsHiddenFiles])
    else { throw PackValidationError("input", "cannot list \(directory.path)") }
    var result: [URL] = []
    for case let url as URL in enumerator {
      let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
      let targetRegular =
        values.isSymbolicLink == true
        && (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey])
          .isRegularFile) == true
      if (values.isRegularFile == true || targetRegular)
        && accepted.contains(url.pathExtension.lowercased())
      {
        result.append(url)
      }
    }
    return result.sorted { $0.path < $1.path }
  }
  private static func load(_ url: URL) throws -> SourceManifest {
    guard FileManager.default.fileExists(atPath: url.path) else {
      return SourceManifest(format: "mycats.sources/1", files: [:], packages: [:])
    }
    let m: SourceManifest
    do { m = try JSONDecoder().decode(SourceManifest.self, from: Data(contentsOf: url)) } catch {
      throw PackValidationError("sources.manifest", "cannot decode: \(error)")
    }
    guard m.format == "mycats.sources/1" else {
      throw PackValidationError("sources.manifest.format", "unsupported version \(m.format)")
    }
    return m
  }
  private static func save(_ manifest: SourceManifest, _ url: URL) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    try encoder.encode(manifest).write(to: url, options: .atomic)
  }
  private static func category(_ directory: URL, cache: URL) throws -> String? {
    let fm = FileManager.default
    let names = (try? fm.contentsOfDirectory(atPath: directory.path)) ?? []
    if names.contains(where: {
      ($0.hasPrefix("toy_") && $0.lowercased().hasSuffix(".png")) || $0 == "food_treat.png"
    })
      || directory.lastPathComponent == "toys"
    {
      return "toys"
    }
    let pairMarkers: Set<String> = [
      "pair_cuddle.png", "pair_sleep_apart.png", "pair_sit_side.png", "pair_face_off.png",
      "cuddle_in.mp4", "cuddle_loop.mp4", "cuddle_out.mp4", "groom_each_other.mp4",
      "play_fight.mp4", "cuddle_in.mov", "cuddle_loop.mov", "cuddle_out.mov",
      "groom_each_other.mov", "play_fight.mov",
    ]
    if !Set(names).isDisjoint(with: pairMarkers) || directory.lastPathComponent == "pair" {
      return "pair"
    }
    if names.contains("character.json"),
      let data = try? Data(contentsOf: directory.appendingPathComponent("character.json")),
      let source = try? PackCodec.readCharacterSource(data).value
    {
      return source.id
    }
    if names.contains("base_front.png") || names.contains("base_side.png")
      || names.contains("idle.mp4") || names.contains("idle.mov") || names.contains("walk.mp4")
      || names.contains("walk.mov") || names.contains("character.json")
      || fm.fileExists(atPath: cache.appendingPathComponent(directory.lastPathComponent).path)
    {
      return directory.lastPathComponent
    }
    return nil
  }
  private static func categories(input: URL, cache: URL) throws -> [(String, URL)] {
    let fm = FileManager.default
    var isDirectory: ObjCBool = false
    guard fm.fileExists(atPath: input.path, isDirectory: &isDirectory), isDirectory.boolValue else {
      throw PackValidationError("input", "expected an existing directory")
    }
    if let single = try category(input, cache: cache) {
      guard safeComponent(single) else {
        throw PackValidationError("input.category", "unsafe category name")
      }
      return [(single, input)]
    }
    let children = try fm.contentsOfDirectory(
      at: input, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
    ).sorted { $0.lastPathComponent < $1.lastPathComponent }
    var found: [(String, URL)] = []
    for child in children
    where (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
      if let name = try category(child, cache: cache) {
        guard safeComponent(name) else {
          throw PackValidationError("input.category", "unsafe category name")
        }
        found.append((name, child))
      }
    }
    guard !found.isEmpty else {
      throw PackValidationError(
        "input",
        "no recognizable character, pair or toys; a partial patch must use its original category directory name"
      )
    }
    guard Set(found.map(\.0)).count == found.count else {
      throw PackValidationError("input", "multiple directories map to the same category")
    }
    return found
  }
  /// Copies changed files through same-directory temporary files and atomic rename.
  /// Existing cache entries not present in a patch remain in place.
  private static func importSources(input: URL, cache: URL, manifest: inout SourceManifest) throws {
    let fm = FileManager.default
    let groups = try categories(input: input, cache: cache)
    let stage = cache.appendingPathComponent(".incoming-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: stage, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: stage) }
    var staged: [(URL, URL)] = []
    func stageSource(_ source: URL, relative: String) throws {
      guard !relative.split(separator: "/", omittingEmptySubsequences: false).contains("..") else {
        throw PackValidationError("input", "unsafe relative path")
      }
      let hash = try sha256(source)
      let target = cache.appendingPathComponent(relative)
      if source.standardizedFileURL.resolvingSymlinksInPath()
        != target.standardizedFileURL.resolvingSymlinksInPath(), (try? sha256(target)) != hash
      {
        let temp = stage.appendingPathComponent(relative)
        try fm.createDirectory(
          at: temp.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: source.resolvingSymlinksInPath(), to: temp)
        staged.append((temp, target))
      }
      manifest.files[relative] = CachedSourceEntry(
        sha256: hash, source: source.standardizedFileURL.path, importedAt: now())
    }
    for (category, directory) in groups {
      let prefix = directory.standardizedFileURL.path + "/"
      for source in try files(in: directory) {
        let path = source.standardizedFileURL.path
        guard path.hasPrefix(prefix) else {
          throw PackValidationError("input", "source path is outside its category")
        }
        try stageSource(source, relative: category + "/" + String(path.dropFirst(prefix.count)))
      }
    }
    if !groups.contains(where: { $0.1.standardizedFileURL == input.standardizedFileURL }) {
      let topLevel = try fm.contentsOfDirectory(
        at: input, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
      for file in topLevel
      where file.pathExtension.lowercased() == "md"
        && (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
      {
        try stageSource(file, relative: file.lastPathComponent)
      }
    }
    for (source, target) in staged {
      try fm.createDirectory(
        at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
      let root = cache.standardizedFileURL.resolvingSymlinksInPath().path
      let parent = target.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath()
        .path
      guard parent == root || parent.hasPrefix(root + "/") else {
        throw PackValidationError("sources", "cache target escapes source directory")
      }
      guard rename(source.path, target.path) == 0 else {
        throw PackValidationError("sources", String(cString: strerror(errno)))
      }
    }
  }
  private static func verifyCache(_ manifest: SourceManifest, cache: URL) throws {
    let root = cache.standardizedFileURL.resolvingSymlinksInPath().path
    for (relative, entry) in manifest.files {
      guard !relative.hasPrefix("/"),
        !relative.split(separator: "/", omittingEmptySubsequences: false).contains("..")
      else { throw PackValidationError("sources.manifest.files", "unsafe path") }
      let file = cache.appendingPathComponent(relative).standardizedFileURL
        .resolvingSymlinksInPath()
      guard file.path.hasPrefix(root + "/") else {
        throw PackValidationError("sources.\(relative)", "cached file escapes cache")
      }
      guard (try? sha256(file)) == entry.sha256 else {
        throw PackValidationError(
          "sources.\(relative)", "cached content is missing or changed outside import")
      }
    }
  }
  private static func sourcePoseHashes(_ id: String, cache: URL, manifest: SourceManifest) throws
    -> [String]
  {
    let directory = cache.appendingPathComponent(id)
    let description = directory.appendingPathComponent("character.json")
    let paths: [String]
    if FileManager.default.fileExists(atPath: description.path) {
      paths = try PackCodec.readCharacterSource(Data(contentsOf: description)).value.poses.map(
        \.image)
    } else {
      paths = Array(CatTemplate.poseFiles.values)
    }
    return paths.sorted().compactMap { name in
      manifest.files[id + "/" + name].map { "source-pose:\(id)/\(name)=\($0.sha256)" }
    }
  }
  private static func fingerprint(category: String, manifest: SourceManifest, extra: [String])
    -> String
  {
    let prefix = category + "/"
    let entries = manifest.files.keys.filter { $0.hasPrefix(prefix) }.sorted().map {
      "\($0)=\(manifest.files[$0]!.sha256)"
    }
    return digest(Data(([compilerVersion] + entries + extra).joined(separator: "\n").utf8))
  }
  private static func overrideHash(source: URL, output: URL) throws -> String {
    let fm = FileManager.default
    if fm.fileExists(atPath: source.path) { return try sha256(source) }
    if fm.fileExists(atPath: output.path) { return try sha256(output) }
    return "none"
  }
  /// Fingerprint of the artifacts affecting pair matching and common geometry.
  private static func pairDependency(_ package: URL) throws -> String {
    let p = try PackCodec.readCharacter(
      Data(contentsOf: package.appendingPathComponent("character.json"))
    ).value
    let parts = try p.poses.sorted { $0.name < $1.name }.map {
      "\($0.name)=\(try sha256(package.appendingPathComponent($0.image)))"
    }
    return digest(
      Data((["\(p.canvas.width)x\(p.canvas.height)"] + parts).joined(separator: "\n").utf8))
  }
  private static func emit(_ message: String, progress: (@Sendable (String) -> Void)?) {
    FileHandle.standardOutput.write(Data((message + "\n").utf8))
    progress?(message)
  }

  /// Preserve an existing pair's explicit identities when another character is
  /// added; never silently bind a pair to an unrelated imported character.
  static func resolvePairCharacters(cats: [String], existingPairs: [[String]]) throws -> [String] {
    if cats.count == 2 { return cats.sorted() }
    let valid = existingPairs.filter {
      $0.count == 2 && Set($0).count == 2 && Set($0).isSubset(of: Set(cats))
    }
    guard valid.count == 1 else {
      throw PackValidationError(
        "pair.characters", "cannot infer a unique existing pair among \(cats.count) characters")
    }
    return valid[0].sorted()
  }
  /// Imports a full tree or partial category patch, then builds only invalidated packages.
  public static func compile(
    input: URL, outputRoot: URL, categorized: Bool = false,
    progress: (@Sendable (String) -> Void)? = nil
  ) throws {
    let fm = FileManager.default
    let cache = outputRoot.appendingPathComponent("sources", isDirectory: true)
    let inputPath = input.standardizedFileURL.resolvingSymlinksInPath().path
    let outputPath = outputRoot.standardizedFileURL.resolvingSymlinksInPath().path
    if outputPath == inputPath || outputPath.hasPrefix(inputPath + "/") {
      throw PackValidationError("output", "output directory must not be inside the input tree")
    }
    let characterRoot =
      categorized ? outputRoot.appendingPathComponent("characters", isDirectory: true) : outputRoot
    let pairRoot =
      categorized ? outputRoot.appendingPathComponent("pairs", isDirectory: true) : outputRoot
    let toyRoot =
      categorized ? outputRoot.appendingPathComponent("toys", isDirectory: true) : outputRoot
    for dir in [cache, characterRoot, pairRoot, toyRoot] {
      try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    emit("PREPARE sources", progress: progress)
    let lock = cache.appendingPathComponent(".compile.lock")
    let fd = open(lock.path, O_RDWR | O_CREAT, 0o600)
    guard fd >= 0 else { throw PackValidationError("sources.lock", "cannot open lock file") }
    guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
      close(fd)
      throw PackValidationError("sources.lock", "another import is running")
    }
    _ = ftruncate(fd, 0)
    let pidText = "\(getpid())\n"
    _ = pidText.withCString { write(fd, $0, strlen($0)) }
    defer {
      _ = flock(fd, LOCK_UN)
      close(fd)
    }
    let manifestURL = cache.appendingPathComponent("manifest.json")
    var manifest = try load(manifestURL)
    try importSources(input: input, cache: cache, manifest: &manifest)
    try verifyCache(manifest, cache: cache)
    try save(manifest, manifestURL)
    let names = try fm.contentsOfDirectory(
      at: cache, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
    ).filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }.map(
      \.lastPathComponent
    ).sorted()
    let cats = names.filter { $0 != "pair" && $0 != "toys" }
    for id in cats {
      let source = cache.appendingPathComponent(id)
      let destination = characterRoot.appendingPathComponent("\(id).character")
      let key = "character:\(id)"
      let override = try overrideHash(
        source: source.appendingPathComponent("overrides.json"),
        output: destination.appendingPathComponent("overrides.json"))
      let stamp = fingerprint(
        category: id, manifest: manifest,
        extra: ["override=\(override)", "character-algorithm=\(characterAlgorithmVersion)"])
      if manifest.packages[key]?.fingerprint == stamp,
        (try? PackageValidator.validate(at: destination)) != nil
      {
        emit("SKIP \(destination.path)", progress: progress)
        continue
      }
      let start = Date()
      let out = try CharacterCompiler.compile(input: source, outputRoot: characterRoot)
      manifest.packages[key] = CachedPackageState(fingerprint: stamp, compiledAt: now())
      try save(manifest, manifestURL)
      emit(
        "PASS \(out.path) seconds=\(String(format:"%.2f",Date().timeIntervalSince(start)))",
        progress: progress)
    }
    if names.contains("pair") {
      let existing = (try fm.contentsOfDirectory(at: pairRoot, includingPropertiesForKeys: nil))
        .filter { $0.pathExtension == "pair" }.compactMap { directory in
          (try? PackCodec.readPair(Data(contentsOf: directory.appendingPathComponent("pair.json"))))?
            .value.characters
        }
      let pairCats = try resolvePairCharacters(cats: cats, existingPairs: existing)
      let pairID = pairCats.joined(separator: "+")
      let source = cache.appendingPathComponent("pair")
      let destination = pairRoot.appendingPathComponent("\(pairID).pair")
      let key = "pair:\(pairID)"
      let dependencies = try pairCats.map {
        "\($0)=\(try pairDependency(characterRoot.appendingPathComponent("\($0).character")))"
      }
      let override = try overrideHash(
        source: source.appendingPathComponent("overrides.json"),
        output: destination.appendingPathComponent("overrides.json"))
      let sourcePoses = try pairCats.flatMap {
        try sourcePoseHashes($0, cache: cache, manifest: manifest)
      }
      let stamp = fingerprint(
        category: "pair", manifest: manifest,
        extra: dependencies + sourcePoses + [
          "override=\(override)", "segment-codec=\(segmentCodecVersion)",
        ])
      if manifest.packages[key]?.fingerprint == stamp,
        (try? PackageValidator.validate(at: destination)) != nil
      {
        emit("SKIP \(destination.path)", progress: progress)
      } else {
        let start = Date()
        let out = try PairCompiler.compile(
          input: source, outputRoot: pairRoot, characterIDs: pairCats, characterRoot: characterRoot)
        manifest.packages[key] = CachedPackageState(fingerprint: stamp, compiledAt: now())
        try save(manifest, manifestURL)
        emit(
          "PASS \(out.path) seconds=\(String(format:"%.2f",Date().timeIntervalSince(start)))",
          progress: progress)
      }
    }
    if names.contains("toys") {
      let source = cache.appendingPathComponent("toys")
      let toys = (try fm.contentsOfDirectory(atPath: source.path)).filter {
        ($0.hasPrefix("toy_") && $0.hasSuffix(".png")) || $0 == "food_treat.png"
      }.sorted()
      for file in toys {
        let id = URL(fileURLWithPath: file).deletingPathExtension().lastPathComponent
        let destination = toyRoot.appendingPathComponent("\(id).toy")
        let key = "toy:\(id)"
        guard let entry = manifest.files["toys/\(file)"] else {
          throw PackValidationError("sources.\(file)", "missing hash entry")
        }
        let stamp = digest(Data("\(compilerVersion)\n\(entry.sha256)".utf8))
        if manifest.packages[key]?.fingerprint == stamp,
          (try? PackageValidator.validate(at: destination)) != nil
        {
          emit("SKIP \(destination.path)", progress: progress)
          continue
        }
        let start = Date()
        let out = try ToyCompiler.compile(
          input: source.appendingPathComponent(file), outputRoot: toyRoot)
        manifest.packages[key] = CachedPackageState(fingerprint: stamp, compiledAt: now())
        try save(manifest, manifestURL)
        emit(
          "PASS \(out.path) seconds=\(String(format:"%.2f",Date().timeIntervalSince(start)))",
          progress: progress)
      }
    }
  }
}
