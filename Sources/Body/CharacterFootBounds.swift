import Core
import PetPackKit

/// Conservative bottom boundary from compiled binary masks. Canvas padding is
/// transparent and must not prevent a character from reaching the floor.
public enum CharacterFootBounds {
  public static func bottomPadding(
    character: CharacterPackage, masks: [String: [AlphaMask]], scale: Double
  ) -> Double {
    var padding = 0.0
    for clip in character.clips {
      guard let pose = character.poses.first(where: { $0.name == clip.fromPose }),
        let frames = masks[clip.id]
      else { continue }
      for mask in frames {
        for y in stride(from: mask.height - 1, through: 0, by: -1) {
          if mask.alpha[(y * mask.width)..<((y + 1) * mask.width)].contains(where: { $0 >= 128 }) {
            let bottom = Double(y + 1) * Double(character.canvas.height) / Double(mask.height)
            padding = max(padding, (bottom - pose.foot.y) * scale)
            break
          }
        }
      }
    }
    return max(0, padding)
  }
}

public struct CharacterVisibleInsets: Equatable, Sendable {
  public let left: Double, right: Double, top: Double, bottom: Double
  public init(left: Double, right: Double, top: Double, bottom: Double) {
    self.left = left
    self.right = right
    self.top = top
    self.bottom = bottom
  }
}
extension CharacterFootBounds {
  /// Maximum visible extent from the foot across all clips and both mirrors.
  /// Blank canvas padding must not keep cats unnecessarily far from icons.
  public static func visibleInsets(
    character: CharacterPackage, masks: [String: [AlphaMask]], scale: Double
  ) -> CharacterVisibleInsets {
    var left = 0.0
    var right = 0.0
    var top = 0.0
    var bottom = 0.0
    let cw = Double(character.canvas.width)
    let ch = Double(character.canvas.height)
    for clip in character.clips {
      guard let pose = character.poses.first(where: { $0.name == clip.fromPose }),
        let frames = masks[clip.id]
      else { continue }
      let axis = pose.mirrorAxisX ?? pose.foot.x
      for mask in frames {
        var minX = mask.width
        var maxX = -1
        var minY = mask.height
        var maxY = -1
        for y in 0..<mask.height {
          for x in 0..<mask.width where mask.alpha[y * mask.width + x] >= 128 {
            minX = min(minX, x)
            maxX = max(maxX, x)
            minY = min(minY, y)
            maxY = max(maxY, y)
          }
        }
        guard maxX >= 0 else { continue }
        let x0 = Double(minX) * cw / Double(mask.width)
        let x1 = Double(maxX + 1) * cw / Double(mask.width)
        let v = [
          x0 - pose.foot.x, x1 - pose.foot.x, 2 * axis - x0 - pose.foot.x,
          2 * axis - x1 - pose.foot.x,
        ]
        left = max(left, -(v.min() ?? 0) * scale)
        right = max(right, (v.max() ?? 0) * scale)
        top = max(top, (pose.foot.y - Double(minY) * ch / Double(mask.height)) * scale)
        bottom = max(bottom, (Double(maxY + 1) * ch / Double(mask.height) - pose.foot.y) * scale)
      }
    }
    return CharacterVisibleInsets(
      left: max(0, left), right: max(0, right), top: max(0, top), bottom: max(0, bottom))
  }
}

extension CharacterFootBounds {
  /// Union of visible binary-mask cells across a pose's looping clips, in
  /// screen-local points relative to that pose's foot. Accounts for mirroring.
  public static func poseFootprint(
    character: CharacterPackage, masks: [String: [AlphaMask]], purpose: CharacterPose.Purpose,
    scale: Double, facing: Facing
  ) -> WorldRect? {
    var x0 = Double.infinity
    var y0 = Double.infinity
    var x1 = -Double.infinity
    var y1 = -Double.infinity
    let cw = Double(character.canvas.width)
    let ch = Double(character.canvas.height)
    for clip in character.clips where clip.type == .loop && clip.fromPose == clip.toPose {
      guard
        let pose = character.poses.first(where: {
          $0.name == clip.fromPose && $0.purpose == purpose
        }), let frames = masks[clip.id]
      else { continue }
      let axis = pose.mirrorAxisX ?? pose.foot.x
      for mask in frames {
        for y in 0..<mask.height {
          for x in 0..<mask.width where mask.alpha[y * mask.width + x] >= 128 {
            let a = Double(x) * cw / Double(mask.width)
            let b = Double(x + 1) * cw / Double(mask.width)
            let left = facing == .left ? 2 * axis - b : a
            let right = facing == .left ? 2 * axis - a : b
            x0 = min(x0, (left - pose.foot.x) * scale)
            x1 = max(x1, (right - pose.foot.x) * scale)
            y0 = min(y0, (pose.foot.y - Double(y + 1) * ch / Double(mask.height)) * scale)
            y1 = max(y1, (pose.foot.y - Double(y) * ch / Double(mask.height)) * scale)
          }
        }
      }
    }
    guard x0.isFinite, y0.isFinite, x1.isFinite, y1.isFinite else { return nil }
    return WorldRect(minX: x0, minY: y0, maxX: x1, maxY: y1)
  }
}

extension CharacterFootBounds {
  /// Local rest collision footprint used by world and landing adapters.
  public static func restingCollisionFootprint(
    package: CharacterPackage, scale: Double, facing: Facing
  ) -> WorldRect {
    guard let pose = package.poses.first(where: { $0.purpose == .rest }),
      let points = pose.collision.points, !points.isEmpty
    else {
      let length = package.body.length * scale
      return WorldRect(
        minX: -length / 2, minY: 0, maxX: length / 2,
        maxY: package.body.sittingHeight * scale)
    }
    let axis = pose.mirrorAxisX ?? pose.foot.x
    let xs = points.map {
      (facing == .left ? 2 * axis - $0.x - pose.foot.x : $0.x - pose.foot.x) * scale
    }
    let ys = points.map { (pose.foot.y - $0.y) * scale }
    return WorldRect(
      minX: xs.min() ?? 0, minY: ys.min() ?? 0, maxX: xs.max() ?? 0, maxY: ys.max() ?? 0)
  }
}
