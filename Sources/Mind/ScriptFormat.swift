import Core
import Foundation

public struct ScriptCast: Codable, Equatable, Sendable {
  public var needs: [String] = []
  public var tags: [String] = []
  public var pairWith: String?
  public init(needs: [String] = [], tags: [String] = [], pairWith: String? = nil) {
    self.needs = needs
    self.tags = tags
    self.pairWith = pairWith
  }
  enum CodingKeys: String, CodingKey { case needs, tags, pairWith }
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    needs = try c.decodeIfPresent([String].self, forKey: .needs) ?? []
    tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
    pairWith = try c.decodeIfPresent(String.self, forKey: .pairWith)
  }
}
public struct ScriptDriveCondition: Codable, Equatable, Sendable {
  public enum Comparison: String, Codable, Sendable { case lt, lte, eq, gte, gt }
  public var op: Comparison
  public var value: Double
  public init(op: Comparison, value: Double) {
    self.op = op
    self.value = value
  }
  public func matches(_ actual: Double) -> Bool {
    switch op {
    case .lt: return actual < value
    case .lte: return actual <= value
    case .eq: return actual == value
    case .gte: return actual >= value
    case .gt: return actual > value
    }
  }
}
private struct ConditionKey: CodingKey {
  var stringValue: String
  var intValue: Int? { nil }
  init?(stringValue: String) { self.stringValue = stringValue }
  init?(intValue: Int) { return nil }
  init(_ string: String) { stringValue = string }
}
public struct ScriptConditions: Codable, Equatable, Sendable {
  public var all: [String] = []
  public var maxDistanceBodies: Double?
  /// Per-cast-slot required states, in addition to `all`.
  public var actors: [String: [String]]?
  /// Per-slot states that must not be present.
  public var notActors: [String: [String]]?
  /// Optional pair capability whose authored entrance must already be occupied.
  public var pairEntry: String?
  public var state: String?
  public var trigger: String?
  public var drives: [String: ScriptDriveCondition] = [:]
  public init(
    all: [String] = [], maxDistanceBodies: Double? = nil, actors: [String: [String]]? = nil,
    notActors: [String: [String]]? = nil, pairEntry: String? = nil,
    state: String? = nil, trigger: String? = nil, drives: [String: ScriptDriveCondition] = [:]
  ) {
    self.all = all
    self.maxDistanceBodies = maxDistanceBodies
    self.actors = actors
    self.notActors = notActors
    self.pairEntry = pairEntry
    self.state = state
    self.trigger = trigger
    self.drives = drives
  }
  enum CodingKeys: String, CodingKey {
    case all, maxDistanceBodies, actors, notActors, pairEntry, state, trigger
  }
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    all = try c.decodeIfPresent([String].self, forKey: .all) ?? []
    maxDistanceBodies = try c.decodeIfPresent(Double.self, forKey: .maxDistanceBodies)
    actors = try c.decodeIfPresent([String: [String]].self, forKey: .actors)
    notActors = try c.decodeIfPresent([String: [String]].self, forKey: .notActors)
    pairEntry = try c.decodeIfPresent(String.self, forKey: .pairEntry)
    state = try c.decodeIfPresent(String.self, forKey: .state)
    trigger = try c.decodeIfPresent(String.self, forKey: .trigger)
    let dynamic = try decoder.container(keyedBy: ConditionKey.self)
    drives = [:]
    for key in dynamic.allKeys where key.stringValue.hasPrefix("drive.") {
      drives[String(key.stringValue.dropFirst(6))] = try dynamic.decode(
        ScriptDriveCondition.self, forKey: key)
    }
  }
  public func matches(actor: MindActor, trigger actualTrigger: String? = nil) -> Bool {
    if let trigger, trigger != actualTrigger { return false }
    if let state {
      let expected = state == "sleeping" ? "sleep" : state
      if !actor.states.contains(expected) { return false }
    }
    return drives.allSatisfy { name, condition in
      actor.needs?.value(named: name).map(condition.matches) ?? false
    }
  }
  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(all, forKey: .all)
    try c.encodeIfPresent(maxDistanceBodies, forKey: .maxDistanceBodies)
    try c.encodeIfPresent(actors, forKey: .actors)
    try c.encodeIfPresent(notActors, forKey: .notActors)
    try c.encodeIfPresent(pairEntry, forKey: .pairEntry)
    try c.encodeIfPresent(state, forKey: .state)
    try c.encodeIfPresent(trigger, forKey: .trigger)
    var dynamic = encoder.container(keyedBy: ConditionKey.self)
    for (name, value) in drives { try dynamic.encode(value, forKey: ConditionKey("drive." + name)) }
  }
}
public struct ScriptScore: Codable, Equatable, Sendable {
  public var weight: Double
  public var cooldownMin: Double = 0
  public var novelty: Double = 1
  public var distance: Double = 1
  public init(weight: Double, cooldownMin: Double = 0, novelty: Double = 1, distance: Double = 1) {
    self.weight = weight
    self.cooldownMin = cooldownMin
    self.novelty = novelty
    self.distance = distance
  }
  enum CodingKeys: String, CodingKey { case weight, cooldownMin, novelty, distance }
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    weight = try c.decode(Double.self, forKey: .weight)
    cooldownMin = try c.decodeIfPresent(Double.self, forKey: .cooldownMin) ?? 0
    novelty = try c.decodeIfPresent(Double.self, forKey: .novelty) ?? 1
    distance = try c.decodeIfPresent(Double.self, forKey: .distance) ?? 1
  }
}
public struct ScriptStep: Codable, Equatable, Sendable {
  public enum Kind: String, Codable, CaseIterable, Sendable {
    case goto, pose, face, play, wait, sync, parallel, `repeat`, effect, joint, chase, strike
    case attend, consume, route, flee
  }
  public var kind: Kind
  public var value: String?
  public var point: WorldPoint?
  public var actors: [String]?
  public var actor: String?
  public var until: String?
  public var steps: [ScriptStep]?
  public var timeoutSec: Double
  public var durationSec: Double?
  public var durationMin: Double?
  public var durationMax: Double?
  /// Distance between actor foot points, in mean body lengths.
  public var distanceBodies: Double?
  public var gait: String?
  public var count: Int?
  public var probability: Double
  /// A joint step can be skipped only when the matching pair package is absent.
  public var skipIfPairMissing: Bool
  public init(
    kind: Kind, value: String? = nil, point: WorldPoint? = nil, actors: [String]? = nil,
    actor: String? = nil, until: String? = nil, steps: [ScriptStep]? = nil, timeoutSec: Double = 60,
    durationSec: Double? = nil, durationMin: Double? = nil, durationMax: Double? = nil,
    distanceBodies: Double? = nil, gait: String? = nil, count: Int? = nil, probability: Double = 1,
    skipIfPairMissing: Bool = false
  ) {
    self.kind = kind
    self.value = value
    self.point = point
    self.actors = actors
    self.actor = actor
    self.until = until
    self.steps = steps
    self.timeoutSec = timeoutSec
    self.durationSec = durationSec
    self.durationMin = durationMin
    self.durationMax = durationMax
    self.distanceBodies = distanceBodies
    self.gait = gait
    self.count = count
    self.probability = probability
    self.skipIfPairMissing = skipIfPairMissing
  }
  struct Key: CodingKey, Hashable {
    var stringValue: String
    var intValue: Int?
    init?(stringValue: String) {
      self.stringValue = stringValue
      self.intValue = nil
    }
    init?(intValue: Int) {
      self.stringValue = String(intValue)
      self.intValue = intValue
    }
    init(_ s: String) {
      stringValue = s
      intValue = nil
    }
  }
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: Key.self)
    let reserved: Set<String> = [
      "actor", "actors", "timeoutSec", "durationSec", "durationMin", "durationMax",
      "distanceBodies", "gait", "count", "probability", "until", "skipIfPairMissing",
    ]
    let actions = c.allKeys.filter { !reserved.contains($0.stringValue) }
    guard actions.count == 1, let key = actions.first, let kind = Kind(rawValue: key.stringValue)
    else {
      let unknown = actions.first?.stringValue ?? "<missing>"
      throw DecodingError.dataCorrupted(
        .init(
          codingPath: decoder.codingPath + [Key(unknown)],
          debugDescription: "unknown or ambiguous step type"))
    }
    self.kind = kind
    actor = try c.decodeIfPresent(String.self, forKey: Key("actor"))
    until = try c.decodeIfPresent(String.self, forKey: Key("until"))
    actors = try c.decodeIfPresent([String].self, forKey: Key("actors"))
    timeoutSec = try c.decodeIfPresent(Double.self, forKey: Key("timeoutSec")) ?? 60
    durationSec = try c.decodeIfPresent(Double.self, forKey: Key("durationSec"))
    durationMin = try c.decodeIfPresent(Double.self, forKey: Key("durationMin"))
    durationMax = try c.decodeIfPresent(Double.self, forKey: Key("durationMax"))
    distanceBodies = try c.decodeIfPresent(Double.self, forKey: Key("distanceBodies"))
    gait = try c.decodeIfPresent(String.self, forKey: Key("gait"))
    count = try c.decodeIfPresent(Int.self, forKey: Key("count"))
    probability = try c.decodeIfPresent(Double.self, forKey: Key("probability")) ?? 1
    skipIfPairMissing = try c.decodeIfPresent(Bool.self, forKey: Key("skipIfPairMissing")) ?? false
    if kind == .parallel || kind == .repeat {
      steps = try c.decode([ScriptStep].self, forKey: key)
      value = nil
      point = nil
    } else if kind == .sync {
      actors = try c.decode([String].self, forKey: key)
      steps = nil
      value = nil
      point = nil
    } else if kind == .goto, let p = try? c.decode(WorldPoint.self, forKey: key) {
      point = p
      value = nil
      steps = nil
    } else {
      value = try c.decode(String.self, forKey: key)
      point = nil
      steps = nil
    }
  }
  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: Key.self)
    let key = Key(kind.rawValue)
    if kind == .parallel || kind == .repeat {
      try c.encode(steps ?? [], forKey: key)
    } else if kind == .sync {
      try c.encode(actors ?? [], forKey: key)
    } else if kind == .goto, let point {
      try c.encode(point, forKey: key)
    } else {
      try c.encode(value ?? "", forKey: key)
    }
    try c.encodeIfPresent(actor, forKey: Key("actor"))
    try c.encodeIfPresent(until, forKey: Key("until"))
    if kind != .sync { try c.encodeIfPresent(actors, forKey: Key("actors")) }
    try c.encode(timeoutSec, forKey: Key("timeoutSec"))
    try c.encodeIfPresent(durationSec, forKey: Key("durationSec"))
    try c.encodeIfPresent(durationMin, forKey: Key("durationMin"))
    try c.encodeIfPresent(durationMax, forKey: Key("durationMax"))
    try c.encodeIfPresent(distanceBodies, forKey: Key("distanceBodies"))
    try c.encodeIfPresent(gait, forKey: Key("gait"))
    try c.encodeIfPresent(count, forKey: Key("count"))
    try c.encode(probability, forKey: Key("probability"))
    if skipIfPairMissing { try c.encode(true, forKey: Key("skipIfPairMissing")) }
  }
}
extension ScriptStep {
  /// Expand a consume step into one probabilistic atomic sequence, preserving
  /// actor inheritance for parallel branches and both executors.
  static func expandFood(_ input: [ScriptStep]) -> [ScriptStep] {
    input.map { original in
      var step = original
      if let children = step.steps { step.steps = expandFood(children) }
      guard step.kind == .consume else { return step }
      var middle = step
      middle.actor = nil
      middle.probability = 1
      return ScriptStep(
        kind: .repeat, actor: step.actor,
        steps: [
          .init(kind: .play, value: "eat.in", count: 1), middle,
          .init(kind: .play, value: "eat.out", count: 1),
        ],
        timeoutSec: step.timeoutSec, count: 1, probability: step.probability)
    }
  }
}

public struct ScriptDefinition: Codable, Equatable, Sendable {
  public enum Kind: String, Codable, Sendable { case autonomous, reaction, social, toy, object }
  public var format: String
  public var id: String
  public var kind: Kind
  public var cast: [String: ScriptCast]
  public var when: ScriptConditions
  public var score: ScriptScore
  public var steps: [ScriptStep]
  public var onCancel: [ScriptStep]?
  public init(
    format: String = "mycats.scripts/1", id: String, kind: Kind, cast: [String: ScriptCast],
    when: ScriptConditions = ScriptConditions(), score: ScriptScore, steps: [ScriptStep],
    onCancel: [ScriptStep]? = nil
  ) {
    self.format = format
    self.id = id
    self.kind = kind
    self.cast = cast
    self.when = when
    self.score = score
    self.steps = steps
    self.onCancel = onCancel
  }
  /// Scripts that mention deferred N4/N5 functionality remain visible with
  /// a warning but must not be selected by any director.
  public var unavailableInN3: Bool {
    func deferred(_ list: [ScriptStep]) -> Bool {
      list.contains { step in
        [.consume, .route, .flee].contains(step.kind)
          || (step.kind == .goto
            && ["treat", "hideSpot", "platform", "nearby"].contains(step.value ?? ""))
          || (step.kind == .joint && kind != .social)
          || ([.chase, .strike].contains(step.kind) && kind != .toy)
          || deferred(step.steps ?? [])
      }
    }
    return deferred(steps) || deferred(onCancel ?? [])
  }
  /// N4 enables single-actor food actions; social food actions are deferred.
  public var unavailableInN4: Bool {
    func deferred(_ list: [ScriptStep]) -> Bool {
      list.contains { step in
        [.route, .flee].contains(step.kind)
          || (step.kind == .goto && ["hideSpot", "platform", "nearby"].contains(step.value ?? ""))
          || (step.kind == .joint && kind != .social)
          || ([.chase, .strike].contains(step.kind) && kind != .toy)
          || deferred(step.steps ?? [])
      }
    }
    return deferred(steps) || deferred(onCancel ?? [])
  }
  enum CodingKeys: String, CodingKey { case format, id, kind, cast, when, score, steps, onCancel }
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    format = try c.decode(String.self, forKey: .format)
    id = try c.decode(String.self, forKey: .id)
    kind = try c.decode(Kind.self, forKey: .kind)
    cast = try c.decode([String: ScriptCast].self, forKey: .cast)
    when = try c.decodeIfPresent(ScriptConditions.self, forKey: .when) ?? ScriptConditions()
    score = try c.decode(ScriptScore.self, forKey: .score)
    steps = try c.decode([ScriptStep].self, forKey: .steps)
    onCancel = try c.decodeIfPresent([ScriptStep].self, forKey: .onCancel)
  }
}
public struct ScriptIssue: Equatable, Sendable {
  public var file: String
  public var path: String
  public var message: String
  public var warning: Bool
}
public struct ScriptLibrary: Sendable {
  public var scripts: [ScriptDefinition]
  public var issues: [ScriptIssue]
  public init(scripts: [ScriptDefinition], issues: [ScriptIssue]) {
    self.scripts = scripts
    self.issues = issues
  }
  public static func load(directory: URL) throws -> ScriptLibrary {
    try load(directories: [directory])
  }
  /// Earlier directories take precedence for duplicate ids; an invalid user
  /// file does not prevent other valid scripts from loading.
  public static func load(directories: [URL]) throws -> ScriptLibrary {
    var urls: [URL] = []
    for directory in directories {
      if !FileManager.default.fileExists(atPath: directory.path) { continue }
      let files = try FileManager.default.contentsOfDirectory(
        at: directory, includingPropertiesForKeys: nil
      ).filter { $0.lastPathComponent.hasSuffix(".scripts.json") }.sorted {
        $0.lastPathComponent < $1.lastPathComponent
      }
      urls.append(contentsOf: files)
    }
    var scripts: [ScriptDefinition] = []
    var issues: [ScriptIssue] = []
    var ids: Set<String> = []
    for url in urls {
      do {
        let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
        let objects = (raw as? [Any]) ?? [raw]
        for (i, object) in objects.enumerated() {
          let prefix = raw is [Any] ? "[\(i)]" : ""
          do {
            let data = try JSONSerialization.data(
              withJSONObject: object, options: [.fragmentsAllowed])
            let script = try JSONDecoder().decode(ScriptDefinition.self, from: data)
            let problems = validate(script, file: url.lastPathComponent, prefix: prefix)
            if ids.contains(script.id) {
              issues.append(
                .init(
                  file: url.lastPathComponent, path: prefix + ".id", message: "duplicate id",
                  warning: false))
              continue
            }
            issues += problems
            if !problems.contains(where: { !$0.warning }) {
              ids.insert(script.id)
              scripts.append(script)
            }
          } catch {
            let e = describe(error)
            let path =
              e.path.hasPrefix("$") ? "$" + prefix + e.path.dropFirst() : "$" + prefix + e.path
            issues.append(
              .init(file: url.lastPathComponent, path: path, message: e.message, warning: false))
          }
        }
      } catch {
        issues.append(
          .init(
            file: url.lastPathComponent, path: "$", message: String(describing: error),
            warning: false))
      }
    }
    return ScriptLibrary(scripts: scripts, issues: issues)
  }
  private static func describe(_ error: Error) -> (path: String, message: String) {
    let context: DecodingError.Context
    var suffix = ""
    switch error {
    case DecodingError.keyNotFound(let key, let c):
      context = c
      suffix = "." + key.stringValue
    case DecodingError.typeMismatch(_, let c), DecodingError.valueNotFound(_, let c),
      DecodingError.dataCorrupted(let c):
      context = c
    default: return ("$", String(describing: error))
    }
    let path = context.codingPath.map { $0.intValue.map { "[\($0)]" } ?? "." + $0.stringValue }
      .joined()
    return ("$" + path + suffix, context.debugDescription)
  }
  private static func validate(_ s: ScriptDefinition, file: String, prefix: String) -> [ScriptIssue]
  {
    var issues: [ScriptIssue] = []
    func issue(_ path: String, _ msg: String, _ warning: Bool = false) {
      issues.append(.init(file: file, path: "$" + prefix + path, message: msg, warning: warning))
    }
    if !["mycats.scripts/1", "mycats.scripts/2"].contains(s.format) {
      issue(".format", "unsupported version")
    }
    let v2 = s.format == "mycats.scripts/2"
    if !v2 && (!s.when.drives.isEmpty || s.when.state != nil || s.when.trigger != nil) {
      issue(".when", "v2 conditions require mycats.scripts/2")
    }
    if let state = s.when.state, !["sleeping", "sitting", "held", "moving", "idle"].contains(state)
    {
      issue(".when.state", "unknown state")
    }
    if let trigger = s.when.trigger, trigger != "encounter" {
      issue(".when.trigger", "unknown trigger")
    }
    for (name, condition) in s.when.drives {
      if !["energy", "play", "hunger", "social", "fear"].contains(name) {
        issue(".when.drive." + name, "unknown drive")
      }
      if !condition.value.isFinite || !(0...1).contains(condition.value) {
        issue(".when.drive." + name + ".value", "must be between 0 and 1")
      }
    }
    if s.id.isEmpty { issue(".id", "must not be empty") }
    if s.cast.isEmpty { issue(".cast", "must contain at least one actor") }
    for (slot, cast) in s.cast {
      if let other = cast.pairWith, other == slot || s.cast[other] == nil {
        issue(".cast." + slot + ".pairWith", "must reference another cast actor")
      }
    }
    if s.score.weight <= 0 || !s.score.weight.isFinite {
      issue(".score.weight", "must be positive")
    }
    if !s.score.cooldownMin.isFinite || s.score.cooldownMin < 0 {
      issue(".score.cooldownMin", "must be finite and nonnegative")
    }
    if !s.score.novelty.isFinite || s.score.novelty <= 0 {
      issue(".score.novelty", "must be finite and positive")
    }
    if !s.score.distance.isFinite || s.score.distance <= 0 {
      issue(".score.distance", "must be finite and positive")
    }
    for (i, state) in s.when.all.enumerated()
    where !["idle", "moving", "sleep", "sitting"].contains(state) {
      issue(".when.all[\(i)]", "unknown actor state")
    }
    for (slot, states) in s.when.actors ?? [:] {
      if s.cast[slot] == nil { issue(".when.actors." + slot, "unknown cast actor") }
      for (i, state) in states.enumerated()
      where !["idle", "moving", "sleep", "sitting"].contains(state) {
        issue(".when.actors." + slot + "[\(i)]", "unknown actor state")
      }
    }
    for (slot, states) in s.when.notActors ?? [:] {
      if s.cast[slot] == nil { issue(".when.notActors." + slot, "unknown cast actor") }
      for (i, state) in states.enumerated()
      where !["idle", "moving", "sleep", "sitting"].contains(state) {
        issue(".when.notActors." + slot + "[\(i)]", "unknown actor state")
      }
    }
    if let entry = s.when.pairEntry, entry.isEmpty || !entry.hasPrefix("joint.") {
      issue(".when.pairEntry", "expected a joint capability")
    }
    if let distance = s.when.maxDistanceBodies, !distance.isFinite || distance <= 0 {
      issue(".when.maxDistanceBodies", "must be finite and positive")
    }
    if s.steps.isEmpty { issue(".steps", "must not be empty") }
    func visit(_ a: [ScriptStep], _ path: String) {
      for (i, step) in a.enumerated() {
        let p = "\(path)[\(i)]"
        if step.timeoutSec <= 0 || !step.timeoutSec.isFinite {
          issue(p + ".timeoutSec", "must be positive")
        }
        if !(0...1).contains(step.probability) {
          issue(p + ".probability", "must be between 0 and 1")
        }
        if [.attend, .consume, .route, .flee].contains(step.kind) && !v2 {
          issue(p + "." + step.kind.rawValue, "step requires mycats.scripts/2")
        }
        if step.kind == .consume {
          if step.value != "treat" { issue(p + ".consume", "expected treat") }
          if let duration = step.durationSec, !duration.isFinite || duration <= 0 {
            issue(p + ".durationSec", "must be positive")
          }
        }
        if [.route, .flee].contains(step.kind) {
          issue(
            p + "." + step.kind.rawValue, "step not implemented until N5; script disabled", true)
        }
        if let gait = step.gait,
          step.kind != .goto || !v2 || !["walk", "run", "sprint", "stalk"].contains(gait)
        {
          issue(p + ".gait", "expected v2 goto gait walk/run/sprint/stalk")
        }
        if step.skipIfPairMissing && step.kind != .joint {
          issue(p + ".skipIfPairMissing", "only joint supports this option")
        }
        if let actor = step.actor, !s.cast.keys.contains(actor) {
          issue(p + ".actor", "unknown cast actor")
        }
        if let actors = step.actors {
          for (j, actor) in actors.enumerated() where !s.cast.keys.contains(actor) {
            issue(p + ".actors[\(j)]", "unknown cast actor")
          }
        }
        if let distance = step.distanceBodies,
          step.kind != .goto || !distance.isFinite || distance <= 0
        {
          issue(p + ".distanceBodies", "only goto accepts finite positive distances")
        }
        if let count = step.count, count <= 0 { issue(p + ".count", "must be positive") }
        if let until = step.until, step.kind != .play || !["petEnd", "fearBelow"].contains(until) {
          issue(p + ".until", "only play until petEnd or fearBelow is supported")
        }
        if (step.durationMin == nil) != (step.durationMax == nil) {
          issue(p + ".durationMin", "durationMin and durationMax must be provided together")
        }
        if let v = step.durationSec, !v.isFinite { issue(p + ".durationSec", "must be finite") }
        if let v = step.durationMin, !v.isFinite || v < 0 {
          issue(p + ".durationMin", "must be finite and nonnegative")
        }
        if let v = step.durationMax, !v.isFinite || v < 0 {
          issue(p + ".durationMax", "must be finite and nonnegative")
        }
        if let point = step.point, !point.x.isFinite || !point.y.isFinite {
          issue(p + ".goto", "point coordinates must be finite")
        }
        if step.kind == .goto && step.point == nil {
          let value = step.value ?? ""
          let parts = value.split(separator: ":", omittingEmptySubsequences: false)
          let socialTarget =
            s.kind == .social && parts.count == 2
            && ["jointStart", "greeting", "away", "sleepNext", "chase"].contains(String(parts[0]))
            && s.cast[String(parts[1])] != nil
          if value == "nearby" {
            issue(p + ".goto", "random wander removed; script disabled", true)
          }
          let v2Target = v2 && ["treat", "hideSpot", "cursor", "platform"].contains(value)
          if v2 && ["hideSpot", "platform"].contains(value) {
            issue(p + ".goto", "target requires N4/N5; script disabled", true)
          }
          if !["nearby", "relocate"].contains(value) && !v2Target
            && !(s.kind == .object && value == "object")
            && !socialTarget
          {
            issue(p + ".goto", "unknown target or actor slot")
          }
        }
        if step.kind == .pose && !["rest", "move", "sleep"].contains(step.value ?? "") {
          issue(p + ".pose", "unknown pose purpose")
        }
        if step.kind == .face {
          let value = step.value ?? ""
          let parts = value.split(separator: ":", omittingEmptySubsequences: false)
          let socialTarget =
            s.kind == .social && parts.count == 2
            && ["actor", "jointFacing"].contains(String(parts[0]))
            && s.cast[String(parts[1])] != nil
          if !["left", "right"].contains(value) && !(s.kind == .object && value == "object")
            && !socialTarget
          {
            issue(p + ".face", "expected direction or social target")
          }
        }
        if step.kind == .effect && !["hearts", "zzz"].contains(step.value ?? "") {
          issue(p + ".effect", "unknown effect")
        }
        if step.kind == .wait
          && !["timer", "petEnd", "idle", "moving", "sleep", "sitting"].contains(step.value ?? "")
        {
          issue(p + ".wait", "unknown wait condition")
        }
        if step.kind == .attend && (step.value ?? "").isEmpty {
          issue(p + ".attend", "target must not be empty")
        }
        if step.kind == .play && (step.value ?? "").isEmpty {
          issue(p + ".play", "capability must not be empty")
        }
        if step.kind == .sync && (step.actors ?? []).isEmpty {
          issue(p + ".sync", "must name at least one actor")
        }
        if (step.kind == .joint && s.kind != .social)
          || ([.chase, .strike].contains(step.kind) && s.kind != .toy)
        {
          issue(
            p + "." + step.kind.rawValue,
            "step not implemented for this script kind; script disabled", true)
        }
        if [.chase, .strike].contains(step.kind) && (step.value ?? "").isEmpty {
          issue(p + "." + step.kind.rawValue, "toy target must not be empty")
        }
        if let children = step.steps {
          if children.isEmpty { issue(p + "." + step.kind.rawValue, "must not be empty") }
          visit(children, p + "." + step.kind.rawValue)
        }
        if step.kind == .repeat && (step.count ?? 0) <= 0 && (step.durationSec ?? 0) <= 0 {
          issue(p + ".count", "repeat needs positive count or durationSec")
        }
        if let v = step.durationSec, v < 0 { issue(p + ".durationSec", "must be nonnegative") }
        if let lo = step.durationMin, let hi = step.durationMax, lo > hi || lo < 0 {
          issue(p + ".durationMin", "invalid duration range")
        }
      }
    }
    visit(s.steps, ".steps")
    if let c = s.onCancel { visit(c, ".onCancel") }
    return issues
  }
}
