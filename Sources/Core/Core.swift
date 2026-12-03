import Foundation

/// Screen coordinates in points, origin at the bottom-left of the main screen.
public struct WorldPoint: Codable, Equatable, Sendable {
  public var x: Double
  public var y: Double
  public init(x: Double, y: Double) {
    self.x = x
    self.y = y
  }
}
public struct WorldRect: Equatable, Sendable {
  public var minX: Double
  public var minY: Double
  public var maxX: Double
  public var maxY: Double
  public init(minX: Double, minY: Double, maxX: Double, maxY: Double) {
    self.minX = minX
    self.minY = minY
    self.maxX = maxX
    self.maxY = maxY
  }
  public func contains(_ p: WorldPoint) -> Bool {
    p.x >= minX && p.x <= maxX && p.y >= minY && p.y <= maxY
  }
  public var area: Double { max(0, maxX - minX) * max(0, maxY - minY) }
  public func intersectionArea(_ other: WorldRect) -> Double {
    max(0, min(maxX, other.maxX) - max(minX, other.minX))
      * max(0, min(maxY, other.maxY) - max(minY, other.minY))
  }
  public func offsetBy(x: Double, y: Double) -> WorldRect {
    WorldRect(minX: minX + x, minY: minY + y, maxX: maxX + x, maxY: maxY + y)
  }
}
public enum Facing: String, Equatable, Sendable { case left, right }
public enum BodyCommand: Equatable, Sendable {
  case play(character: String, clip: String)
  case move(character: String, destination: WorldPoint)
}
public enum StageEvent: Equatable, Sendable {
  case hover(character: String, inside: Bool)
  case click(character: String)
  case doubleClick(character: String)
  case pointerDown(character: String, point: WorldPoint, time: Double)
  case pointerUp(character: String?, point: WorldPoint, time: Double)
  case pointerMove(character: String?, point: WorldPoint, time: Double)
}
public struct FrameReference: Equatable, Sendable {
  public let clip: String
  public let segment: String
  public let frame: Int
  public let maskFrame: Int
  public init(clip: String, segment: String, frame: Int, maskFrame: Int) {
    self.clip = clip
    self.segment = segment
    self.frame = frame
    self.maskFrame = maskFrame
  }
}
public struct CharacterPresentation: Equatable, Sendable {
  public let id: String
  public let foot: WorldPoint
  public let facing: Facing
  public let frame: FrameReference
  public init(id: String, foot: WorldPoint, facing: Facing, frame: FrameReference) {
    self.id = id
    self.foot = foot
    self.facing = facing
    self.frame = frame
  }
}
/// The Body produces presentation commands without knowing a renderer.
@MainActor public protocol StageSurface: AnyObject {
  func present(_ characters: [CharacterPresentation]) throws
  func handle(_ event: StageEvent)
}

/// Platform-neutral view and arrival estimate used by social planning.
/// A host adapter supplies these values from Body; Mind never imports Body or Stage.
@MainActor public protocol SocialCharacterView {
  var socialID: String { get }
  var socialFoot: WorldPoint { get }
  var socialFacing: Facing { get }
  var socialPose: String { get }
  var socialBounds: WorldRect { get }
  var socialScale: Double { get }
  var socialBodyLength: Double { get }
  func estimatedArrivalSeconds(to point: WorldPoint) throws -> Double
  func estimatedFolderArrivalSeconds(to point: WorldPoint, available: WorldRect, sleeping: Bool) throws -> Double
}
extension SocialCharacterView {
  public func estimatedFolderArrivalSeconds(to point: WorldPoint, available: WorldRect, sleeping: Bool) throws -> Double {
    try estimatedArrivalSeconds(to: point)
  }
}

/// Read-only toy physics snapshot exposed to decision logic, in screen points.
public struct ToyTargetSnapshot: Equatable, Sendable {
  public let position: WorldPoint
  public let velocity: WorldPoint
  public let radius: Double
  public let gravity: Double
  /// Non-nil for a ground-plane toy; position remains its rendered center.
  public let groundPosition: WorldPoint?
  public let height: Double
  public let verticalVelocity: Double
  public init(
    position: WorldPoint, velocity: WorldPoint, radius: Double, gravity: Double,
    groundPosition: WorldPoint? = nil, height: Double = 0, verticalVelocity: Double = 0
  ) {
    self.position = position
    self.velocity = velocity
    self.radius = radius
    self.gravity = gravity
    self.groundPosition = groundPosition
    self.height = height
    self.verticalVelocity = verticalVelocity
  }
}
@MainActor public protocol ToyObservationSource {
  func observedToy(_ name: String) -> ToyTargetSnapshot?
  func consumeToyContact(actor: String) -> Bool
}

/// Platform-neutral Body command port for behavior coordinators.
@MainActor public protocol CharacterBodyControl: SocialCharacterView {
  var isMoving: Bool { get }
  func stopMotion() throws
  func stopMotionAtGaitPose() throws
  func move(to point: WorldPoint, retarget: Bool) throws
  func strikePreparationSeconds(clipID: String) throws -> Double
  func face(_ direction: Facing) throws
  func play(_ clipID: String) throws
}

public extension CharacterBodyControl {
  func stopMotionAtGaitPose() throws { try stopMotion() }
}

/// Stage/physics attack commands consumed by the behavior coordinator.
@MainActor public protocol ToyAttackSink {
  func beginToyAttack(actor: String, clipID: String, direction: String, token: Int)
  func endToyAttack(actor: String)
}
