import Foundation
import Testing

@testable import PetPackKit

private func characterFixture() -> CharacterPackage {
  let polygon = PackCollision(
    kind: .polygon, radius: nil,
    points: [.init(x: 0, y: 0), .init(x: 10, y: 0), .init(x: 0, y: 10)])
  let poses = [
    CharacterPose(
      name: "front", purpose: .rest, image: "hubs/front.png", foot: .init(x: 50, y: 90),
      collision: polygon),
    CharacterPose(
      name: "side", purpose: .move, image: "hubs/side.png", foot: .init(x: 50, y: 90),
      collision: polygon),
  ]
  func clip(_ id: String, _ type: CharacterClip.Kind, _ from: String, _ to: String, _ tag: String)
    -> CharacterClip
  {
    CharacterClip(
      id: id, type: type, fromPose: from, toPose: to, capabilities: [tag],
      segments: [.init(name: "once", file: "clips/\(id)/once.mov", frames: 24)], loopRange: nil,
      transitions: [], interruptible: false, gaitSpeed: type == .gait ? 0.5 : nil, strike: nil)
  }
  let clips = [
    clip("idle", .loop, "front", "front", "idle"), clip("walk", .gait, "side", "side", "move.walk"),
    clip("stand_up", .once, "front", "side", "pose.change"),
    clip("sit_down", .once, "side", "front", "pose.change"),
  ]
  let masks = clips.map {
    CharacterMask(
      clip: $0.id, file: "masks/\($0.id).bin", format: "mycats.mask/1", frames: 24, width: 64,
      height: 64)
  }
  return CharacterPackage(
    format: "mycats.character/1", id: "xiashu", name: "夏树", tags: ["cat"],
    canvas: .init(width: 640, height: 640), poses: poses, clips: clips, masks: masks,
    body: .init(length: 230, sittingHeight: 170, maxJumpHeights: nil, maxJumpLengths: nil),
    personality: [:])
}
@Test func characterJSONRoundTripAndUnknownWarnings() throws {
  let value = characterFixture()
  let encoded = try PackCodec.encode(value)
  let read = try PackCodec.readCharacter(encoded)
  #expect(read.value == value)
  #expect(read.warnings.isEmpty)
  var root = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
  var poses = try #require(root["poses"] as? [[String: Any]])
  poses[0]["futureFlag"] = true
  root["poses"] = poses
  root["extra"] = 1
  let changed = try JSONSerialization.data(withJSONObject: root)
  let warnings = try PackCodec.readCharacter(changed).warnings
  #expect(warnings.contains("extra: unknown field ignored"))
  #expect(warnings.contains("poses[0].futureFlag: unknown field ignored"))
}
@Test func missingAndWrongFieldsHavePrecisePaths() throws {
  let encoded = try PackCodec.encode(characterFixture())
  var root = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
  var poses = try #require(root["poses"] as? [[String: Any]])
  poses[0].removeValue(forKey: "foot")
  root["poses"] = poses
  let data = try JSONSerialization.data(withJSONObject: root)
  #expect(throws: PackValidationError("poses[0].foot", "required field missing")) {
    try PackCodec.readCharacter(data)
  }
  root = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
  root["format"] = "mycats.character/9"
  let newer = try JSONSerialization.data(withJSONObject: root)
  #expect(
    throws: PackValidationError(
      "format",
      "unsupported version mycats.character/9; expected mycats.character/1 or meowyard.character/2")
  ) { try PackCodec.readCharacter(newer) }
}
@Test func unsafePackageFilePathIsRejected() throws {
  var value = characterFixture()
  value.poses[0].image = "../outside.png"
  #expect(
    throws: PackValidationError("poses[0].image", "must be a relative path inside the package")
  ) { try PackCodec.readCharacter(PackCodec.encode(value)) }
}

private let customSourceJSON = """
  {
    "format":"mycats.character-source/1", "id":"custom-cat", "name":"测试角色", "tags":["cat"],
    "poses":[{"name":"resting","purpose":"rest","image":"base_front.png"},{"name":"walking","purpose":"move","image":"base_side.png"}],
    "clips":[
      {"id":"idle","file":"idle.mov","type":"loop","fromPose":"resting","toPose":"resting","capabilities":["idle"]},
      {"id":"walk","file":"walk.mp4","type":"gait","fromPose":"walking","toPose":"walking","capabilities":["move.walk"]},
      {"id":"stand_up","file":"stand_up.mp4","type":"once","fromPose":"resting","toPose":"walking","capabilities":["pose.change"]},
      {"id":"sit_down","file":"sit_down.mp4","type":"once","fromPose":"walking","toPose":"resting","capabilities":["pose.change"]}
    ]
  }
  """
@Test func customSourceSupportsMOVAndValidatesGraph() throws {
  let source = try PackCodec.readCharacterSource(Data(customSourceJSON.utf8))
  #expect(source.value.id == "custom-cat")
  #expect(source.value.clips[0].file == "idle.mov")
  #expect(source.warnings.isEmpty)
}
@Test func customSourceRejectsUnsafeOutputID() throws {
  let bad = customSourceJSON.replacingOccurrences(of: "custom-cat", with: "../outside")
  #expect(throws: PackValidationError("id", "must be a single safe path component")) {
    try PackCodec.readCharacterSource(Data(bad.utf8))
  }
}

@Test func normalizedOverrideCoordinatesAreValidatedByField() throws {
  let good = """
    {"format":"mycats.overrides/1","clips":{"walk":{"firstFit":{"scale":0.7,"translateX":-0.1,"translateY":0.2},"pawPoints":[{"frame":5,"point":{"x":0.2,"y":0.9}}]}},"gaitSpeeds":{}}
    """
  _ = try PackCodec.readOverrides(Data(good.utf8))
  let bad = good.replacingOccurrences(of: "-0.1", with: "-1.1")
  #expect(throws: PackValidationError("clips.walk.firstFit.translateX", "must be in [-1,1]")) {
    try PackCodec.readOverrides(Data(bad.utf8))
  }
  let point = good.replacingOccurrences(of: "0.9", with: "1.9")
  #expect(
    throws: PackValidationError(
      "clips.walk.pawPoints[0]", "expected nonnegative source frame and normalized [0,1] point")
  ) { try PackCodec.readOverrides(Data(point.utf8)) }
}

@Test func unknownVersionIsRejectedBeforeDecodingFutureFields() {
  let data = Data("{\"format\":\"mycats.character/9\"}".utf8)
  #expect(
    throws: PackValidationError(
      "format",
      "unsupported version mycats.character/9; expected mycats.character/1 or meowyard.character/2")
  ) { try PackCodec.readCharacter(data) }
}

@Test func overridePawGroupsAreRecognizedAndDefaultToZero() throws {
  let data = Data(
    """
    {"format":"mycats.overrides/1","clips":{"swat":{"pawPoints":[{"frame":1,"point":{"x":0.2,"y":0.3}},{"frame":8,"point":{"x":0.3,"y":0.4}},{"frame":12,"point":{"x":0.4,"y":0.5},"group":1}]}},"gaitSpeeds":{}}
    """.utf8)
  let result = try PackCodec.readOverrides(data)
  #expect(result.warnings.isEmpty)
  let keys = try #require(result.value.clips["swat"]?.pawPoints)
  #expect(keys[0].group == nil)
  #expect(keys[2].group == 1)
  let groups = try PawReview.interpolate(keys)
  #expect(groups.map(\.count) == [8, 1])
}

@Test func exitRangesAreOptionalVersionOneButValidateBoundsAndOrder() throws {
  var value = characterFixture()
  value.clips[0].segments[0].name = "loop"
  value.clips[0].exitRanges = [PackFrameRange(start: 0, end: 3), PackFrameRange(start: 5, end: 24)]
  let decoded = try PackCodec.readCharacter(PackCodec.encode(value))
  #expect(decoded.warnings.isEmpty)
  #expect(decoded.value == value)
  value.clips[0].exitRanges = [PackFrameRange(start: 3, end: 25)]
  #expect(
    throws: PackValidationError(
      "clips[0].exitRanges[0]", "must be sorted, nonoverlapping and inside loop segment")
  ) { try PackCodec.readCharacter(PackCodec.encode(value)) }
  value.clips[0].exitRanges = [PackFrameRange(start: 4, end: 8), PackFrameRange(start: 7, end: 9)]
  #expect(
    throws: PackValidationError(
      "clips[0].exitRanges[1]", "must be sorted, nonoverlapping and inside loop segment")
  ) { try PackCodec.readCharacter(PackCodec.encode(value)) }
}

@Test func optionalMirrorAxisDefaultsToFootAndMustStayInCanvas() throws {
  var value = characterFixture()
  #expect(value.poses[0].mirrorAxisX == nil)
  value.poses[0].mirrorAxisX = 315.5
  let read = try PackCodec.readCharacter(PackCodec.encode(value))
  #expect(read.warnings.isEmpty)
  #expect(read.value.poses[0].mirrorAxisX == 315.5)
  value.poses[0].mirrorAxisX = 641
  #expect(throws: PackValidationError("poses[0].mirrorAxisX", "must be inside the canvas")) {
    try PackCodec.readCharacter(PackCodec.encode(value))
  }
}

@Test func customSourcePersonalityIsOptionalAndValidated() throws {
  let text = customSourceJSON.replacingOccurrences(
    of: "\"tags\":[\"cat\"]", with: "\"tags\":[\"cat\"], \"personality\":{\"sleep\":2}")
  let source = try PackCodec.readCharacterSource(Data(text.utf8))
  #expect(source.value.personality?["sleep"] == 2)
  #expect(source.warnings.isEmpty)
  let invalid = text.replacingOccurrences(of: "\"sleep\":2", with: "\"sleep\":-1")
  #expect(
    throws: PackValidationError("personality.sleep", "must be a finite nonnegative multiplier")
  ) { try PackCodec.readCharacterSource(Data(invalid.utf8)) }
}

@Test func v2RoundTripPreservesPersonalityAndV1StillLoads() throws {
  let legacy = characterFixture()
  let legacyRead = try PackCodec.readCharacter(PackCodec.encode(legacy))
  #expect(legacyRead.value == legacy)
  let personality: [String: PackJSON] = [
    "format": .string("meowyard.personality/1"),
    "scriptWeights": .object(["toy": .number(1.5), "social": .number(0.8)]),
    "drives": .object(["energy": .object(["initial": .number(0.8)])]),
    "zoomies": .null,
  ]
  var v2 = legacy
  v2.format = "meowyard.character/2"
  for i in v2.poses.indices { v2.poses[i].anchor = "foot" }
  v2.personalityV2 = personality
  v2.personality = PersonalityMapping.legacyWeights(personality)
  v2.quickActions = ["🧶"]
  v2.fallbacks = [
    CharacterFallback(
      capability: "pose.change", fromPose: "side", clip: "stand_up", crossfadeFrames: 6)
  ]
  v2.clips[0].trim = ClipTrim(leadingFrames: 2, trailingFrames: 3)
  v2.clips[0].playbackRate = 1.5
  let decoded = try PackCodec.readCharacter(PackCodec.encode(v2))
  #expect(decoded.value == v2)
  #expect(decoded.value.personality["toy_ball"] == 1.5)
  #expect(decoded.value.personality["greeting"] == 0.8)
  #expect(decoded.warnings.isEmpty)
}

@Test func v2PersonalityUnknownFieldsWarnAndInvalidWeightsAreRejected() throws {
  var v2 = characterFixture()
  v2.format = "meowyard.character/2"
  for i in v2.poses.indices { v2.poses[i].anchor = "foot" }
  v2.personalityV2 = ["scriptWeights": .object(["toy": .number(1.5)]), "future": .bool(true)]
  v2.personality = PersonalityMapping.legacyWeights(v2.personalityV2!)
  let read = try PackCodec.readCharacter(PackCodec.encode(v2))
  #expect(read.warnings.contains("personality.future: unknown field ignored"))
  v2.personalityV2 = ["scriptWeights": .object(["toy": .number(-1)])]
  #expect(
    throws: PackValidationError(
      "personality.scriptWeights.toy", "expected a finite nonnegative number")
  ) {
    try PackCodec.readCharacter(PackCodec.encode(v2))
  }
}

@Test func v2RequiresFootOrGripAnchor() throws {
  var v2 = characterFixture()
  v2.format = "meowyard.character/2"
  v2.personalityV2 = [:]
  #expect(throws: PackValidationError("poses[0].anchor", "required field missing")) {
    try PackCodec.readCharacter(PackCodec.encode(v2))
  }
  v2.poses[0].anchor = "none"
  #expect(throws: PackValidationError("poses[0].anchor", "expected foot or grip")) {
    try PackCodec.readCharacter(PackCodec.encode(v2))
  }
}

@Test func heldEffectAllowsKnownValuesAndWarnsForUnknown() {
  #expect(HeldEffect.resolve(["heldEffect": .string("hearts")]) == .hearts)
  #expect(HeldEffect.resolve(["heldEffect": .string("zzz")]) == .zzz)
  #expect(HeldEffect.resolve(["heldEffect": .null]) == nil)
  #expect(HeldEffect.warning(["heldEffect": .null]) == nil)
  #expect(HeldEffect.warning(["heldEffect": .string("stars")]) != nil)
  #expect(HeldEffect.resolve(["heldEffect": .string("stars")]) == nil)
}

@Test func v2HeldEffectIsKnownInManifestSchema() throws {
  var character = characterFixture()
  character.format = "meowyard.character/2"
  for i in character.poses.indices { character.poses[i].anchor = "foot" }
  character.personalityV2 = ["heldEffect": .string("hearts")]
  let decoded = try PackCodec.readCharacter(PackCodec.encode(character))
  #expect(!decoded.warnings.contains { $0.contains("heldEffect") })
  #expect(HeldEffect.resolve(decoded.value.personalityV2) == .hearts)
}

@Test func unknownHeldEffectAppearsInImportReport() throws {
  let entry = try #require(HeldEffect.qualityEntry(["heldEffect": .string("stars")]))
  #expect(entry.result == .warning)
  #expect(entry.reasons.contains { $0.contains("stars") })
  let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: dir) }
  try ReportWriter.write(
    QualityReport(format: "mycats.report/1", entries: [entry], result: .warning), to: dir)
  let html = try String(contentsOf: dir.appendingPathComponent("report.html"), encoding: .utf8)
  #expect(html.contains("personality.heldEffect") && html.contains("stars"))
  #expect(HeldEffect.qualityEntry(["heldEffect": .string("hearts")]) == nil)
}
