import Foundation

// All geometric values use canvas pixels, top-left origin, positive y downward.
public struct PackPoint: Codable, Equatable, Sendable {
  public var x: Double
  public var y: Double
  public init(x: Double, y: Double) {
    self.x = x
    self.y = y
  }
}
public struct PackSize: Codable, Equatable, Sendable {
  public var width: Int
  public var height: Int
  public init(width: Int, height: Int) {
    self.width = width
    self.height = height
  }
}
/// Half-open [start,end) frame interval.
public struct PackFrameRange: Codable, Equatable, Sendable {
  public var start: Int
  public var end: Int
}
public struct PackCollision: Codable, Equatable, Sendable {
  public enum Kind: String, Codable, Sendable { case circle, polygon }
  public var kind: Kind
  public var radius: Double?
  public var center: PackPoint? = nil
  public var points: [PackPoint]?
}
public struct PackSegment: Codable, Equatable, Sendable {
  public var name: String
  public var file: String
  public var frames: Int
}
public struct PackTransition: Codable, Equatable, Sendable {
  public var from: String
  public var to: String
  public var crossfadeFrames: Int
}
public struct PackFramePoint: Codable, Equatable, Sendable {
  public var frame: Int
  public var point: PackPoint
}
public struct PackStrike: Codable, Equatable, Sendable {
  public var activeRanges: [PackFrameRange]
  public var pawPoints: [PackFramePoint]
  public var direction: String
}
public struct CharacterPose: Codable, Equatable, Sendable {
  public enum Purpose: String, Codable, Sendable { case rest, move, sleep, held, air, low, eat }
  public var name: String
  public var purpose: Purpose
  public var image: String
  public var foot: PackPoint
  public var collision: PackCollision
  /// Horizontal mirror axis in canvas pixels; absent in older v1 packages.
  public var mirrorAxisX: Double? = nil
  public var anchor: String? = nil
  public var grip: PackPoint? = nil
}
public struct CharacterClip: Codable, Equatable, Sendable {
  public enum Kind: String, Codable, Sendable { case loop, once, gait, jump, strike }
  public var id: String
  public var type: Kind
  public var fromPose: String
  public var toPose: String
  public var capabilities: [String]
  public var segments: [PackSegment]
  public var loopRange: PackFrameRange?
  public var transitions: [PackTransition]
  public var interruptible: Bool
  public var gaitSpeed: Double?
  public var strike: PackStrike?
  /// Loop-segment-local half-open frame ranges; nil is a legacy package.
  public var exitRanges: [PackFrameRange]? = nil
  public var trim: ClipTrim? = nil
  public var playbackRate: Double? = nil
}
public struct CharacterMask: Codable, Equatable, Sendable {
  public var clip: String
  public var file: String
  public var format: String
  public var frames: Int
  public var width: Int
  public var height: Int
}
public struct CharacterJump: Codable, Equatable, Sendable {
  public var upSittingHeights: Double
  public var forwardBodyLengths: Double
}
public struct CharacterBody: Codable, Equatable, Sendable {
  public var length: Double
  public var sittingHeight: Double
  public var maxJumpHeights: Double?
  public var maxJumpLengths: Double?
  public var jump: CharacterJump? = nil
}
public struct ClipTrim: Codable, Equatable, Sendable {
  public var leadingFrames: Int
  public var trailingFrames: Int
  public init(leadingFrames: Int, trailingFrames: Int) {
    self.leadingFrames = leadingFrames
    self.trailingFrames = trailingFrames
  }
}
public indirect enum PackJSON: Codable, Equatable, Sendable {
  case null
  case bool(Bool)
  case number(Double)
  case string(String)
  case array([PackJSON])
  case object([String: PackJSON])
  public init(from decoder: Decoder) throws {
    let c = try decoder.singleValueContainer()
    if c.decodeNil() {
      self = .null
    } else if let v = try? c.decode(Bool.self) {
      self = .bool(v)
    } else if let v = try? c.decode(Double.self) {
      self = .number(v)
    } else if let v = try? c.decode(String.self) {
      self = .string(v)
    } else if let v = try? c.decode([PackJSON].self) {
      self = .array(v)
    } else {
      self = .object(try c.decode([String: PackJSON].self))
    }
  }
  public func encode(to encoder: Encoder) throws {
    var c = encoder.singleValueContainer()
    switch self {
    case .null: try c.encodeNil()
    case .bool(let v): try c.encode(v)
    case .number(let v): try c.encode(v)
    case .string(let v): try c.encode(v)
    case .array(let v): try c.encode(v)
    case .object(let v): try c.encode(v)
    }
  }
}
public struct CharacterFallback: Codable, Equatable, Sendable {
  public var capability: String
  public var fromPose: String
  public var clip: String
  public var crossfadeFrames: Int
}
public struct CharacterPackage: Codable, Equatable, Sendable {
  public var format: String
  public var id: String
  public var name: String
  public var tags: [String]
  public var canvas: PackSize
  public var poses: [CharacterPose]
  public var clips: [CharacterClip]
  public var masks: [CharacterMask]
  public var body: CharacterBody
  /// v1 weights, or v2 category weights expanded to the existing v1 script IDs.
  public var personality: [String: Double]
  /// The full v2 personality object, preserved losslessly through round trips.
  public var personalityV2: [String: PackJSON]?
  public var quickActions: [String]?
  public var fallbacks: [CharacterFallback]?
  enum CodingKeys: String, CodingKey {
    case format, id, name, tags, canvas, poses, clips, masks, body, personality, quickActions,
      fallbacks
  }
  public init(
    format: String, id: String, name: String, tags: [String], canvas: PackSize,
    poses: [CharacterPose], clips: [CharacterClip], masks: [CharacterMask],
    body: CharacterBody, personality: [String: Double],
    personalityV2: [String: PackJSON]? = nil, quickActions: [String]? = nil,
    fallbacks: [CharacterFallback]? = nil
  ) {
    self.format = format
    self.id = id
    self.name = name
    self.tags = tags
    self.canvas = canvas
    self.poses = poses
    self.clips = clips
    self.masks = masks
    self.body = body
    self.personality = personality
    self.personalityV2 = personalityV2
    self.quickActions = quickActions
    self.fallbacks = fallbacks
  }
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    format = try c.decode(String.self, forKey: .format)
    id = try c.decode(String.self, forKey: .id)
    name = try c.decode(String.self, forKey: .name)
    tags = try c.decode([String].self, forKey: .tags)
    canvas = try c.decode(PackSize.self, forKey: .canvas)
    poses = try c.decode([CharacterPose].self, forKey: .poses)
    clips = try c.decode([CharacterClip].self, forKey: .clips)
    masks = try c.decode([CharacterMask].self, forKey: .masks)
    body = try c.decode(CharacterBody.self, forKey: .body)
    quickActions = try c.decodeIfPresent([String].self, forKey: .quickActions)
    fallbacks = try c.decodeIfPresent([CharacterFallback].self, forKey: .fallbacks)
    if format == "meowyard.character/2" {
      let p = try c.decode([String: PackJSON].self, forKey: .personality)
      personalityV2 = p
      personality = PersonalityMapping.legacyWeights(p)
    } else {
      personality = try c.decode([String: Double].self, forKey: .personality)
      personalityV2 = nil
    }
  }
  public func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(format, forKey: .format)
    try c.encode(id, forKey: .id)
    try c.encode(name, forKey: .name)
    try c.encode(tags, forKey: .tags)
    try c.encode(canvas, forKey: .canvas)
    try c.encode(poses, forKey: .poses)
    try c.encode(clips, forKey: .clips)
    try c.encode(masks, forKey: .masks)
    try c.encode(body, forKey: .body)
    if format == "meowyard.character/2" {
      try c.encode(personalityV2 ?? [:], forKey: .personality)
    } else {
      try c.encode(personality, forKey: .personality)
    }
    try c.encodeIfPresent(quickActions, forKey: .quickActions)
    try c.encodeIfPresent(fallbacks, forKey: .fallbacks)
  }
}
public enum PersonalityMapping {
  public static func legacyWeights(_ personality: [String: PackJSON]) -> [String: Double] {
    guard case .object(let weights) = personality["scriptWeights"] else { return [:] }
    let mapping: [String: [String]] = [
      "toy": ["toy_ball", "toy_lure"], "sleep": ["sleep"], "selfcare": ["groom"],
      "social": ["greeting", "sleep_next", "cuddle", "groom_each_other", "play_fight"],
      "object": ["folder_perch", "folder_beside", "folder_nap"],
    ]
    var result: [String: Double] = [:]
    for (key, value) in weights {
      guard case .number(let n) = value else { continue }
      for id in mapping[key] ?? [key] { result[id] = n }
    }
    return result
  }
}
public struct PairPlacement: Codable, Equatable, Sendable {
  public enum Facing: String, Codable, Sendable { case left, right, front }
  public var character: String
  public var foot: PackPoint
  public var pose: String
  public var facing: Facing
}
public struct PairScale: Codable, Equatable, Sendable {
  public var character: String
  public var pairToSingle: Double
}
public struct PairClip: Codable, Equatable, Sendable {
  public var id: String
  public var capabilities: [String]
  public var segments: [PackSegment]
  public var first: [PairPlacement]?
  public var last: [PairPlacement]?
  public var entryCrossfadeFrames: Int?
  public var exitCrossfadeFrames: Int?
  public var loopRange: PackFrameRange?
  public var loopSeamCrossfadeFrames: Int?
  public var scales: [PairScale]
  public var scaleGroup: String
}
public struct PairPackage: Codable, Equatable, Sendable {
  public var format: String
  public var id: String
  public var characters: [String]
  public var canvas: PackSize
  public var hubs: [String: String]
  public var clips: [PairClip]
  public var masks: [CharacterMask]
}
public struct ToyPhysics: Codable, Equatable, Sendable {
  public var density: Double
  public var restitution: Double
  public var friction: Double
  public var linearDamping: Double
  public var angularDamping: Double
  public var rollingResistance: Double?
}
public struct ToyPackage: Codable, Equatable, Sendable {
  public enum Kind: String, Codable, Sendable { case ball, lure, stick, food }
  public enum BodyType: String, Codable, Sendable { case dynamic, kinematic }
  public var format: String
  public var id: String
  public var type: Kind
  public var image: String
  public var canvas: PackSize
  public var collision: PackCollision?
  public var bodyType: BodyType?
  public var anchors: [String: PackPoint]?
  public var physics: ToyPhysics?
  /// Food display size as a fraction of the interacting character's body length.
  public var displaySizeBodies: Double? = nil
}
public struct OverrideFit: Codable, Equatable, Sendable {
  public var scale: Double
  public var translateX: Double
  public var translateY: Double
}
public struct PawKeyframe: Codable, Equatable, Sendable {
  public var frame: Int
  public var point: PackPoint
  public var group: Int? = nil
}
public struct ClipOverride: Codable, Equatable, Sendable {
  public var firstFit: OverrideFit?
  public var lastFit: OverrideFit?
  public var loopRange: PackFrameRange?
  public var pawPoints: [PawKeyframe]?
  public var knownIssues: [String]? = nil
  public var trim: ClipTrim? = nil
  public var playbackRate: Double? = nil
}
public struct PairOverrideScale: Codable, Equatable, Sendable {
  public var character: String
  public var relativeHeight: Double
}
public struct PairClipOverride: Codable, Equatable, Sendable {
  public var first: [PairPlacement]?
  public var last: [PairPlacement]?
  public var firstScales: [PairOverrideScale]?
  public var lastScales: [PairOverrideScale]?
}
public struct PackageOverrides: Codable, Equatable, Sendable {
  public var format: String
  public var clips: [String: ClipOverride]
  public var gaitSpeeds: [String: Double]
  public var pairClips: [String: PairClipOverride]? = nil
  /// Grip overrides are final-canvas pixels, not normalized source coordinates.
  public var grips: [String: PackPoint]? = nil
}
public struct RemovedSpecks: Codable, Equatable, Sendable {
  public var distanceOnly: Int
  public var belowOnly: Int
  public var both: Int
  public var removedPixels: Int
}
public struct PairQuality: Codable, Equatable, Sendable {
  public var firstConfidence: Double?
  public var lastConfidence: Double?
  public var firstSizeDifference: Double?
  public var lastSizeDifference: Double?
  public var firstRelativeToHub: [String: Double]?
  public var lastRelativeToHub: [String: Double]?
  public var exitFootDeltas: [String: PackPoint]?
  public var dToSAreaScale: Double? = nil
}
public struct LoopCandidateReport: Codable, Equatable, Sendable {
  public var range: PackFrameRange
  public var iou: Double
  public var meanRGBDifference: Double
  public var selected: Bool
}
public struct QualityEntry: Codable, Equatable, Sendable {
  public enum Result: String, Codable, Sendable { case pass, warning, fail }
  public var clip: String
  public var firstFit: OverrideFit? = nil
  public var lastFit: OverrideFit? = nil
  public var firstIoU: Double?
  public var lastIoU: Double?
  public var loopIoU: Double?
  public var specks: RemovedSpecks? = nil
  public var pair: PairQuality? = nil
  public var sourceFrameRate: Double? = nil
  public var movingRange: PackFrameRange? = nil
  public var stableRange: PackFrameRange? = nil
  public var loopRange: PackFrameRange? = nil
  public var shortLoopCandidate: LoopCandidateReport? = nil
  public var longLoopCandidate: LoopCandidateReport? = nil
  public var edgeFrames: [Int]
  public var result: Result
  public var reasons: [String]
  public var knownIssues: [String]? = nil
  public var firstPoseThumbnail: String? = nil
  public var firstThumbnail: String?
  public var lastThumbnail: String?
  public var lastPoseThumbnail: String? = nil
  public var pawThumbnail: String?
  public var trim: ClipTrim? = nil
  public var playbackRate: Double? = nil
  public var colorFallback: Bool? = nil
  public var appendixFirstIoU: Double? = nil
  public var appendixLastIoU: Double? = nil
}
public struct QualityReport: Codable, Equatable, Sendable {
  public var format: String
  public var entries: [QualityEntry]
  public var result: QualityEntry.Result
}

/// User-authored input description; output character.json is CharacterPackage.
public struct CharacterSourcePose: Codable, Equatable, Sendable {
  public var name: String
  public var purpose: CharacterPose.Purpose
  public var image: String
}
public struct CharacterSourceClip: Codable, Equatable, Sendable {
  public var id: String
  public var file: String
  public var type: CharacterClip.Kind
  public var fromPose: String
  public var toPose: String
  public var capabilities: [String]
  public var gaitSpeed: Double?
  public var strikeDirection: String?
  public var inPlaceJump: Bool?
}
public struct CharacterSource: Codable, Equatable, Sendable {
  public var format: String
  public var id: String
  public var name: String
  public var tags: [String]
  public var poses: [CharacterSourcePose]
  public var clips: [CharacterSourceClip]
  /// Optional script-specific multipliers; missing preserves the default personality.
  public var personality: [String: Double]?
}
