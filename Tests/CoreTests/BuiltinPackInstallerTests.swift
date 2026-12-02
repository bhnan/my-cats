import Foundation
import Testing
@testable import Core

private func writePack(_ root: URL, _ group: String, _ name: String, id: String, version: Int, build: Int = 0, content: String = "") throws {
  let dir = root.appendingPathComponent("\(group)/\(name)")
  try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  let kind = dir.pathExtension
  let json: [String: Any] = ["id": id, "format": "mycats.\(kind)/\(version)"]
  try JSONSerialization.data(withJSONObject: json).write(to: dir.appendingPathComponent("\(kind).json"))
  try Data(content.utf8).write(to: dir.appendingPathComponent("content"))
  if build > 0 { try "\(build)".write(to: dir.appendingPathComponent(".mycats-builtin-build"), atomically: true, encoding: .utf8) }
}
private func fixture() throws -> (URL, URL, AppDirectories) {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent("mycats-upgrade-\(UUID().uuidString)")
  let source = root.appendingPathComponent("bundle")
  let target = AppDirectories(root: root.appendingPathComponent("data"))
  try writePack(source, "characters", "a.character", id: "a", version: 2, build: 20, content: "new")
  try writePack(source, "pairs", "pair.pair", id: "pair", version: 1, build: 20, content: "new-pair")
  try writePack(source, "toys", "food.toy", id: "food", version: 1, build: 20, content: "food")
  try target.create()
  return (root, source, target)
}
private func content(_ url: URL) throws -> String {
  try String(contentsOf: url.appendingPathComponent("content"), encoding: .utf8)
}
@Test func upgradeReplacesOlderAndInstallsMissingPreservesCustom() throws {
  let (root, source, target) = try fixture()
  defer { try? FileManager.default.removeItem(at: root) }
  try writePack(target.root, "characters", "a.character", id: "a", version: 1, content: "old")
  try writePack(target.root, "characters", "custom.character", id: "custom", version: 1, content: "mine")
  try writePack(target.root, "pairs", "pair.pair", id: "pair", version: 1, build: 10, content: "old-pair")
  let result = try BuiltinPackInstaller.upgrade(from: source, into: target)
  #expect(try content(target.characters.appendingPathComponent("a.character")) == "new")
  #expect(try content(target.characters.appendingPathComponent("custom.character")) == "mine")
  #expect(try content(target.toys.appendingPathComponent("food.toy")) == "food")
  #expect(try content(target.pairs.appendingPathComponent("pair.pair")) == "new-pair")
  #expect(try content(try #require(result.backup).appendingPathComponent("characters/a.character")) == "old")
  #expect(try content(try #require(result.backup).appendingPathComponent("pairs/pair.pair")) == "old-pair")
  #expect(result.installed.contains("toys/food"))
  #expect(result.replaced.count == 2)
  let again = try BuiltinPackInstaller.upgrade(from: source, into: target)
  #expect(again.installed.isEmpty && again.replaced.isEmpty && again.backup == nil)
}
@Test func newerInstalledFormatOrBuildIsNotReplaced() throws {
  let (root, source, target) = try fixture()
  defer { try? FileManager.default.removeItem(at: root) }
  try writePack(target.root, "characters", "different-name.character", id: "a", version: 2, build: 21, content: "newer")
  _ = try BuiltinPackInstaller.upgrade(from: source, into: target)
  #expect(try content(target.characters.appendingPathComponent("different-name.character")) == "newer")
  #expect(!FileManager.default.fileExists(atPath: target.characters.appendingPathComponent("a.character").path))
}
@Test func upgradeFailureRollsBackAllPackages() throws {
  let (root, source, target) = try fixture()
  defer { try? FileManager.default.removeItem(at: root) }
  try writePack(target.root, "characters", "a.character", id: "a", version: 1, content: "old")
  try writePack(target.root, "pairs", "pair.pair", id: "pair", version: 1, build: 10, content: "old-pair")
  #expect(throws: (any Error).self) {
    try BuiltinPackInstaller.upgrade(from: source, into: target) { id in
      if id == "pair" { throw CocoaError(.fileWriteUnknown) }
    }
  }
  #expect(try content(target.characters.appendingPathComponent("a.character")) == "old")
  #expect(try content(target.pairs.appendingPathComponent("pair.pair")) == "old-pair")
  #expect(!FileManager.default.fileExists(atPath: target.toys.appendingPathComponent("food.toy").path))
}
@Test func missingBuiltinGroupDoesNotPartiallyInstall() throws {
  let (root, source, target) = try fixture()
  defer { try? FileManager.default.removeItem(at: root) }
  try FileManager.default.removeItem(at: source.appendingPathComponent("toys"))
  #expect(throws: (any Error).self) { try BuiltinPackInstaller.upgrade(from: source, into: target) }
  #expect(try FileManager.default.contentsOfDirectory(atPath: target.characters.path).isEmpty)
}
