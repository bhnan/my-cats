import Core
import Foundation

public enum ParkourTrigger: Sendable { case automatic, quickAction }
public enum ParkourCommand: Equatable, Sendable {
  case zoomIn
  case sprint(WorldPoint)
  case skid
  case jump(WorldPoint)
  case platformSprint(WorldPoint)
  case zoomOut
  case emergencyDrop(WorldPoint)
  case followPlatform(WorldPoint)
}
/// Pure sequencing: the host acknowledges each Body action before the next.
/// The actor's position and live platform geometry are supplied each time.
public struct ParkourDirector: Sendable {
  public enum Status: Equatable, Sendable { case idle, running, dropping, finished, failed }
  public private(set) var status: Status = .idle
  public private(set) var commands: [ParkourCommand] = []
  public private(set) var position = 0
  public private(set) var awaiting = false
  public private(set) var occupiedPlatform: ParkourPlatform?
  public private(set) var logs: [String] = []
  public init() {}
  public mutating func begin(
    plan: ParkourPlan, capabilities: Set<String>, now: Double,
    trigger: ParkourTrigger, play: Double, energy: Double, cooldownSeconds: Double = 600
  ) -> Bool {
    guard now.isFinite, status != .running, status != .dropping,
      ["zoom.in", "move.sprint", "zoom.out"].allSatisfy(capabilities.contains),
      trigger == .quickAction || energy >= 0.4
    else { return false }
    var result: [ParkourCommand] = [.zoomIn]
    for step in plan.steps {
      switch step {
      case .sprint(_, let to): result.append(.sprint(to))
      case .skid: if capabilities.contains("move.skid") { result.append(.skid) }
      case .jump(_, let to, _):
        guard capabilities.contains("move.jump") else { return false }
        result.append(.jump(to))
      case .platformRun(_, let to, _): result.append(.platformSprint(to))
      }
    }
    result.append(.zoomOut)
    commands = result
    position = 0
    awaiting = false
    status = .running
    occupiedPlatform = nil
    logs.append(
      "parkour start trigger=\(trigger) platforms=\(plan.platforms) seconds=\(plan.estimatedSeconds)"
    )
    return true
  }
  public mutating func next() -> ParkourCommand? {
    guard status == .running, !awaiting, commands.indices.contains(position) else { return nil }
    awaiting = true
    return commands[position]
  }
  public mutating func acknowledge(success: Bool) {
    guard status == .running, awaiting else { return }
    awaiting = false
    if !success {
      status = .failed
      logs.append("parkour action failed")
      return
    }
    position += 1
    if position == commands.count {
      status = .finished
      logs.append("parkour complete")
    }
  }
  public mutating func landed(on platform: ParkourPlatform?) { occupiedPlatform = platform }
  /// Called on window list change. A missing or too-short platform preempts
  /// the route; the returned command asks Body to fall to a legal ground point.
  public mutating func windowChanged(
    foot: WorldPoint, platforms: [ParkourPlatform],
    bodyLength: Double, ground: WorldRect, groundY: Double
  ) -> ParkourCommand? {
    guard status == .running, let current = occupiedPlatform else { return nil }
    let change = ParkourPlatforms.updateOccupancy(
      current: current, foot: foot,
      candidates: platforms, bodyLength: bodyLength, ground: ground)
    if change.mustDrop {
      status = .dropping
      awaiting = false
      occupiedPlatform = nil
      let target = WorldPoint(x: change.foot.x, y: min(ground.maxY, max(ground.minY, groundY)))
      logs.append("parkour platform vanished; emergency drop to \(target)")
      return .emergencyDrop(target)
    }
    occupiedPlatform = platforms.first {
      $0.source == current.source && $0.minX <= change.foot.x && $0.maxX >= change.foot.x
    }
    if change.foot != foot {
      logs.append("parkour platform moved foot=\(change.foot)")
      return .followPlatform(change.foot)
    }
    return nil
  }
  public mutating func dropped() { if status == .dropping { status = .finished } }
}
