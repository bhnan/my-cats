import Foundation
import Testing

@testable import PetPackKit

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_M8_REAL_IMPORT"] != nil))
func realCategorizedImportAddsThirdCharacterWithoutRebindingPair() throws {
  let fm = FileManager.default
  let home = fm.homeDirectoryForCurrentUser
  let assets = home.appendingPathComponent("Projects/my-cats-assets/素材")
  let third = home.appendingPathComponent("Projects/my-cats-assets/m8-evidence/xiashu2-source")
  let scratch = fm.temporaryDirectory.appendingPathComponent(
    "mycats-m8-real-\(UUID().uuidString)", isDirectory: true)
  let output = scratch.appendingPathComponent("support")
  defer { try? fm.removeItem(at: scratch) }
  try fm.createDirectory(at: scratch, withIntermediateDirectories: true)
  let started = Date()
  try ImportCache.compile(input: assets, outputRoot: output, categorized: true)
  let pair = output.appendingPathComponent("pairs/xiaodongxi+xiashu.pair/pair.json")
  let before = try Data(contentsOf: pair)
  let pairHash = try ImportCache.sha256(pair)
  try ImportCache.compile(input: third, outputRoot: output, categorized: true)
  let character = output.appendingPathComponent("characters/xiashu2.character/character.json")
  let data = try Data(contentsOf: character)
  let package = try PackCodec.readCharacter(data).value
  #expect(package.id == "xiashu2")
  #expect(package.name == "夏树二号")
  #expect(package.personality["sleep"] == 2)
  #expect(!package.clips.contains(where: { $0.capabilities.contains("move.run") }))
  #expect(try ImportCache.sha256(pair) == pairHash)
  #expect(try Data(contentsOf: pair) == before)
  _ = try PackageValidator.validate(at: character.deletingLastPathComponent())
  let patch = scratch.appendingPathComponent("xiashu2")
  try fm.createDirectory(at: patch, withIntermediateDirectories: true)
  try Data("{bad json".utf8).write(to: patch.appendingPathComponent("character.json"))
  #expect(throws: (any Error).self) {
    try ImportCache.compile(input: patch, outputRoot: output, categorized: true)
  }
  #expect(try Data(contentsOf: character) == data)
  print(
    "M8 REAL categorized import: two cats + pair + toys + xiashu2, pair unchanged, no run, sleep=2, failed patch preserves old; total seconds=\(Date().timeIntervalSince(started))"
  )
}
