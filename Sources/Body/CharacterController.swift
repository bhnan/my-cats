import Core
import Foundation
import PetPackKit

/// Owns a character's platform-independent movement and animation timeline.
/// Pixel decoding and rendering are deliberately owned by the presentation adapter.
public final class CharacterController {
  public let package: CharacterPackage
  public let masks: [String: [AlphaMask]]
  public private(set) var scale: Double
  public private(set) var folderFootprints: [String: WorldRect]
  public var mover: CharacterMover
  public private(set) var bounds: WorldRect
  public private(set) var normalBounds: WorldRect
  public var isUsingFolderTransitBounds: Bool { normalBounds != bounds }
  private var phase = 0, issued = false, seen = false, elapsed = 0
  private let origin: WorldPoint, destination: WorldPoint, demo: Bool
  private let log: (String) -> Void
  private let sequence = [
    "idle", "moveAway", "lie_down", "sleep", "wake_up", "groom", "tapped", "moveBack", "idle",
  ]

  public init(
    package: CharacterPackage, masks: [String: [AlphaMask]], bounds: WorldRect,
    origin: WorldPoint, destination: WorldPoint, demo: Bool, sittingHeight: Double = 160,
    log: @escaping (String) -> Void = { _ in }
  ) throws {
    self.package = package
    self.masks = masks
    self.bounds = bounds
    self.normalBounds = bounds
    self.origin = origin
    self.destination = destination
    self.demo = demo
    self.log = log
    scale = sittingHeight / package.body.sittingHeight
    folderFootprints = Self.footprints(package: package, masks: masks, scale: scale)
    guard let pose = package.poses.first(where: { $0.purpose == .rest }) else {
      throw CharacterControllerError.missingRestPose(package.id)
    }
    mover = CharacterMover(
      character: package, pose: pose.name, foot: origin, facing: .right, displayScale: scale,
      bounds: bounds)
    if !demo { try mover.play("idle") }
  }

  private static func footprints(
    package: CharacterPackage, masks: [String: [AlphaMask]], scale: Double
  ) -> [String: WorldRect] {
    var result: [String: WorldRect] = [:]
    for kind: CharacterPose.Purpose in [.rest, .sleep] {
      for facing: Facing in [.left, .right] {
        if let footprint = CharacterFootBounds.poseFootprint(
          character: package, masks: masks, purpose: kind, scale: scale, facing: facing)
        {
          result["\(kind.rawValue).\(facing.rawValue)"] = footprint
        }
      }
    }
    return result
  }

  public func updateSize(_ height: Double, available: WorldRect) throws {
    let next = height / package.body.sittingHeight
    let inset = CharacterFootBounds.visibleInsets(character: package, masks: masks, scale: next)
    let nextBounds = WorldRect(
      minX: available.minX + inset.left, minY: available.minY + inset.bottom,
      maxX: available.maxX - inset.right, maxY: available.maxY - inset.top)
    try mover.updateGeometry(displayScale: next, bounds: nextBounds)
    scale = next
    bounds = nextBounds
    normalBounds = nextBounds
    folderFootprints = Self.footprints(package: package, masks: masks, scale: next)
  }

  /// Bound only the clips that can play during the folder walk and pose change.
  /// This never widens the screen's usable region or includes unrelated poses.
  public func folderTransitBounds(available: WorldRect, sleeping: Bool) -> WorldRect? {
    var ids: Set<String> = ["walk", "stand_up", "sit_down", "wake_up", "idle"]
    if sleeping { ids.formUnion(["lie_down", "sleep"]) }
    let existing = Set(package.clips.map(\.id)).intersection(ids)
    guard existing.contains("walk"), existing.contains("idle"),
      existing.allSatisfy({ masks[$0] != nil }) else { return nil }
    let selected = masks.filter { existing.contains($0.key) }
    let inset = CharacterFootBounds.visibleInsets(character: package, masks: selected, scale: scale)
    let b = WorldRect(minX: available.minX + inset.left, minY: available.minY + inset.bottom,
      maxX: available.maxX - inset.right, maxY: available.maxY - inset.top)
    return b.minX <= b.maxX && b.minY <= b.maxY ? b : nil
  }

  public func beginFolderTransit(available: WorldRect, sleeping: Bool) throws {
    guard let b = folderTransitBounds(available: available, sleeping: sleeping),
      b.contains(mover.foot) else { throw BodyError.invalidRoute }
    try mover.updateGeometry(displayScale: scale, bounds: b)
    bounds = b
  }

  @discardableResult public func finishFolderTransitIfSafe() throws -> Bool {
    guard normalBounds.contains(mover.foot), !mover.isMoving else { return false }
    try mover.updateGeometry(displayScale: scale, bounds: normalBounds)
    bounds = normalBounds
    return true
  }

  private func issue() throws {
    let step = sequence[phase]
    if step == "moveAway" {
      try mover.move(to: destination)
    } else if step == "moveBack" {
      try mover.move(to: origin)
    } else {
      try mover.play(step)
    }
    issued = true
    seen = false
    elapsed = 0
    log("\(Date().ISO8601Format()) DEMO \(package.id) start \(step)")
  }

  public func advance() throws -> PlaybackScheduler.Frame? {
    if demo && !issued { try issue() }
    let beforeFacing = mover.facing
    let output = try mover.tick()
    if beforeFacing != mover.facing {
      log(
        "\(Date().ISO8601Format()) TURN \(package.id) pose=\(mover.scheduler.pose) facing=\(mover.facing)"
      )
    }
    if demo {
      let step = sequence[phase]
      if step == "moveAway" || step == "moveBack" {
        if !mover.isMoving {
          phase = (phase + 1) % sequence.count
          issued = false
        }
      } else {
        if output?.current.clip == step {
          seen = true
          elapsed += 1
        }
        let loop = step == "idle" || step == "sleep"
        if seen
          && ((loop && elapsed >= (step == "sleep" ? 48 : 72))
            || (!loop && mover.scheduler.activeClip != step))
        {
          phase = (phase + 1) % sequence.count
          issued = false
        }
      }
    }
    return output
  }
}

public enum CharacterControllerError: Error, Equatable {
  case missingRestPose(String)
}
