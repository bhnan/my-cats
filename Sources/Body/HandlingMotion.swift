import Core
import Foundation

/// Screen-space handling math; no window, input or animation dependencies.
/// The renderer rotates about the grip after interpolating the anchor.
public struct HandlingMotion: Sendable {
  public enum Mode: Sendable { case lift, hold }
  /// These tentative values are inputs so the host can load them from config.
  public struct Parameters: Codable, Sendable {
    public var angleDegreesPerPointPerSecond: Double
    public var spring: Double
    public var damping: Double
    public init(
      angleDegreesPerPointPerSecond: Double = 0.02, spring: Double = 20, damping: Double = 9
    ) {
      self.angleDegreesPerPointPerSecond = angleDegreesPerPointPerSecond
      self.spring = spring
      self.damping = damping
    }
  }
  public struct Frame: Equatable, Sendable {
    public let foot: WorldPoint
    public let grip: WorldPoint
    public let shadow: WorldPoint
    public let angleDegrees: Double
    public init(foot: WorldPoint, grip: WorldPoint, shadow: WorldPoint, angleDegrees: Double) {
      self.foot = foot
      self.grip = grip
      self.shadow = shadow
      self.angleDegrees = angleDegrees
    }
  }
  private let mode: Mode
  private let parameters: Parameters
  private let startFoot: WorldPoint
  private let gripOffset: WorldPoint
  private let sittingHeight: Double
  private var bounds: WorldRect
  private let startTime: Double
  private let transitionSeconds: Double
  private var lastTime: Double
  private var lastPointer: WorldPoint
  private var angle = 0.0
  private var angularVelocity = 0.0
  /// `gripOffset` is the mirrored, scaled grip relative to the foot, in points.
  public init(
    mode: Mode, foot: WorldPoint, gripOffset: WorldPoint, sittingHeight: Double,
    bounds: WorldRect, pointer: WorldPoint, at time: Double, parameters: Parameters = Parameters(),
    transitionSeconds: Double = 0.5
  ) {
    self.mode = mode
    self.parameters = parameters
    self.transitionSeconds =
      transitionSeconds.isFinite && transitionSeconds > 0 ? transitionSeconds : 0.5
    self.startFoot = foot
    self.gripOffset = gripOffset
    self.sittingHeight = sittingHeight
    self.bounds = bounds
    self.lastPointer = pointer
    self.startTime = time
    self.lastTime = time
  }
  private func clamp(_ p: WorldPoint) -> WorldPoint {
    WorldPoint(
      x: min(bounds.maxX, max(bounds.minX, p.x)), y: min(bounds.maxY, max(bounds.minY, p.y)))
  }
  /// Rebind drag geometry when the active display changes.
  public mutating func updateBounds(_ bounds: WorldRect) { self.bounds = bounds }
  public mutating func advance(pointer: WorldPoint, at time: Double) -> Frame {
    // The held grip follows global pointer coordinates, including across screen
    // edges. Only the ground/shadow and the eventual drop point are clamped.
    let safePointer = pointer
    let dt = max(0, min(0.05, time - lastTime))
    let rawDT = time - lastTime
    let speed = rawDT > 0 ? (safePointer.x - lastPointer.x) / rawDT : 0
    // Tentative parameters; visual calibration is deferred to the scheduled GA.
    let amplitude = mode == .lift ? 1.0 : 0.5
    let targetAngle =
      max(-12, min(12, speed * parameters.angleDegreesPerPointPerSecond)) * amplitude
    angularVelocity +=
      (parameters.spring * (targetAngle - angle) - parameters.damping * angularVelocity) * dt
    angle += angularVelocity * dt
    angle = max(-12, min(12, angle))
    lastPointer = safePointer
    lastTime = max(lastTime, time)
    let t = min(1, max(0, (time - startTime) / transitionSeconds))
    let smooth = t * t * (3 - 2 * t)
    let targetFoot = WorldPoint(x: safePointer.x - gripOffset.x, y: safePointer.y - gripOffset.y)
    let foot = WorldPoint(
      x: startFoot.x + (targetFoot.x - startFoot.x) * smooth,
      y: startFoot.y + (targetFoot.y - startFoot.y) * smooth)
    let grip = WorldPoint(x: foot.x + gripOffset.x, y: foot.y + gripOffset.y)
    let shadow = clamp(WorldPoint(x: safePointer.x, y: safePointer.y - 0.6 * sittingHeight))
    return Frame(foot: foot, grip: grip, shadow: shadow, angleDegrees: angle)
  }
}
