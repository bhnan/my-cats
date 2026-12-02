import Foundation
import PetPackKit

public enum BodyError: Error, Equatable {
  case missingClip(String)
  case noPath(String, String)
  case invalidRoute
}
public struct ActionGraph {
  private let clips: [CharacterClip]
  public init(character: CharacterPackage) { self.clips = character.clips }
  /// Shortest number of pose-changing clips; the requested action follows the path.
  public func path(from pose: String, toClip id: String) throws -> [String] {
    guard let target = clips.first(where: { $0.id == id }) else { throw BodyError.missingClip(id) }
    if pose == target.fromPose { return [id] }
    var queue: [(String, [String])] = [(pose, [])]
    var seen: Set<String> = [pose]
    var index = 0
    while index < queue.count {
      let (current, path) = queue[index]
      index += 1
      // New special transitions are always explicitly requested by their
      // owning behavior; only pose.change can be an implicit graph edge.
      for clip in clips
      where clip.fromPose == current && clip.toPose != current && !seen.contains(clip.toPose)
        && clip.capabilities.contains("pose.change")
      {
        let next = path + [clip.id]
        if clip.toPose == target.fromPose { return next + [id] }
        seen.insert(clip.toPose)
        queue.append((clip.toPose, next))
      }
    }
    throw BodyError.noPath(pose, target.fromPose)
  }
}
