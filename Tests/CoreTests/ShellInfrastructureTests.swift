import Foundation
import Testing

@testable import Core

@Test func preferencesPersistWithoutTouchingStandardDomain() throws {
  let name = "local.mycats.test.\(UUID().uuidString)"
  let defaults = try #require(UserDefaults(suiteName: name))
  defer { defaults.removePersistentDomain(forName: name) }
  let store = PreferencesStore(defaults: defaults)
  var p = try store.load()
  #expect(
    p.size == .medium && p.size.sittingHeight == 160 && p.activity == .low && p.foldersEnabled)
  p.size = .large
  p.activity = .high
  p.displayID = 77
  p.visible["cat"] = false
  p.displayNames["cat"] = "测试猫"
  try store.save(p)
  #expect(try PreferencesStore(defaults: defaults).load() == p)
}
@Test func supportDirectoriesAreTypeSeparated() throws {
  let base = FileManager.default.temporaryDirectory.appendingPathComponent(
    UUID().uuidString, isDirectory: true)
  defer { try? FileManager.default.removeItem(at: base) }
  let dirs = AppDirectories(root: base)
  try dirs.create()
  for child in [dirs.characters, dirs.pairs, dirs.toys, dirs.scripts, dirs.sources] {
    var isDir: ObjCBool = false
    #expect(
      FileManager.default.fileExists(atPath: child.path, isDirectory: &isDir) && isDir.boolValue)
  }
}
@Test func loggerRotatesWithinThreeBoundedFiles() throws {
  let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
    UUID().uuidString, isDirectory: true)
  defer { try? FileManager.default.removeItem(at: dir) }
  let logger = RollingFileLogger(directory: dir, maxBytes: 16, retainedFiles: 3)
  for i in 0..<10 { try logger.append("event-\(i)") }
  let files = try FileManager.default.contentsOfDirectory(
    at: dir, includingPropertiesForKeys: [.fileSizeKey])
  #expect(files.count == 3)
  for file in files {
    #expect(try #require(file.resourceValues(forKeys: [.fileSizeKey]).fileSize) <= 16)
  }
  let active = try String(contentsOf: dir.appendingPathComponent("mycats.log"), encoding: .utf8)
  #expect(active.contains("event-9"))
  #expect(throws: RollingLogError.entryTooLarge) {
    try logger.append(String(repeating: "x", count: 100))
  }
}

@Test func legacyPreferencesDefaultToShowingQuickActions() throws {
  let old = Data(
    #"{"size":"medium","activity":"low","foldersEnabled":true,"visible":{},"displayNames":{}}"#.utf8
  )
  var p = try JSONDecoder().decode(AppPreferences.self, from: old)
  #expect(p.showQuickActions)
  p.quickActionsEnabled = false
  let restored = try JSONDecoder().decode(AppPreferences.self, from: JSONEncoder().encode(p))
  #expect(!restored.showQuickActions)
}

@Test func legacyPreferencesDefaultToInterestBubblesAndPersistOptOut() throws {
  let old = Data(#"{"size":"medium","activity":"low","foldersEnabled":true,"visible":{},"displayNames":{}}"#.utf8)
  var preferences = try JSONDecoder().decode(AppPreferences.self, from: old)
  #expect(preferences.showInterestBubbles)
  preferences.interestBubblesEnabled = false
  let restored = try JSONDecoder().decode(AppPreferences.self, from: JSONEncoder().encode(preferences))
  #expect(!restored.showInterestBubbles)
}
