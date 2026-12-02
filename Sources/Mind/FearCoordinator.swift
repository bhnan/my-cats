import Core
import Foundation

/// N5 threat observations use world points and points/second. The coordinator
/// does not inspect input devices or mutate windows; the host supplies samples.
public enum FearThreat: Equatable, Sendable {
  case mouseMotion(point: WorldPoint, speed: Double, enteredMask: Bool)
  case ballPassing(point: WorldPoint, groundSpeed: Double)
  case ballLanding(point: WorldPoint)
  case sprintingCat(point: WorldPoint)
  case ambush(point: WorldPoint)
  case lifted(point: WorldPoint)
  case touchWhileAfraid(point: WorldPoint)
  public var point: WorldPoint {
    switch self {
    case .mouseMotion(let p, _, _), .ballPassing(let p, _), .ballLanding(let p),
      .sprintingCat(let p), .ambush(let p), .lifted(let p), .touchWhileAfraid(let p):
      return p
    }
  }
}
public struct FearParameters: Equatable, Sendable {
  public let sensitivity: Double, petApproachMaxSpeed: Double
  public init(sensitivity: Double, petApproachMaxSpeed: Double) {
    self.sensitivity = sensitivity
    self.petApproachMaxSpeed = petApproachMaxSpeed
  }
}
public enum FearPhase: Equatable, Sendable {
  case calm
  case startled(FearThreat)
  case fleeing(FearThreat, WorldPoint)
  case cowering(FearThreat, WorldPoint)
  case recovering
}
public struct FearCoordinator: Sendable {
  public private(set) var phase: FearPhase = .calm
  private var lastStartle = -Double.infinity
  private var lastMouseStartle = -Double.infinity
  public init() {}
  public static func triggers(
    _ threat: FearThreat, foot: WorldPoint, bodyLength: Double, parameters: FearParameters
  ) -> Bool {
    guard parameters.sensitivity.isFinite, parameters.sensitivity > 0, bodyLength.isFinite,
      bodyLength > 0, foot.x.isFinite, foot.y.isFinite
    else { return false }
    let p = threat.point
    guard p.x.isFinite, p.y.isFinite else { return false }
    let d = hypot(p.x - foot.x, p.y - foot.y) / bodyLength
    switch threat {
    case .mouseMotion(_, let speed, let entered):
      return speed.isFinite && entered && speed > parameters.petApproachMaxSpeed
    case .ballPassing(_, let speed): return speed.isFinite && d <= 1 && speed > 400
    case .ballLanding: return d <= 1.5
    case .sprintingCat: return d <= 2
    case .ambush, .lifted, .touchWhileAfraid: return true
    }
  }
  public func canObserve(
    _ threat: FearThreat, now: Double, foot: WorldPoint,
    bodyLength: Double, parameters: FearParameters
  ) -> Bool {
    guard now.isFinite && now - lastStartle >= 20 else { return false }
    if case .mouseMotion = threat, now - lastMouseStartle < 120 { return false }
    return Self.triggers(threat, foot: foot, bodyLength: bodyLength, parameters: parameters)
  }
  /// A successful trigger returns the exact fear increment for the needs model.
  public mutating func observe(
    _ threat: FearThreat, now: Double, foot: WorldPoint,
    bodyLength: Double, parameters: FearParameters
  ) -> Double? {
    guard canObserve(threat, now: now, foot: foot, bodyLength: bodyLength, parameters: parameters)
    else { return nil }
    lastStartle = now
    if case .mouseMotion = threat { lastMouseStartle = now }
    phase = .startled(threat)
    return 0.5 * parameters.sensitivity
  }
  /// Nearest unused folder is preferred; use its side away from the threat.
  /// Without one, maximize threat distance while avoiding the foreground window.
  public static func hidePoint(
    foot: WorldPoint, threat: WorldPoint, bodyLength: Double, sittingHeight: Double,
    world: WorldSnapshot, occupiedFolders: Set<String>, movementBounds: WorldRect? = nil
  ) -> WorldPoint? {
    guard bodyLength > 0, sittingHeight > 0 else { return nil }
    let available = world.available
    let area =
      movementBounds
      ?? WorldRect(
        minX: min(available.maxX, available.minX + bodyLength / 2),
        minY: available.minY, maxX: max(available.minX, available.maxX - bodyLength / 2),
        maxY: max(available.minY, available.maxY - sittingHeight))
    func clamp(_ p: WorldPoint) -> WorldPoint {
      .init(x: min(area.maxX, max(area.minX, p.x)), y: min(area.maxY, max(area.minY, p.y)))
    }
    func overlap(_ p: WorldPoint) -> Double {
      guard let w = world.frontWindow?.bounds else { return 0 }
      let l = max(p.x - bodyLength / 2, w.minX)
      let r = min(p.x + bodyLength / 2, w.maxX)
      let b = max(p.y, w.minY)
      let t = min(p.y + sittingHeight, w.maxY)
      return max(0, r - l) * max(0, t - b)
    }
    let folders = world.folders.filter { !occupiedFolders.contains($0.id) }.sorted {
      hypot(($0.bounds.minX + $0.bounds.maxX) / 2 - foot.x, $0.bounds.minY - foot.y)
        < hypot(($1.bounds.minX + $1.bounds.maxX) / 2 - foot.x, $1.bounds.minY - foot.y)
    }
    var folderPoints: [WorldPoint] = []
    for folder in folders {
      let center = (folder.bounds.minX + folder.bounds.maxX) / 2
      let x =
        threat.x < center
        ? folder.bounds.maxX + bodyLength / 2 : folder.bounds.minX - bodyLength / 2
      let p = clamp(.init(x: x, y: folder.bounds.minY))
      if (x > center && p.x >= folder.bounds.maxX) || (x < center && p.x <= folder.bounds.minX) {
        folderPoints.append(p)
      }
    }
    // Among equivalent folder choices prefer those not covered by the front window;
    // the input order preserves nearest-first within the same overlap class.
    if let best = folderPoints.enumerated().min(by: {
      let a = overlap($0.element)
      let b = overlap($1.element)
      return a == b ? $0.offset < $1.offset : a < b
    }) {
      return best.element
    }
    let dx = foot.x - threat.x
    let dy = foot.y - threat.y
    let length = hypot(dx, dy)
    let ux = length > 0.001 ? dx / length : 1
    let uy = length > 0.001 ? dy / length : 0
    // Keep the point on the actor's actual walkable ground, away from the threat.
    return clamp(.init(x: foot.x + ux * 4 * bodyLength, y: foot.y + uy * 4 * bodyLength))
  }

  public mutating func startFlee(to point: WorldPoint) -> Bool {
    guard case .startled(let threat) = phase else { return false }
    phase = .fleeing(threat, point)
    return true
  }
  public mutating func arrived(canCower: Bool) -> Bool {
    guard case .fleeing(let threat, let point) = phase else { return false }
    phase = canCower ? .cowering(threat, point) : .recovering
    return true
  }
  public mutating func updateFear(_ fear: Double) -> Bool {
    guard fear.isFinite, fear < 0.3, case .cowering = phase else { return false }
    phase = .recovering
    return true
  }
  public mutating func finishedRecovery() { if phase == .recovering { phase = .calm } }
  public static func mayPet(fear: Double, approachSpeed: Double, parameters: FearParameters) -> Bool
  {
    fear.isFinite && fear <= 0.5 && approachSpeed.isFinite
      && approachSpeed <= parameters.petApproachMaxSpeed
  }
}
