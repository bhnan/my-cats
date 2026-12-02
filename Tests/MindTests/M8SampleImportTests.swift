import Core
import Foundation
import Testing

@testable import Mind

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_M8_SAMPLE"] != nil))
func m8SampleUserScriptImportsAndCanBeSelectedWithoutPair() throws {
  let fm = FileManager.default
  let sample = fm.homeDirectoryForCurrentUser.appendingPathComponent(
    "Projects/my-cats-assets/m8-evidence/face_sit.scripts.json")
  let builtin = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent(
    "Resources/scripts")
  let user = fm.temporaryDirectory.appendingPathComponent("mycats-m8-scripts-\(UUID().uuidString)")
  defer { try? fm.removeItem(at: user) }
  let library = try ScriptImport.importFile(sample, builtin: builtin, user: user)
  #expect(!library.issues.contains(where: { !$0.warning }))
  let script = try #require(library.scripts.first(where: { $0.id == "face_sit" }))
  let cats = [
    MindActor(
      id: "xiashu", tags: ["cat"], capabilities: ["idle", "move.walk"],
      foot: WorldPoint(x: 100, y: 100), bodyLength: 80),
    MindActor(
      id: "xiashu2", tags: ["cat"], capabilities: ["idle", "move.walk"],
      foot: WorldPoint(x: 200, y: 100), bodyLength: 80),
  ]
  var director = SocialDirector(seed: 42)
  let result = director.select(
    now: director.nextCheck, scripts: [script], actors: cats, pairs: [],
    eligible: ["xiashu", "xiashu2"])
  #expect(result?.scriptID == "face_sit")
}
