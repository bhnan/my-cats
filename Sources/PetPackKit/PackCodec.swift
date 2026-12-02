import Foundation

public struct PackValidationError: Error, Equatable, CustomStringConvertible {
  public let field: String
  public let reason: String
  public var description: String { "\(field): \(reason)" }
  public init(_ field: String, _ reason: String) {
    self.field = field
    self.reason = reason
  }
}
public struct PackReadResult<T> {
  public let value: T
  public let warnings: [String]
}

public enum PackCodec {
  private indirect enum Schema: Sendable {
    case scalar, object([String: Schema]), array(Schema), mapping(Schema)
  }
  private static let scalar = Schema.scalar
  private static func object(_ names: [String: Schema]) -> Schema { .object(names) }
  private static let point = object(["x": scalar, "y": scalar])
  private static let size = object(["width": scalar, "height": scalar])
  private static let range = object(["start": scalar, "end": scalar])
  private static let collision = object([
    "kind": scalar, "radius": scalar, "center": point, "points": .array(point),
  ])
  private static let segment = object(["name": scalar, "file": scalar, "frames": scalar])
  private static let framePoint = object(["frame": scalar, "point": point])
  private static let pawKeyframe = object(["frame": scalar, "point": point, "group": scalar])
  private static let transition = object(["from": scalar, "to": scalar, "crossfadeFrames": scalar])
  private static let strike = object([
    "activeRanges": .array(range), "pawPoints": .array(framePoint), "direction": scalar,
  ])
  private static let pose = object([
    "name": scalar, "purpose": scalar, "image": scalar, "foot": point, "collision": collision,
    "mirrorAxisX": scalar, "anchor": scalar, "grip": point,
  ])
  private static let clip = object([
    "id": scalar, "type": scalar, "fromPose": scalar, "toPose": scalar,
    "capabilities": .array(scalar), "segments": .array(segment), "loopRange": range,
    "transitions": .array(transition), "interruptible": scalar, "gaitSpeed": scalar,
    "strike": strike, "exitRanges": .array(range),
    "trim": object(["leadingFrames": scalar, "trailingFrames": scalar]), "playbackRate": scalar,
  ])
  private static let mask = object([
    "clip": scalar, "file": scalar, "format": scalar, "frames": scalar, "width": scalar,
    "height": scalar,
  ])
  private static let body = object([
    "length": scalar, "sittingHeight": scalar, "maxJumpHeights": scalar, "maxJumpLengths": scalar,
    "jump": object(["upSittingHeights": scalar, "forwardBodyLengths": scalar]),
  ])
  private static let characterSchema = object([
    "format": scalar, "id": scalar, "name": scalar, "tags": .array(scalar), "canvas": size,
    "poses": .array(pose), "clips": .array(clip), "masks": .array(mask), "body": body,
    "personality": .mapping(scalar), "quickActions": .array(scalar),
  ])
  private static let personalityV2Schema = object([
    "format": scalar, "comment": scalar,
    "drives": object([
      "energy": object([
        "initial": scalar, "riseSleepingPerMin": scalar, "awakeFallPerMin": scalar, "fallPerMin": .mapping(scalar),
      ]),
      "play": object([
        "initial": scalar, "risePerMin": scalar, "riseToyOrCursorVisiblePerMin": scalar,
        "fallAfter": .mapping(scalar),
      ]),
      "hunger": object(["initial": scalar, "risePerMin": scalar, "fallPerTreat": scalar]),
      "social": object(["initial": scalar, "riseAlonePerMin": scalar, "fallAfterSocial": scalar]),
      "fear": object(["initial": scalar, "decayPerSec": scalar, "heldDecayPerSec": scalar]),
    ]),
    "scriptWeights": .mapping(scalar), "startle": scalar, "holdToleranceSec": scalar,
    "liftFear": scalar, "liftPlayBoost": scalar, "foodGait": scalar, "smellRadiusBodies": scalar,
    "batTreatChance": scalar,
    "zoomies": object([
      "intervalMin": .array(scalar), "durationSec": .array(scalar), "cooldownMin": scalar,
    ]),
    "petApproachMaxSpeed": scalar, "heldEffect": scalar,
    "groom": object(["durationSec": .array(scalar), "intervalMin": .array(scalar)]),
    "sleep": object(["durationMin": .array(scalar)]),
  ])
  private static let characterV2Schema = object([
    "format": scalar, "id": scalar, "name": scalar, "tags": .array(scalar), "canvas": size,
    "poses": .array(pose), "clips": .array(clip), "masks": .array(mask), "body": body,
    "personality": personalityV2Schema, "quickActions": .array(scalar),
    "fallbacks": .array(
      object(["capability": scalar, "fromPose": scalar, "clip": scalar, "crossfadeFrames": scalar])),
  ])
  private static let placement = object([
    "character": scalar, "foot": point, "pose": scalar, "facing": scalar,
  ])
  private static let scale = object(["character": scalar, "pairToSingle": scalar])
  private static let pairClip = object([
    "id": scalar, "capabilities": .array(scalar), "segments": .array(segment),
    "first": .array(placement), "last": .array(placement), "entryCrossfadeFrames": scalar,
    "exitCrossfadeFrames": scalar, "loopRange": range, "loopSeamCrossfadeFrames": scalar,
    "scales": .array(scale), "scaleGroup": scalar,
  ])
  private static let sourcePose = object(["name": scalar, "purpose": scalar, "image": scalar])
  private static let sourceClip = object([
    "id": scalar, "file": scalar, "type": scalar, "fromPose": scalar, "toPose": scalar,
    "capabilities": .array(scalar), "gaitSpeed": scalar, "strikeDirection": scalar,
    "inPlaceJump": scalar,
  ])
  private static let sourceSchema = object([
    "format": scalar, "id": scalar, "name": scalar, "tags": .array(scalar),
    "poses": .array(sourcePose), "clips": .array(sourceClip), "personality": .mapping(scalar),
  ])
  private static let pairSchema = object([
    "format": scalar, "id": scalar, "characters": .array(scalar), "canvas": size,
    "hubs": .mapping(scalar), "clips": .array(pairClip), "masks": .array(mask),
  ])
  private static let physics = object([
    "density": scalar, "restitution": scalar, "friction": scalar, "linearDamping": scalar,
    "angularDamping": scalar, "rollingResistance": scalar,
  ])
  private static let toySchema = object([
    "format": scalar, "id": scalar, "type": scalar, "image": scalar, "canvas": size,
    "collision": collision, "bodyType": scalar, "anchors": .mapping(point), "physics": physics,
    "displaySizeBodies": scalar,
  ])
  private static let fit = object(["scale": scalar, "translateX": scalar, "translateY": scalar])
  private static let clipOverride = object([
    "firstFit": fit, "lastFit": fit, "loopRange": range, "pawPoints": .array(pawKeyframe),
    "knownIssues": .array(scalar),
    "trim": object(["leadingFrames": scalar, "trailingFrames": scalar]),
    "playbackRate": scalar,
  ])
  private static let pairOverrideScale = object(["character": scalar, "relativeHeight": scalar])
  private static let pairOverride = object([
    "first": .array(placement), "last": .array(placement), "firstScales": .array(pairOverrideScale),
    "lastScales": .array(pairOverrideScale),
  ])
  private static let overrideSchema = object([
    "format": scalar, "clips": .mapping(clipOverride), "gaitSpeeds": .mapping(scalar),
    "pairClips": .mapping(pairOverride), "grips": .mapping(point),
  ])
  private static let specks = object([
    "distanceOnly": scalar, "belowOnly": scalar, "both": scalar, "removedPixels": scalar,
  ])
  private static let pairQuality = object([
    "firstConfidence": scalar, "lastConfidence": scalar, "firstSizeDifference": scalar,
    "lastSizeDifference": scalar, "firstRelativeToHub": .mapping(scalar),
    "lastRelativeToHub": .mapping(scalar), "exitFootDeltas": .mapping(point),
    "dToSAreaScale": scalar,
  ])
  private static let loopCandidate = object([
    "range": range, "iou": scalar, "meanRGBDifference": scalar, "selected": scalar,
  ])
  private static let reportEntry = object([
    "clip": scalar, "firstFit": fit, "lastFit": fit, "firstIoU": scalar, "lastIoU": scalar,
    "loopIoU": scalar, "specks": specks, "pair": pairQuality, "sourceFrameRate": scalar,
    "movingRange": range, "stableRange": range, "loopRange": range,
    "shortLoopCandidate": loopCandidate, "longLoopCandidate": loopCandidate,
    "edgeFrames": .array(scalar), "result": scalar, "reasons": .array(scalar),
    "knownIssues": .array(scalar), "firstPoseThumbnail": scalar, "firstThumbnail": scalar,
    "lastThumbnail": scalar, "lastPoseThumbnail": scalar, "pawThumbnail": scalar,
    "trim": object(["leadingFrames": scalar, "trailingFrames": scalar]),
    "playbackRate": scalar, "colorFallback": scalar,
    "appendixFirstIoU": scalar, "appendixLastIoU": scalar,
  ])
  private static let reportSchema = object([
    "format": scalar, "entries": .array(reportEntry), "result": scalar,
  ])

  private static func warnings(_ value: Any, schema: Schema, path: String = "") -> [String] {
    switch schema {
    case .scalar: return []
    case .array(let item):
      guard let items = value as? [Any] else { return [] }
      return items.enumerated().flatMap {
        warnings($0.element, schema: item, path: "\(path)[\($0.offset)]")
      }
    case .mapping(let item):
      guard let items = value as? [String: Any] else { return [] }
      return items.keys.sorted().flatMap {
        warnings(items[$0]!, schema: item, path: path.isEmpty ? $0 : "\(path).\($0)")
      }
    case .object(let keys):
      guard let items = value as? [String: Any] else { return [] }
      return items.keys.sorted().flatMap { name -> [String] in
        let child = path.isEmpty ? name : "\(path).\(name)"
        guard let schema = keys[name] else { return ["\(child): unknown field ignored"] }
        return warnings(items[name]!, schema: schema, path: child)
      }
    }
  }
  private static func path(_ keys: [CodingKey]) -> String {
    var value = ""
    for key in keys {
      if let i = key.intValue {
        value += "[\(i)]"
      } else {
        value += (value.isEmpty ? "" : ".") + key.stringValue
      }
    }
    return value.isEmpty ? "$" : value
  }
  private static func decode<T: Decodable>(_ type: T.Type, data: Data, schema: Schema) throws
    -> PackReadResult<T>
  {
    let raw: Any
    do { raw = try JSONSerialization.jsonObject(with: data) } catch {
      throw PackValidationError("$", "invalid JSON: \(error.localizedDescription)")
    }
    do {
      return PackReadResult(
        value: try JSONDecoder().decode(type, from: data), warnings: warnings(raw, schema: schema))
    } catch let DecodingError.keyNotFound(key, context) {
      throw PackValidationError(path(context.codingPath + [key]), "required field missing")
    } catch let DecodingError.valueNotFound(_, context) {
      throw PackValidationError(path(context.codingPath), "required value is null")
    } catch let DecodingError.typeMismatch(_, context) {
      throw PackValidationError(path(context.codingPath), "wrong type: \(context.debugDescription)")
    } catch let DecodingError.dataCorrupted(context) {
      throw PackValidationError(
        path(context.codingPath), "invalid value: \(context.debugDescription)")
    }
  }
  public static func encode<T: Encodable>(_ value: T) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    return try encoder.encode(value)
  }
  private static func preflightVersion(_ data: Data, _ expected: String) throws {
    guard let raw = try? JSONSerialization.jsonObject(with: data),
      let object = raw as? [String: Any], let value = object["format"]
    else { return }
    guard let version = value as? String else {
      throw PackValidationError("format", "wrong type: expected string")
    }
    try checkVersion(version, expected)
  }
  private static func checkVersion(_ actual: String, _ expected: String) throws {
    guard actual == expected else {
      throw PackValidationError("format", "unsupported version \(actual); expected \(expected)")
    }
  }
  private static func checkIdentifier(_ value: String, _ field: String) throws {
    guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw PackValidationError(field, "must not be empty")
    }
  }
  private static func checkID(_ value: String, _ field: String) throws {
    try checkIdentifier(value, field)
    guard value != ".", value != "..", !value.contains("/"), !value.contains("\\"),
      !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    else { throw PackValidationError(field, "must be a single safe path component") }
  }
  private static func checkPath(_ value: String, _ field: String) throws {
    try checkIdentifier(value, field)
    guard !value.hasPrefix("/"),
      !value.split(separator: "/", omittingEmptySubsequences: false).contains(".."),
      !value.contains("\\")
    else {
      throw PackValidationError(field, "must be a relative path inside the package")
    }
  }
  private static func checkSize(_ size: PackSize, _ field: String) throws {
    guard size.width > 0 else { throw PackValidationError("\(field).width", "must be positive") }
    guard size.height > 0 else { throw PackValidationError("\(field).height", "must be positive") }
  }
  private static func checkSegments(_ segments: [PackSegment], _ field: String) throws {
    guard !segments.isEmpty else {
      throw PackValidationError(field, "must contain at least one segment")
    }
    for (i, segment) in segments.enumerated() {
      try checkIdentifier(segment.name, "\(field)[\(i)].name")
      try checkPath(segment.file, "\(field)[\(i)].file")
      guard segment.frames > 0 else {
        throw PackValidationError("\(field)[\(i)].frames", "must be positive")
      }
    }
  }
  private static func checkRange(_ range: PackFrameRange, _ field: String) throws {
    guard range.start >= 0, range.end > range.start else {
      throw PackValidationError(field, "expected 0 <= start < end")
    }
  }
  private static func checkCollision(_ shape: PackCollision, _ field: String) throws {
    switch shape.kind {
    case .circle:
      guard let radius = shape.radius, radius > 0 else {
        throw PackValidationError("\(field).radius", "circle requires a positive radius")
      }
      guard shape.center != nil else {
        throw PackValidationError("\(field).center", "circle requires a center")
      }
    case .polygon:
      guard let points = shape.points, points.count >= 3 else {
        throw PackValidationError("\(field).points", "polygon requires at least three vertices")
      }
      var sign = 0
      for i in points.indices {
        let a = points[i]
        let b = points[(i + 1) % points.count]
        let c = points[(i + 2) % points.count]
        let cross = (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x)
        if abs(cross) < 1e-9 { continue }
        let current = cross > 0 ? 1 : -1
        if sign != 0 && sign != current {
          throw PackValidationError("\(field).points", "polygon must be convex")
        }
        sign = current
      }
      guard sign != 0 else { throw PackValidationError("\(field).points", "polygon has zero area") }
    }
  }
  public static func readCharacterSource(_ data: Data) throws -> PackReadResult<CharacterSource> {
    try preflightVersion(data, "mycats.character-source/1")
    let result = try decode(CharacterSource.self, data: data, schema: sourceSchema)
    let source = result.value
    try checkVersion(source.format, "mycats.character-source/1")
    try checkID(source.id, "id")
    try checkIdentifier(source.name, "name")
    for (key, value) in source.personality ?? [:] {
      guard !key.isEmpty, value.isFinite, value >= 0 else {
        throw PackValidationError("personality.\(key)", "must be a finite nonnegative multiplier")
      }
    }
    var poses = Set<String>()
    for (i, pose) in source.poses.enumerated() {
      try checkID(pose.name, "poses[\(i)].name")
      try checkPath(pose.image, "poses[\(i)].image")
      guard poses.insert(pose.name).inserted else {
        throw PackValidationError("poses[\(i)].name", "duplicate pose")
      }
    }
    var ids = Set<String>()
    for (i, clip) in source.clips.enumerated() {
      let field = "clips[\(i)]"
      try checkID(clip.id, "\(field).id")
      try checkPath(clip.file, "\(field).file")
      guard ["mp4", "mov"].contains(URL(fileURLWithPath: clip.file).pathExtension.lowercased())
      else { throw PackValidationError("\(field).file", "expected MP4 or MOV") }
      guard ids.insert(clip.id).inserted else {
        throw PackValidationError("\(field).id", "duplicate clip")
      }
      guard poses.contains(clip.fromPose) else {
        throw PackValidationError("\(field).fromPose", "unknown pose")
      }
      guard poses.contains(clip.toPose) else {
        throw PackValidationError("\(field).toPose", "unknown pose")
      }
      guard !clip.capabilities.isEmpty else {
        throw PackValidationError("\(field).capabilities", "must not be empty")
      }
      if let speed = clip.gaitSpeed, speed <= 0 {
        throw PackValidationError("\(field).gaitSpeed", "must be positive")
      }
      if clip.type == .gait && clip.gaitSpeed == nil && !clip.capabilities.contains("move.walk")
        && !clip.capabilities.contains("move.run")
      {
        throw PackValidationError("\(field).gaitSpeed", "custom gait requires a speed")
      }
      if clip.type == .strike && (clip.strikeDirection?.isEmpty ?? true) {
        throw PackValidationError("\(field).strikeDirection", "strike requires a direction")
      }
    }
    guard source.clips.contains(where: { $0.type == .loop && $0.capabilities.contains("idle") })
    else { throw PackValidationError("clips", "missing required idle loop") }
    guard
      source.clips.contains(where: { $0.type == .gait && $0.capabilities.contains("move.walk") })
    else { throw PackValidationError("clips", "missing required move.walk gait") }
    let used = Set(source.clips.flatMap { [$0.fromPose, $0.toPose] })
    for start in used.sorted() {
      var seen: Set<String> = [start]
      var pending = [start]
      while let current = pending.popLast() {
        for clip in source.clips where clip.fromPose == current && !seen.contains(clip.toPose) {
          seen.insert(clip.toPose)
          pending.append(clip.toPose)
        }
      }
      guard seen == used else {
        throw PackValidationError("poses.\(start)", "cannot reach all used poses")
      }
    }
    return result
  }
  public static func readCharacter(_ data: Data) throws -> PackReadResult<CharacterPackage> {
    let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    let version = raw?["format"] as? String
    if let version, version != "mycats.character/1" && version != "meowyard.character/2" {
      throw PackValidationError(
        "format",
        "unsupported version \(version); expected mycats.character/1 or meowyard.character/2")
    }
    let r = try decode(
      CharacterPackage.self, data: data,
      schema: version == "meowyard.character/2" ? characterV2Schema : characterSchema)
    let p = r.value
    guard p.format == "mycats.character/1" || p.format == "meowyard.character/2" else {
      throw PackValidationError("format", "unsupported version \(p.format)")
    }
    try checkID(p.id, "id")
    try checkIdentifier(p.name, "name")
    try checkSize(p.canvas, "canvas")
    guard p.body.length > 0 else { throw PackValidationError("body.length", "must be positive") }
    guard p.body.sittingHeight > 0 else {
      throw PackValidationError("body.sittingHeight", "must be positive")
    }
    if let personality = p.personalityV2, let weights = personality["scriptWeights"] {
      guard case .object(let values) = weights else {
        throw PackValidationError("personality.scriptWeights", "expected an object")
      }
      for (key, value) in values {
        guard case .number(let n) = value, n.isFinite && n >= 0 else {
          throw PackValidationError(
            "personality.scriptWeights.\(key)", "expected a finite nonnegative number")
        }
      }
    }
    if let personality = p.personalityV2 {
      for (section, keys) in [("groom", ["durationSec", "intervalMin"]), ("sleep", ["durationMin"])] {
        guard let entry = personality[section] else { continue }
        guard case .object(let object) = entry else {
          throw PackValidationError("personality.\(section)", "expected an object")
        }
        for key in keys {
          guard let raw = object[key] else { continue }
          guard case .array(let values) = raw, values.count == 2,
            case .number(let low) = values[0], case .number(let high) = values[1],
            low.isFinite, high.isFinite, low > 0, low <= high
          else { throw PackValidationError("personality.\(section).\(key)", "expected two positive finite ordered values") }
        }
      }
    }
    if let jump = p.body.jump {
      guard jump.upSittingHeights.isFinite, jump.upSittingHeights > 0 else {
        throw PackValidationError("body.jump.upSittingHeights", "must be positive")
      }
      guard jump.forwardBodyLengths.isFinite, jump.forwardBodyLengths > 0 else {
        throw PackValidationError("body.jump.forwardBodyLengths", "must be positive")
      }
    }
    var poses = Set<String>()
    for (i, pose) in p.poses.enumerated() {
      try checkID(pose.name, "poses[\(i)].name")
      try checkPath(pose.image, "poses[\(i)].image")
      guard poses.insert(pose.name).inserted else {
        throw PackValidationError("poses[\(i)].name", "duplicate pose")
      }
      guard pose.collision.kind == .polygon else {
        throw PackValidationError("poses[\(i)].collision.kind", "expected polygon")
      }
      try checkCollision(pose.collision, "poses[\(i)].collision")
      if p.format == "meowyard.character/2" && pose.anchor == nil {
        throw PackValidationError("poses[\(i)].anchor", "required field missing")
      }
      if let anchor = pose.anchor, anchor != "foot" && anchor != "grip" {
        throw PackValidationError("poses[\(i)].anchor", "expected foot or grip")
      }
      if pose.anchor == "grip", pose.grip == nil {
        throw PackValidationError("poses[\(i)].grip", "grip anchor requires point")
      }
      if let axis = pose.mirrorAxisX, !axis.isFinite || axis < 0 || axis > Double(p.canvas.width) {
        throw PackValidationError("poses[\(i)].mirrorAxisX", "must be inside the canvas")
      }
    }
    var ids = Set<String>()
    for (i, clip) in p.clips.enumerated() {
      let field = "clips[\(i)]"
      try checkID(clip.id, "\(field).id")
      guard ids.insert(clip.id).inserted else {
        throw PackValidationError("\(field).id", "duplicate clip")
      }
      guard poses.contains(clip.fromPose) else {
        throw PackValidationError("\(field).fromPose", "unknown pose")
      }
      guard poses.contains(clip.toPose) else {
        throw PackValidationError("\(field).toPose", "unknown pose")
      }
      try checkSegments(clip.segments, "\(field).segments")
      if let trim = clip.trim, trim.leadingFrames < 0 || trim.trailingFrames < 0 {
        throw PackValidationError("\(field).trim", "frame counts must be nonnegative")
      }
      if let rate = clip.playbackRate, !rate.isFinite || rate < 1 || rate > 2 {
        throw PackValidationError("\(field).playbackRate", "must be in 1...2")
      }
      guard !clip.capabilities.isEmpty else {
        throw PackValidationError("\(field).capabilities", "must not be empty")
      }
      if let range = clip.loopRange { try checkRange(range, "\(field).loopRange") }
      if let ranges = clip.exitRanges {
        guard clip.type == .loop, let loop = clip.segments.first(where: { $0.name == "loop" })
        else {
          throw PackValidationError("\(field).exitRanges", "only loop clips support exit ranges")
        }
        var previousEnd = 0
        for (j, range) in ranges.enumerated() {
          let path = "\(field).exitRanges[\(j)]"
          try checkRange(range, path)
          guard range.end <= loop.frames, range.start >= previousEnd else {
            throw PackValidationError(
              path, "must be sorted, nonoverlapping and inside loop segment")
          }
          previousEnd = range.end
        }
      }
      if clip.type == .gait && (clip.gaitSpeed == nil || clip.gaitSpeed! <= 0) {
        throw PackValidationError(
          "\(field).gaitSpeed", "gait requires positive body-lengths/second")
      }
      if clip.type == .strike && clip.strike == nil {
        throw PackValidationError("\(field).strike", "strike details required")
      }
      if let strike = clip.strike {
        guard !strike.activeRanges.isEmpty else {
          throw PackValidationError(
            "\(field).strike.activeRanges", "must contain at least one active range")
        }
        for (j, range) in strike.activeRanges.enumerated() {
          try checkRange(range, "\(field).strike.activeRanges[\(j)]")
        }
      }
      for (j, t) in clip.transitions.enumerated() where t.crossfadeFrames < 0 {
        throw PackValidationError(
          "\(field).transitions[\(j)].crossfadeFrames", "must not be negative")
      }
    }
    guard p.clips.contains(where: { $0.type == .loop && $0.capabilities.contains("idle") }) else {
      throw PackValidationError("clips", "missing required idle loop")
    }
    guard p.clips.contains(where: { $0.type == .gait && $0.capabilities.contains("move.walk") })
    else { throw PackValidationError("clips", "missing required move.walk gait") }
    for (index, fallback) in (p.fallbacks ?? []).enumerated() {
      guard poses.contains(fallback.fromPose),
        p.clips.contains(where: {
          $0.id == fallback.clip && $0.capabilities.contains(fallback.capability)
        }),
        fallback.crossfadeFrames == 6
      else {
        throw PackValidationError(
          "fallbacks[\(index)]", "unknown pose/clip or invalid six-frame crossfade")
      }
    }
    let used = Set(p.clips.flatMap { [$0.fromPose, $0.toPose] })
    for start in used.sorted() {
      var seen: Set<String> = [start]
      var pending = [start]
      while let current = pending.popLast() {
        for clip in p.clips where clip.fromPose == current && !seen.contains(clip.toPose) {
          seen.insert(clip.toPose)
          pending.append(clip.toPose)
        }
      }
      guard seen == used else {
        throw PackValidationError("poses.\(start)", "cannot reach all used poses")
      }
    }
    var masked = Set<String>()
    for (i, mask) in p.masks.enumerated() {
      let field = "masks[\(i)]"
      guard ids.contains(mask.clip) else {
        throw PackValidationError("\(field).clip", "unknown clip")
      }
      try checkPath(mask.file, "\(field).file")
      guard masked.insert(mask.clip).inserted else {
        throw PackValidationError("\(field).clip", "duplicate mask")
      }
      if let clip = p.clips.first(where: { $0.id == mask.clip }),
        mask.frames != clip.segments.reduce(0, { $0 + $1.frames })
      {
        throw PackValidationError("\(field).frames", "does not match segment frames")
      }
      guard mask.format == "mycats.mask/1" else {
        throw PackValidationError("\(field).format", "unsupported mask format")
      }
      guard mask.width == 64, mask.height == 64 else {
        throw PackValidationError(field, "mask dimensions must be 64x64")
      }
      guard mask.frames > 0 else {
        throw PackValidationError("\(field).frames", "must be positive")
      }
    }
    guard masked == ids else {
      throw PackValidationError("masks", "every clip requires exactly one mask file")
    }
    return r
  }
  public static func readPair(_ data: Data) throws -> PackReadResult<PairPackage> {
    try preflightVersion(data, "mycats.pair/1")
    let r = try decode(PairPackage.self, data: data, schema: pairSchema)
    let p = r.value
    try checkVersion(p.format, "mycats.pair/1")
    try checkID(p.id, "id")
    try checkSize(p.canvas, "canvas")
    guard p.characters.count == 2, Set(p.characters).count == 2,
      p.characters.allSatisfy({ !$0.isEmpty })
    else { throw PackValidationError("characters", "expected two distinct ids") }
    for (name, file) in p.hubs { try checkPath(file, "hubs.\(name)") }
    for (i, c) in p.clips.enumerated() {
      let field = "clips[\(i)]"
      try checkID(c.id, "\(field).id")
      try checkIdentifier(c.scaleGroup, "\(field).scaleGroup")
      try checkSegments(c.segments, "\(field).segments")
      for (name, placements) in [("first", c.first), ("last", c.last)] {
        if let placements,
          placements.count != 2 || Set(placements.map(\.character)) != Set(p.characters)
        {
          throw PackValidationError("\(field).\(name)", "must identify both characters")
        }
      }
      guard c.scales.count == 2, Set(c.scales.map(\.character)) == Set(p.characters),
        c.scales.allSatisfy({ $0.pairToSingle > 0 })
      else {
        throw PackValidationError(
          "\(field).scales", "must provide positive scales for both characters")
      }
      if c.first != nil && c.entryCrossfadeFrames == nil {
        throw PackValidationError("\(field).entryCrossfadeFrames", "required for entry")
      }
      if c.last != nil && c.exitCrossfadeFrames == nil {
        throw PackValidationError("\(field).exitCrossfadeFrames", "required for exit")
      }
      for (name, value) in [
        ("entryCrossfadeFrames", c.entryCrossfadeFrames),
        ("exitCrossfadeFrames", c.exitCrossfadeFrames),
        ("loopSeamCrossfadeFrames", c.loopSeamCrossfadeFrames),
      ] {
        if let value, value < 0 {
          throw PackValidationError("\(field).\(name)", "must not be negative")
        }
      }
      if let loop = c.loopRange {
        try checkRange(loop, "\(field).loopRange")
        guard c.loopSeamCrossfadeFrames != nil else {
          throw PackValidationError("\(field).loopSeamCrossfadeFrames", "required for loop")
        }
      }
    }
    let clipIDs = Set(p.clips.map(\.id))
    guard p.masks.count == p.clips.count, Set(p.masks.map(\.clip)) == clipIDs else {
      throw PackValidationError("masks", "every pair clip requires exactly one mask")
    }
    for (i, mask) in p.masks.enumerated() {
      try checkPath(mask.file, "masks[\(i)].file")
      guard mask.format == "mycats.mask/1", mask.width == 64, mask.height == 64, mask.frames > 0
      else { throw PackValidationError("masks[\(i)]", "invalid mask format or dimensions") }
      if let clip = p.clips.first(where: { $0.id == mask.clip }),
        mask.frames != clip.segments.reduce(0, { $0 + $1.frames })
      {
        throw PackValidationError("masks[\(i)].frames", "does not match segment frames")
      }
    }
    return r
  }
  public static func readToy(_ data: Data) throws -> PackReadResult<ToyPackage> {
    try preflightVersion(data, "mycats.toy/1")
    let r = try decode(ToyPackage.self, data: data, schema: toySchema)
    let p = r.value
    try checkVersion(p.format, "mycats.toy/1")
    try checkID(p.id, "id")
    try checkPath(p.image, "image")
    try checkSize(p.canvas, "canvas")
    if [.ball, .lure].contains(p.type) && p.collision == nil {
      throw PackValidationError("collision", "ball and lure require collision shape")
    }
    if let c = p.collision {
      try checkCollision(c, "collision")
      if p.type == .ball && c.kind != .circle {
        throw PackValidationError("collision.kind", "ball requires circle")
      }
      if p.type == .lure && c.kind != .polygon {
        throw PackValidationError("collision.kind", "lure requires polygon")
      }
    }
    if p.type == .food {
      guard let size = p.displaySizeBodies, size.isFinite, size > 0 else {
        throw PackValidationError("displaySizeBodies", "food requires positive display size")
      }
      guard p.bodyType == nil, p.collision == nil, p.physics == nil, p.anchors == nil else {
        throw PackValidationError(
          "food", "food must not have bodyType, collision, physics or anchors")
      }
    } else if p.type == .stick {
      guard p.bodyType == .kinematic else {
        throw PackValidationError("bodyType", "stick must be kinematic")
      }
      guard p.physics == nil else {
        throw PackValidationError("physics", "stick must not have dynamic physics")
      }
      guard let anchors = p.anchors, anchors["handle"] != nil, anchors["tip"] != nil else {
        throw PackValidationError("anchors", "stick requires handle and tip")
      }
    } else {
      guard p.bodyType == .dynamic else {
        throw PackValidationError("bodyType", "ball and lure must be dynamic")
      }
      guard let physics = p.physics else {
        throw PackValidationError("physics", "ball and lure require dynamic physics")
      }
      guard physics.density > 0 else {
        throw PackValidationError("physics.density", "must be positive")
      }
      for (name, value) in [
        ("restitution", physics.restitution), ("friction", physics.friction),
        ("linearDamping", physics.linearDamping), ("angularDamping", physics.angularDamping),
      ] where value < 0 { throw PackValidationError("physics.\(name)", "must not be negative") }
      if p.type == .ball {
        guard p.anchors == nil || p.anchors!.isEmpty else {
          throw PackValidationError("anchors", "ball has no anchor")
        }
        guard let resistance = physics.rollingResistance, resistance >= 0 else {
          throw PackValidationError(
            "physics.rollingResistance", "ball requires a nonnegative rolling resistance")
        }
      } else {
        guard p.anchors?["attachment"] != nil else {
          throw PackValidationError("anchors.attachment", "lure requires an attachment point")
        }
      }
    }
    return r
  }
  public static func readOverrides(_ data: Data) throws -> PackReadResult<PackageOverrides> {
    try preflightVersion(data, "mycats.overrides/1")
    let r = try decode(PackageOverrides.self, data: data, schema: overrideSchema)
    try checkVersion(r.value.format, "mycats.overrides/1")
    for (name, c) in r.value.clips {
      if let trim = c.trim, trim.leadingFrames < 0 || trim.trailingFrames < 0 {
        throw PackValidationError("clips.\(name).trim", "frame counts must be nonnegative")
      }
      if let rate = c.playbackRate, !rate.isFinite || rate < 1 || rate > 2 {
        throw PackValidationError("clips.\(name).playbackRate", "must be in 1...2")
      }
      if let range = c.loopRange { try checkRange(range, "clips.\(name).loopRange") }
      for (field, fit) in [("firstFit", c.firstFit), ("lastFit", c.lastFit)] {
        if let fit {
          if fit.scale <= 0 {
            throw PackValidationError("clips.\(name).\(field).scale", "must be positive")
          }
          if !(-1...1).contains(fit.translateX) {
            throw PackValidationError("clips.\(name).\(field).translateX", "must be in [-1,1]")
          }
          if !(-1...1).contains(fit.translateY) {
            throw PackValidationError("clips.\(name).\(field).translateY", "must be in [-1,1]")
          }
        }
      }
      if let points = c.pawPoints {
        for (i, item) in points.enumerated()
        where item.frame < 0 || !(0...1).contains(item.point.x) || !(0...1).contains(item.point.y) {
          throw PackValidationError(
            "clips.\(name).pawPoints[\(i)]",
            "expected nonnegative source frame and normalized [0,1] point")
        }
      }
    }
    for (name, point) in r.value.grips ?? [:] {
      guard point.x.isFinite, point.y.isFinite, point.x >= 0, point.y >= 0,
        point.x < 640, point.y < 640
      else {
        throw PackValidationError("grips.\(name)", "expected point inside 640x640 canvas")
      }
    }
    for (name, entry) in r.value.pairClips ?? [:] {
      for (field, placements) in [("first", entry.first), ("last", entry.last)] {
        if let placements {
          for (i, p) in placements.enumerated()
          where !(0...1).contains(p.foot.x) || !(0...1).contains(p.foot.y) {
            throw PackValidationError(
              "pairClips.\(name).\(field)[\(i)].foot", "expected normalized [0,1] point")
          }
        }
      }
      for (field, scales) in [("firstScales", entry.firstScales), ("lastScales", entry.lastScales)]
      {
        if let scales {
          for (i, scale) in scales.enumerated() where scale.relativeHeight <= 0 {
            throw PackValidationError(
              "pairClips.\(name).\(field)[\(i)].relativeHeight", "must be positive")
          }
        }
      }
    }
    for (name, speed) in r.value.gaitSpeeds where speed <= 0 {
      throw PackValidationError("gaitSpeeds.\(name)", "must be positive")
    }
    return r
  }
  public static func readReport(_ data: Data) throws -> PackReadResult<QualityReport> {
    try preflightVersion(data, "mycats.report/1")
    let r = try decode(QualityReport.self, data: data, schema: reportSchema)
    try checkVersion(r.value.format, "mycats.report/1")
    return r
  }
}
