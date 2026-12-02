import Core
import PetPackKit

/// Pure conversion between top-left pair-canvas pixels and bottom-left screen points.
/// The caller chooses one scale for the entire scale group.
public struct PairLayout: Equatable, Sendable {
  public let origin: WorldPoint
  public let width: Double
  public let height: Double
  public let scale: Double
  public let mirrored: Bool

  /// Center the canvas as close as possible to the actors' midpoint while keeping
  /// its complete rectangle inside the available area. Failure is explicit.
  public init?(
    canvas: PackSize, scale: Double, midpoint: WorldPoint, bounds: WorldRect, mirrored: Bool
  ) {
    guard canvas.width > 0, canvas.height > 0, scale.isFinite, scale > 0,
      midpoint.x.isFinite, midpoint.y.isFinite
    else { return nil }
    let width = Double(canvas.width) * scale
    let height = Double(canvas.height) * scale
    guard width <= bounds.maxX - bounds.minX, height <= bounds.maxY - bounds.minY else {
      return nil
    }
    self.width = width
    self.height = height
    self.scale = scale
    self.mirrored = mirrored
    origin = WorldPoint(
      x: min(max(midpoint.x - width / 2, bounds.minX), bounds.maxX - width),
      y: min(max(midpoint.y - height / 2, bounds.minY), bounds.maxY - height))
  }
  /// Center the actors' entrance foot points near the current actor midpoint.
  public init?(
    canvas: PackSize, scale: Double, midpoint: WorldPoint, placements: [PairPlacement],
    bounds: WorldRect, mirrored: Bool
  ) {
    guard placements.count == 2, canvas.width > 0, canvas.height > 0, scale.isFinite, scale > 0,
      midpoint.x.isFinite, midpoint.y.isFinite
    else { return nil }
    let width = Double(canvas.width) * scale
    let height = Double(canvas.height) * scale
    guard width <= bounds.maxX - bounds.minX, height <= bounds.maxY - bounds.minY else {
      return nil
    }
    let avgX = placements.map { $0.foot.x }.reduce(0, +) / 2
    let avgY = placements.map { $0.foot.y }.reduce(0, +) / 2
    guard avgX.isFinite, avgY.isFinite else { return nil }
    let dx = mirrored ? width - avgX * scale : avgX * scale
    let dy = height - avgY * scale
    self.origin = WorldPoint(
      x: min(max(midpoint.x - dx, bounds.minX), bounds.maxX - width),
      y: min(max(midpoint.y - dy, bounds.minY), bounds.maxY - height))
    self.width = width
    self.height = height
    self.scale = scale
    self.mirrored = mirrored
  }
  /// Preserve an existing actor's exact position, for joining a sleeping cat.
  public init?(
    canvas: PackSize, scale: Double, anchoredAt world: WorldPoint, anchor: PackPoint,
    bounds: WorldRect, mirrored: Bool
  ) {
    guard canvas.width > 0, canvas.height > 0, scale.isFinite, scale > 0, world.x.isFinite,
      world.y.isFinite,
      anchor.x.isFinite, anchor.y.isFinite
    else { return nil }
    let width = Double(canvas.width) * scale
    let height = Double(canvas.height) * scale
    let x = world.x - (mirrored ? width - anchor.x * scale : anchor.x * scale)
    let y = world.y - height + anchor.y * scale
    guard x >= bounds.minX, y >= bounds.minY, x + width <= bounds.maxX, y + height <= bounds.maxY
    else { return nil }
    self.origin = WorldPoint(x: x, y: y)
    self.width = width
    self.height = height
    self.scale = scale
    self.mirrored = mirrored
  }
  public func position(of point: PackPoint) -> WorldPoint {
    WorldPoint(
      x: origin.x + (mirrored ? width - point.x * scale : point.x * scale),
      y: origin.y + height - point.y * scale)
  }
  public func facing(of placement: PairPlacement) -> PairPlacement.Facing {
    guard mirrored else { return placement.facing }
    switch placement.facing {
    case .left: return .right
    case .right: return .left
    case .front: return .front
    }
  }
}

extension PairLayout {
  /// One shared pair-canvas scale, obtained from the two individual estimates.
  public static func sharedScale(_ factors: [PairScale], displayScales: [String: Double]) -> Double?
  {
    guard factors.count == 2, Set(factors.map(\.character)).count == 2 else { return nil }
    var estimates: [Double] = []
    for factor in factors {
      guard let display = displayScales[factor.character], display.isFinite, display > 0,
        factor.pairToSingle.isFinite, factor.pairToSingle > 0
      else { return nil }
      estimates.append(display * factor.pairToSingle)
    }
    return estimates.reduce(0, +) / Double(estimates.count)
  }
}
