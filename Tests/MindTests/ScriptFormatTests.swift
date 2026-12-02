import Foundation
import Testing

@testable import Mind

@Test func realBuiltinScriptsLoad() throws {
  let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(
    "Resources/scripts")
  let library = try ScriptLibrary.load(directory: root)
  #expect(library.issues.isEmpty)
  #expect(library.scripts.count == 18)
  #expect(
    Set(library.scripts.filter { $0.kind == .toy }.map(\.id)) == Set(["toy_ball", "toy_lure"]))
  #expect(
    Set(library.scripts.filter { $0.kind == .object }.map(\.id))
      == Set(["folder_perch", "folder_beside", "folder_nap"]))
  for s in library.scripts {
    let roundtrip = try JSONDecoder().decode(ScriptDefinition.self, from: JSONEncoder().encode(s))
    #expect(roundtrip == s)
  }
}
@Test func invalidScriptRejectedWithoutHidingGoodScripts() throws {
  let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: dir) }
  let good = """
    {"format":"mycats.scripts/1","id":"a","kind":"autonomous","cast":{"cat":{}},"score":{"weight":1},"steps":[{"wait":"timer","durationSec":1}]}
    """
  try
    ("[" + good + ","
    + good.replacingOccurrences(of: "\"a\"", with: "\"bad\"").replacingOccurrences(
      of: "\"wait\"", with: "\"dance\"") + "]").write(
      to: dir.appendingPathComponent("mixed.scripts.json"), atomically: true, encoding: .utf8)
  let library = try ScriptLibrary.load(directory: dir)
  #expect(library.scripts.map(\.id) == ["a"])
  #expect(library.issues.count == 1)
  #expect(library.issues[0].file == "mixed.scripts.json")
  #expect(library.issues[0].path.contains("steps[0].dance"))
}

@Test func explicitScreenPointRoundTrips() throws {
  let data = Data("{\"goto\":{\"x\":120,\"y\":240},\"timeoutSec\":10}".utf8)
  let step = try JSONDecoder().decode(ScriptStep.self, from: data)
  #expect(step.point?.x == 120)
  #expect(step.point?.y == 240)
  #expect(try JSONDecoder().decode(ScriptStep.self, from: JSONEncoder().encode(step)) == step)
}

@Test func invalidStepValuesReportExactPath() throws {
  let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: dir) }
  let data = """
    {"format":"mycats.scripts/1","id":"bad-pose","kind":"autonomous","cast":{"cat":{}},"score":{"weight":1},"steps":[{"pose":"flying"}]}
    """
  try data.write(
    to: dir.appendingPathComponent("bad.scripts.json"), atomically: true, encoding: .utf8)
  let library = try ScriptLibrary.load(directory: dir)
  #expect(library.scripts.isEmpty)
  #expect(
    library.issues.contains {
      $0.file == "bad.scripts.json" && $0.path == "$.steps[0].pose" && !$0.warning
    })
}

@Test func whenActorConditionsDecodeAndRejectUnknownSlot() throws {
  let raw = """
    {"format":"mycats.scripts/1","id":"s","kind":"social",
     "cast":{"a":{"needs":["sleep"]},"b":{"needs":["sleep"]}},
     "when":{"all":[],"actors":{"missing":["sleep"]}},
     "score":{"weight":1},"steps":[{"actor":"a","pose":"sleep"}]}
    """
  let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: dir) }
  try Data(raw.utf8).write(to: dir.appendingPathComponent("bad.scripts.json"))
  let library = try ScriptLibrary.load(directory: dir)
  #expect(library.scripts.isEmpty)
  #expect(library.issues.contains { $0.path == "$.when.actors.missing" && !$0.warning })
  let valid = raw.replacingOccurrences(of: "missing", with: "a")
  try Data(valid.utf8).write(to: dir.appendingPathComponent("bad.scripts.json"))
  let parsed = try ScriptLibrary.load(directory: dir)
  #expect(parsed.scripts.first?.when.actors?["a"] == ["sleep"])
}

@Test func greetingDistanceIsAConfigurableStepParameter() throws {
  let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(
    "Resources/scripts")
  let greeting = try #require(
    ScriptLibrary.load(directory: root).scripts.first { $0.id == "greeting" })
  let branches = try #require(greeting.steps.first?.steps)
  #expect(branches.map(\.distanceBodies) == [1.0, 1.0])
  let encoded = try JSONEncoder().encode(greeting)
  let decoded = try JSONDecoder().decode(ScriptDefinition.self, from: encoded)
  #expect(decoded == greeting)
}

@Test func builtinAndUserScriptsLoadTogetherAndInvalidUserFileIsIsolated() throws {
  let fm = FileManager.default
  let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  let built = root.appendingPathComponent("builtin")
  let user = root.appendingPathComponent("user")
  try fm.createDirectory(at: built, withIntermediateDirectories: true)
  try fm.createDirectory(at: user, withIntermediateDirectories: true)
  defer { try? fm.removeItem(at: root) }
  let template = """
    {"format":"mycats.scripts/1","id":"NAME","kind":"autonomous","cast":{"cat":{}},"score":{"weight":1},"steps":[{"wait":"timer","durationSec":1}]}
    """
  try template.replacingOccurrences(of: "NAME", with: "builtin").write(
    to: built.appendingPathComponent("one.scripts.json"), atomically: true, encoding: .utf8)
  try template.replacingOccurrences(of: "NAME", with: "user").write(
    to: user.appendingPathComponent("two.scripts.json"), atomically: true, encoding: .utf8)
  try template.replacingOccurrences(of: "NAME", with: "bad").replacingOccurrences(
    of: "\"wait\"", with: "\"dance\""
  ).write(to: user.appendingPathComponent("bad.scripts.json"), atomically: true, encoding: .utf8)
  let library = try ScriptLibrary.load(directories: [built, user])
  #expect(Set(library.scripts.map(\.id)) == ["builtin", "user"])
  #expect(
    library.issues.contains {
      $0.file == "bad.scripts.json" && $0.path.contains("steps[0].dance") && !$0.warning
    })
}

@Test func scriptImportValidatesAndKeepsOldFileOnFailure() throws {
  let fm = FileManager.default
  let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  let built = root.appendingPathComponent("builtin")
  let user = root.appendingPathComponent("user")
  let incoming = root.appendingPathComponent("incoming")
  for dir in [built, user, incoming] {
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
  }
  defer { try? fm.removeItem(at: root) }
  let good = """
    {"format":"mycats.scripts/1","id":"hello","kind":"autonomous","cast":{"cat":{}},"score":{"weight":1},"steps":[{"wait":"timer","durationSec":1}]}
    """
  let candidate = incoming.appendingPathComponent("hello.scripts.json")
  try good.write(to: candidate, atomically: true, encoding: .utf8)
  let library = try ScriptImport.importFile(candidate, builtin: built, user: user)
  #expect(library.scripts.map(\.id) == ["hello"])
  try good.replacingOccurrences(of: "\"wait\"", with: "\"dance\"").write(
    to: candidate, atomically: true, encoding: .utf8)
  #expect(throws: (any Error).self) {
    try ScriptImport.importFile(candidate, builtin: built, user: user)
  }
  #expect(
    try String(contentsOf: user.appendingPathComponent("hello.scripts.json"), encoding: .utf8)
      == good)
}

@Test func v2FormatRoundTripAndFoodStepsAreSupported() throws {
  let raw = """
    {"format":"mycats.scripts/2","id":"sample","kind":"autonomous","cast":{"cat":{}},"when":{"drive.play":{"op":"gte","value":0.6},"state":"sitting"},"score":{"weight":1},"steps":[{"goto":"treat","gait":"run"},{"consume":"treat"}]}
    """
  let script = try JSONDecoder().decode(ScriptDefinition.self, from: Data(raw.utf8))
  #expect(script.when.drives["play"] == .init(op: .gte, value: 0.6))
  #expect(script.steps.first?.gait == "run")
  #expect(
    try JSONDecoder().decode(ScriptDefinition.self, from: JSONEncoder().encode(script)) == script)
  let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: dir) }
  try Data(raw.utf8).write(to: dir.appendingPathComponent("v2.scripts.json"))
  let loaded = try ScriptLibrary.load(directory: dir)
  #expect(loaded.scripts.count == 1)
  #expect(!loaded.issues.contains { $0.warning && $0.path == "$.steps[1].consume" })
  let engine = ScriptEngine(library: loaded, bounds: .init(minX: 0, minY: 0, maxX: 100, maxY: 100))
  #expect(engine.scripts.count == 1)
}

@Test func futureV2SocialStepsAreNotMatched() {
  let script = ScriptDefinition(
    format: "mycats.scripts/2", id: "future", kind: .social, cast: ["a": .init(), "b": .init()],
    score: .init(weight: 1), steps: [.init(kind: .route, value: "test")])
  let actors = [
    MindActor(id: "a", capabilities: [], foot: .init(x: 0, y: 0), bodyLength: 50),
    MindActor(id: "b", capabilities: [], foot: .init(x: 50, y: 0), bodyLength: 50),
  ]
  #expect(script.unavailableInN4)
  #expect(
    SocialMatching.assignments(script: script, actors: actors, pairs: [], eligible: ["a", "b"])
      .isEmpty)
}
