import Foundation

public struct TemplateClip: Equatable, Sendable {
  public let id: String
  public let fromPose: String
  public let toPose: String
  public let type: String
  public let capability: String
  public var sourceFile: String? = nil
  public var additionalCapabilities: [String] = []
  public var declaredGaitSpeed: Double? = nil
  public var strikeDirection: String? = nil
  public var inPlaceJump: Bool = false
  public var filename: String { sourceFile ?? (id + ".mp4") }
  public var capabilities: [String] { [capability] + additionalCapabilities }
}

public enum CatTemplateError: Error, Equatable, CustomStringConvertible {
  case missingFile(String)
  case unreachablePose(String)
  public var description: String {
    switch self {
    case .missingFile(let path): return "clips: required file missing: \(path)"
    case .unreachablePose(let pose):
      return "poses.\(pose): cannot reach or be reached from all other used poses"
    }
  }
}

/// Cat naming and action/pose mappings from assets.md and spec section 5.1.
public enum CatTemplate {
  public static let poseFiles = [
    "front": "base_front.png", "side": "base_side.png", "sleep": "base_sleep.png",
    "dangle": "base_dangle.png", "held": "base_held.png", "eat": "base_eat.png",
    "crouch": "base_crouch.png", "leap": "base_leap.png",
  ]
  public static let clips: [TemplateClip] = [
    .init(id: "idle", fromPose: "front", toPose: "front", type: "loop", capability: "idle"),
    .init(id: "groom", fromPose: "front", toPose: "front", type: "once", capability: "selfcare"),
    .init(id: "tapped", fromPose: "front", toPose: "front", type: "once", capability: "react.tap"),
    .init(id: "petted", fromPose: "front", toPose: "front", type: "loop", capability: "react.pet"),
    .init(
      id: "stand_up", fromPose: "front", toPose: "side", type: "once", capability: "pose.change"),
    .init(
      id: "sit_down", fromPose: "side", toPose: "front", type: "once", capability: "pose.change"),
    .init(id: "walk", fromPose: "side", toPose: "side", type: "gait", capability: "move.walk"),
    .init(id: "sniff", fromPose: "side", toPose: "side", type: "once", capability: "social.greet"),
    .init(
      id: "lie_down", fromPose: "front", toPose: "sleep", type: "once", capability: "pose.change"),
    .init(id: "sleep", fromPose: "sleep", toPose: "sleep", type: "loop", capability: "sleep"),
    .init(
      id: "wake_up", fromPose: "sleep", toPose: "front", type: "once", capability: "pose.change"),
    .init(id: "run", fromPose: "side", toPose: "side", type: "gait", capability: "move.run"),
    .init(
      id: "pounce", fromPose: "side", toPose: "side", type: "strike",
      capability: "play.strike.ground"),
    .init(
      id: "bat", fromPose: "side", toPose: "side", type: "strike", capability: "play.strike.forward"
    ),
    .init(
      id: "swat", fromPose: "front", toPose: "front", type: "strike", capability: "play.strike.up"),
    .init(
      id: "jump_catch", fromPose: "front", toPose: "front", type: "strike",
      capability: "play.strike.catch", inPlaceJump: true),
  ]

  /// Phase-two actions are optional capabilities; absent variants stay absent.
  public static let phase2Clips: [TemplateClip] = [
    .init(
      id: "pickup_sit", fromPose: "front", toPose: "dangle", type: "once",
      capability: "handle.lift.in"),
    .init(
      id: "pickup_stand", fromPose: "side", toPose: "dangle", type: "once",
      capability: "handle.lift.in"),
    .init(
      id: "pickup_sleep", fromPose: "sleep", toPose: "dangle", type: "once",
      capability: "handle.lift.in"),
    .init(
      id: "dangle", fromPose: "dangle", toPose: "dangle", type: "loop",
      capability: "handle.lift.loop"),
    .init(
      id: "land", fromPose: "dangle", toPose: "front", type: "once", capability: "handle.lift.out"),
    .init(
      id: "hold_sit", fromPose: "front", toPose: "held", type: "once", capability: "handle.hold.in"),
    .init(
      id: "hold_stand", fromPose: "side", toPose: "held", type: "once", capability: "handle.hold.in"
    ),
    .init(
      id: "hold_sleep", fromPose: "sleep", toPose: "held", type: "once",
      capability: "handle.hold.in"),
    .init(
      id: "held", fromPose: "held", toPose: "held", type: "loop", capability: "handle.hold.loop"),
    .init(
      id: "hold_down", fromPose: "held", toPose: "front", type: "once",
      capability: "handle.hold.out"),
    .init(
      id: "squirm_out", fromPose: "held", toPose: "side", type: "once",
      capability: "handle.hold.escape"),
    .init(id: "alert", fromPose: "front", toPose: "front", type: "once", capability: "attend"),
    .init(id: "eat_start", fromPose: "side", toPose: "eat", type: "once", capability: "eat.in"),
    .init(id: "eat", fromPose: "eat", toPose: "eat", type: "loop", capability: "eat.loop"),
    .init(id: "eat_end", fromPose: "eat", toPose: "front", type: "once", capability: "eat.out"),
    .init(id: "zoom_start", fromPose: "front", toPose: "side", type: "once", capability: "zoom.in"),
    .init(
      id: "zoom_run", fromPose: "side", toPose: "side", type: "gait", capability: "move.sprint"),
    .init(id: "skid", fromPose: "side", toPose: "side", type: "once", capability: "move.skid"),
    .init(id: "jump_up", fromPose: "side", toPose: "leap", type: "once", capability: "move.jump"),
    .init(id: "jump_air", fromPose: "leap", toPose: "leap", type: "loop", capability: "move.jump"),
    .init(id: "jump_land", fromPose: "leap", toPose: "side", type: "once", capability: "move.jump"),
    .init(id: "zoom_end", fromPose: "side", toPose: "front", type: "once", capability: "zoom.out"),
    .init(id: "stalk_in", fromPose: "side", toPose: "crouch", type: "once", capability: "stalk.in"),
    .init(
      id: "stalk", fromPose: "crouch", toPose: "crouch", type: "gait", capability: "move.stalk"),
    .init(
      id: "ambush", fromPose: "crouch", toPose: "side", type: "once", capability: "stalk.strike"),
    .init(
      id: "startle", fromPose: "front", toPose: "side", type: "once", capability: "fear.startle"),
    .init(
      id: "startle_sleep", fromPose: "sleep", toPose: "side", type: "once",
      capability: "fear.startle"),
    .init(id: "flinch", fromPose: "side", toPose: "side", type: "once", capability: "fear.startle"),
    .init(
      id: "cower_in", fromPose: "side", toPose: "crouch", type: "once", capability: "fear.cower.in"),
    .init(
      id: "cower", fromPose: "crouch", toPose: "crouch", type: "loop", capability: "fear.cower.loop"
    ),
    .init(
      id: "cower_out", fromPose: "crouch", toPose: "front", type: "once",
      capability: "fear.cower.out"),
    .init(id: "beg", fromPose: "front", toPose: "front", type: "once", capability: "beg"),
    .init(
      id: "sniff_air", fromPose: "front", toPose: "front", type: "once", capability: "sniff.air"),
  ]

  public static func missingVariantFallbacks(_ clips: [TemplateClip]) -> [CharacterFallback] {
    let specs = [
      ("pickup_stand", "pickup_sit", "side", "handle.lift.in"),
      ("pickup_sleep", "pickup_sit", "sleep", "handle.lift.in"),
      ("hold_stand", "hold_sit", "side", "handle.hold.in"),
      ("hold_sleep", "hold_sit", "sleep", "handle.hold.in"),
    ]
    let ids = Set(clips.map(\.id))
    let poses = Set(clips.flatMap { [$0.fromPose, $0.toPose] })
    return specs.compactMap { missing, alternative, pose, capability in
      guard !ids.contains(missing), ids.contains(alternative), poses.contains(pose) else {
        return nil
      }
      return CharacterFallback(
        capability: capability, fromPose: pose, clip: alternative, crossfadeFrames: 6)
    }
  }

  /// Missing optional clips are omitted. All poses used by present clips must
  /// have an image and be mutually reachable over directed transitions.
  public static func select(availableFiles: Set<String>) throws -> [TemplateClip] {
    for required in ["idle", "walk"]
    where !availableFiles.contains(required + ".mp4") && !availableFiles.contains(required + ".mov")
    {
      throw CatTemplateError.missingFile(required + ".mp4 or .mov")
    }
    let selected = (clips + phase2Clips).compactMap { item -> TemplateClip? in
      var clip = item
      if availableFiles.contains(item.id + ".mp4") {
        clip.sourceFile = item.id + ".mp4"
      } else if availableFiles.contains(item.id + ".mov") {
        clip.sourceFile = item.id + ".mov"
      } else {
        return nil
      }
      return clip
    }
    let poses = Set(selected.flatMap { [$0.fromPose, $0.toPose] })
    for pose in poses.sorted() {
      guard let file = poseFiles[pose], availableFiles.contains(file) else {
        throw CatTemplateError.missingFile(poseFiles[pose] ?? pose)
      }
    }
    for start in poses.sorted() {
      var seen: Set<String> = [start]
      var frontier = [start]
      while let pose = frontier.popLast() {
        for clip in selected where clip.fromPose == pose && !seen.contains(clip.toPose) {
          seen.insert(clip.toPose)
          frontier.append(clip.toPose)
        }
      }
      if seen != poses { throw CatTemplateError.unreachablePose(start) }
    }
    return selected
  }
}
