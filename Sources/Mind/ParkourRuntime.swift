import Core
import Foundation

/// UI-independent execution state for one reserved parkour route.
public struct ParkourRuntime: Sendable {
  public struct Jump: Sendable {
    public let token: Int
    public let target: WorldPoint
    public let started: Bool
    public init(token: Int, target: WorldPoint, started: Bool) {
      self.token = token
      self.target = target
      self.started = started
    }
  }
  public enum Effect: Equatable, Sendable {
    case none
    case finished(recovery: Bool)
    case abandoned
    case frontmost(Bool)
    case emergency(String)
  }
  public var director: ParkourDirector
  public let plan: ParkourPlan
  public let groundY: Double
  public let requestedAt: Double
  public var started = false
  public var dropping = false
  public var pendingLanding: (point: WorldPoint, source: ParkourPlatform.Source?)?
  private var observedJumpToken: Int?
  private var jumpIndex = 0
  public init(director: ParkourDirector, plan: ParkourPlan, groundY: Double, requestedAt: Double) {
    self.director = director
    self.plan = plan
    self.groundY = groundY
    self.requestedAt = requestedAt
  }
  public mutating func advance(
    now: Double, actor: String, reservation: String?, moving: Bool,
    jump: Jump?, platforms: [ParkourPlatform]
  ) -> Effect {
    if dropping { return moving ? .none : .finished(recovery: true) }
    if reservation == "__parkour_" + actor { started = true }
    if started && reservation != "__parkour_" + actor { return .finished(recovery: false) }
    if !started && now - requestedAt > 60 { return .abandoned }
    if let jump, jump.token != observedJumpToken {
      let destinations = plan.steps.compactMap { step -> (WorldPoint, ParkourPlatform.Source?)? in
        if case .jump(_, let to, let source) = step { return (to, source) }
        return nil
      }
      guard destinations.indices.contains(jumpIndex), destinations[jumpIndex].0 == jump.target
      else {
        return .emergency("unexpected jump target")
      }
      pendingLanding = (jump.target, destinations[jumpIndex].1)
      jumpIndex += 1
      observedJumpToken = jump.token
    }
    if let jump, jump.started, pendingLanding != nil {
      director.landed(on: nil)
      if let landing = pendingLanding, !moving {
        if let source = landing.source {
          guard let platform = platforms.first(where: { $0.source == source }) else {
            return .emergency("landing platform disappeared")
          }
          director.landed(on: platform)
          pendingLanding = nil
          if case .window = source { return .frontmost(true) }
          return .frontmost(false)
        }
        pendingLanding = nil
      }
      return .frontmost(false)
    }
    return .none
  }
  public func landingPlatformMissing(_ platforms: [ParkourPlatform]) -> Bool {
    guard let landing = pendingLanding, let source = landing.source else { return false }
    return !platforms.contains {
      $0.source == source && abs($0.y - landing.point.y) < 1
        && landing.point.x >= $0.minX && landing.point.x <= $0.maxX
    }
  }
  public enum WorldEffect: Equatable, Sendable {
    case none
    case follow(WorldPoint)
    case emergency(String)
  }
  public mutating func worldChanged(
    foot: WorldPoint, platforms: [ParkourPlatform],
    bodyLength: Double, ground: WorldRect
  ) -> WorldEffect {
    if landingPlatformMissing(platforms) {
      return .emergency("target platform moved or disappeared")
    }
    guard
      let command = director.windowChanged(
        foot: foot, platforms: platforms,
        bodyLength: bodyLength, ground: ground, groundY: groundY)
    else { return .none }
    switch command {
    case .followPlatform(let foot): return .follow(foot)
    case .emergencyDrop: return .emergency("platform disappeared")
    default: return .none
    }
  }
  public func emergencyTarget(foot: WorldPoint, bounds: WorldRect) -> WorldPoint {
    WorldPoint(x: foot.x, y: max(bounds.minY, min(foot.y, groundY)))
  }

}
