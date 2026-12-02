import Core
import Foundation

public struct RestCandidate: Equatable, Sendable {
  public enum Source: String, Sendable { case folder, companion, frontWindow, fallback }
  public let point: WorldPoint
  public let source: Source
}
/// A v2 rest location must have an observable reason; no free random wander.
public enum RestDestinationPicker {
  public struct Evaluation: Sendable {
    public var options: [RestCandidate] = []
    public var generated: [String: Int] = [:]
    public var excluded: [String: Int] = [:]
  }
  public static func candidates(
    actor: MindActor, actors: [MindActor], snapshot: WorldSnapshot, windowSamples: [WorldPoint]
  ) -> [RestCandidate] {
    evaluate(actor: actor, actors: actors, snapshot: snapshot, windowSamples: windowSamples).options
  }
  public static func evaluate(
    actor: MindActor, actors: [MindActor], snapshot: WorldSnapshot, windowSamples: [WorldPoint]
  ) -> Evaluation {
    let bounds = actor.movementBounds ?? snapshot.available
    let footprint =
      actor.footprint
      ?? WorldRect(
        minX: -actor.bodyLength / 2, minY: 0, maxX: actor.bodyLength / 2, maxY: actor.bodyLength)
    var result = Evaluation()
    func add(_ point: WorldPoint, _ source: RestCandidate.Source) {
      result.generated[source.rawValue, default: 0] += 1
      let rect = footprint.offsetBy(x: point.x, y: point.y)
      guard bounds.contains(point), snapshot.available.contains(.init(x: rect.minX, y: rect.minY)),
        snapshot.available.contains(.init(x: rect.maxX, y: rect.maxY))
      else { result.excluded[source.rawValue + ".outside", default: 0] += 1; return }
      if actors.contains(where: {
        $0.id != actor.id
          && hypot($0.foot.x - point.x, $0.foot.y - point.y) < (actor.bodyLength + $0.bodyLength)
            * 0.4
      }) {
        result.excluded[source.rawValue + ".occupied", default: 0] += 1
        return
      }
      result.options.append(RestCandidate(point: point, source: source))
    }
    if snapshot.foldersAuthorized {
      for folder in snapshot.folders {
        for place in FolderPlace.allCases {
          add(
            FolderGeometry.foot(folder: folder.bounds, place: place, footprint: footprint), .folder)
        }
      }
    }
    if (actor.needs?.social ?? 0) >= 0.6 {
      for other in actors where other.id != actor.id {
        let distance = (actor.bodyLength + other.bodyLength) / 2
        add(.init(x: other.foot.x - distance, y: other.foot.y), .companion)
        add(.init(x: other.foot.x + distance, y: other.foot.y), .companion)
      }
    }
    for point in windowSamples {
      if let front = snapshot.frontWindow?.bounds,
        footprint.offsetBy(x: point.x, y: point.y).intersectionArea(front) > 0
      {
        result.generated[RestCandidate.Source.frontWindow.rawValue, default: 0] += 1
        result.excluded["frontWindow.covered", default: 0] += 1
      } else { add(point, .frontWindow) }
    }
    return result
  }
  public static func score(
    _ candidate: RestCandidate, actor: MindActor, actors: [MindActor], snapshot: WorldSnapshot
  ) -> Double {
    let bounds = actor.movementBounds ?? snapshot.available
    var score = LandingPicker.score(
      candidate.point, bounds: bounds, bodyLength: actor.bodyLength,
      others: actors.filter { $0.id != actor.id }, frontWindow: snapshot.frontWindow?.bounds,
      footprint: actor.footprint)
    if candidate.source == .frontWindow, let front = snapshot.frontWindow?.bounds {
      let dx = max(front.minX - candidate.point.x, 0, candidate.point.x - front.maxX)
      let dy = max(front.minY - candidate.point.y, 0, candidate.point.y - front.maxY)
      let diagonal = max(1, hypot(bounds.maxX - bounds.minX, bounds.maxY - bounds.minY))
      score += hypot(dx, dy) / diagonal
    }
    return score
  }

}
