import Core
import Foundation

public struct ParkourParameters: Equatable, Sendable {
  public var sprintBodiesPerSecond: Double = 3.5
  public var maxHorizontalBodies: Double = 4
  public var maxUpSittingHeights: Double = 2.5
  public var maxSlope: Double = tan(35 * .pi / 180)
  public var minimumDuration: Double = 10
  public var maximumDuration: Double = 30
  public var skidSeconds: Double = 1.5
  public var jumpTransitionSeconds: Double = 2.2
  public var startEndSeconds: Double = 4
  public init() {}
}
public enum ParkourStep: Equatable, Sendable {
  case sprint(from: WorldPoint, to: WorldPoint)
  case skid(at: WorldPoint)
  case jump(from: WorldPoint, to: WorldPoint, platform: ParkourPlatform.Source?)
  case platformRun(from: WorldPoint, to: WorldPoint, platform: ParkourPlatform.Source)
}
public struct ParkourPlan: Equatable, Sendable {
  public let steps: [ParkourStep]
  public let estimatedSeconds: Double
  /// Single authored sequence for estimation and execution, including the
  /// initial turn, safe skid and the end-of-run skid.
  public func instructions(startFacing: Facing, canSkid: Bool) -> [ParkourInstruction] {
    var result: [ParkourInstruction] = [.play("zoom.in")]
    var facing = startFacing
    var didSkid = false
    for step in steps {
      switch step {
      case .sprint(let from, let to), .platformRun(let from, let to, _):
        let next: Facing = to.x < from.x ? .left : .right
        if next != facing && canSkid && !didSkid { result.append(.play("move.skid")) }
        result.append(.sprint(to))
        facing = next
        didSkid = false
      case .skid:
        if canSkid {
          result.append(.play("move.skid"))
          didSkid = true
        }
      case .jump(_, let to, _):
        result.append(.jump(to))
        didSkid = false
      }
    }
    if canSkid && !didSkid { result.append(.play("move.skid")) }
    result.append(.play("zoom.out"))
    return result
  }
  public var platforms: [ParkourPlatform.Source] {
    steps.compactMap { step in
      switch step {
      case .jump(_, _, let p): return p
      case .platformRun(_, _, let p): return p
      default: return nil
      }
    }
  }
}
public enum ParkourPlanner {
  private static func intersects(_ a: WorldPoint, _ b: WorldPoint, _ r: WorldRect) -> Bool {
    var lo = 0.0
    var hi = 1.0
    let dx = b.x - a.x
    let dy = b.y - a.y
    for (p, q) in [
      (-dx, a.x - r.minX), (dx, r.maxX - a.x),
      (-dy, a.y - r.minY), (dy, r.maxY - a.y),
    ] {
      if p == 0 {
        if q < 0 { return false }
        continue
      }
      let t = q / p
      if p < 0 { lo = max(lo, t) } else { hi = min(hi, t) }
      if lo > hi { return false }
    }
    return true
  }
  private static func safeLine(_ a: WorldPoint, _ b: WorldPoint, avoiding: [WorldRect]) -> Bool {
    avoiding.allSatisfy { !intersects(a, b, $0) }
  }
  private static func safeJump(_ arc: ParkourArc, avoiding: [WorldRect], within area: WorldRect)
    -> Bool
  {
    let points = (0...48).map { arc.point(at: Double($0) / 48) }
    return points.allSatisfy(area.contains)
      && zip(points, points.dropFirst()).allSatisfy { safeLine($0, $1, avoiding: avoiding) }
  }
  /// The caller supplies already expanded held-cat exclusion rectangles.
  /// Infeasible geometry returns nil rather than silently crossing a cat.
  public static func plan(
    from start: WorldPoint, area: WorldRect, bodyLength: Double, sittingHeight: Double,
    platforms: [ParkourPlatform], heldExclusions: [WorldRect], canJump: Bool, canSkid: Bool,
    parameters p: ParkourParameters = .init(),
    estimate: ((ParkourPlan) -> Double?)? = nil
  ) -> ParkourPlan? {
    guard area.contains(start), bodyLength.isFinite, bodyLength > 0, sittingHeight.isFinite,
      sittingHeight > 0, p.sprintBodiesPerSecond > 0
    else { return nil }
    let speed = p.sprintBodiesPerSecond * bodyLength
    let rise = p.maxUpSittingHeights * sittingHeight
    var steps: [ParkourStep] = []
    var current = start
    var seconds = p.startEndSeconds
    func addSprint(_ target: WorldPoint) -> Bool {
      guard area.contains(target),
        abs(target.y - current.y) <= abs(target.x - current.x) * p.maxSlope,
        safeLine(current, target, avoiding: heldExclusions), abs(target.x - current.x) > 1
      else { return false }
      let before = current
      steps.append(.sprint(from: before, to: target))
      seconds += hypot(target.x - before.x, target.y - before.y) / speed
      current = target
      return true
    }
    let ordered = platforms.enumerated().sorted {
      if $0.element.isFrontWindow != $1.element.isFrontWindow { return !$0.element.isFrontWindow }
      return $0.offset < $1.offset
    }.map(\.element)
    if canJump {
      for platform in ordered {
        guard abs(platform.y - start.y) <= rise else { continue }
        let landingX = min(platform.maxX, max(platform.minX, start.x))
        let landing = WorldPoint(x: landingX, y: platform.y)
        guard area.contains(landing),
          abs(landing.x - start.x) <= p.maxHorizontalBodies * bodyLength,
          safeJump(
            ParkourArc(from: start, to: landing, maxRise: rise), avoiding: heldExclusions,
            within: area)
        else { continue }
        let down = WorldPoint(x: landing.x, y: start.y)
        guard
          safeJump(
            ParkourArc(from: landing, to: down, maxRise: rise), avoiding: heldExclusions,
            within: area)
        else { continue }
        steps.append(.jump(from: current, to: landing, platform: platform.source))
        seconds += p.jumpTransitionSeconds + max(0.5, abs(landing.x - current.x) / speed)
        current = landing
        if platform.length >= 3 * bodyLength {
          let destX =
            landing.x < (platform.minX + platform.maxX) / 2
            ? platform.maxX - bodyLength / 2 : platform.minX + bodyLength / 2
          let target = WorldPoint(x: destX, y: platform.y)
          if abs(destX - current.x) >= 1 && abs(destX - current.x) <= platform.length - bodyLength
            && safeLine(current, target, avoiding: heldExclusions)
            && safeJump(
              ParkourArc(from: target, to: .init(x: target.x, y: start.y), maxRise: rise),
              avoiding: heldExclusions, within: area)
          {
            steps.append(.platformRun(from: current, to: target, platform: platform.source))
            seconds += abs(target.x - current.x) / speed
            current = target
          }
        }
        let end = WorldPoint(x: current.x, y: start.y)
        steps.append(.jump(from: current, to: end, platform: nil))
        seconds += p.jumpTransitionSeconds + 0.5
        current = end
        break
      }
    }
    // Alternate horizontal legs; never issue an unsafe line or invalid slope.
    var chooseRight = current.x < (area.minX + area.maxX) / 2
    while steps.count < 8 && (steps.count < 4 || seconds < p.minimumDuration) {
      let edge = chooseRight ? area.maxX : area.minX
      let target = WorldPoint(x: edge, y: current.y)
      if canSkid && !steps.isEmpty && steps.count < 7 {
        steps.append(.skid(at: current))
        seconds += p.skidSeconds
      }
      if !addSprint(target) {
        let opposite = WorldPoint(x: chooseRight ? area.minX : area.maxX, y: current.y)
        if !addSprint(opposite) { break }
      }
      chooseRight.toggle()
    }
    guard (4...8).contains(steps.count) else { return nil }
    if let estimate {
      // Only truncate at a ground endpoint; never strand a cat on a platform.
      while steps.count >= 4 {
        var onPlatform = false
        for step in steps {
          if case .jump(_, _, let platform) = step { onPlatform = platform != nil }
        }
        if !onPlatform {
          let candidate = ParkourPlan(steps: steps, estimatedSeconds: 0)
          if let actual = estimate(candidate), actual.isFinite,
            actual >= p.minimumDuration && actual <= p.maximumDuration
          {
            return ParkourPlan(steps: steps, estimatedSeconds: actual)
          }
        }
        steps.removeLast()
      }
      return nil
    }
    guard seconds >= p.minimumDuration, seconds <= p.maximumDuration else { return nil }
    return ParkourPlan(steps: steps, estimatedSeconds: seconds)
  }
}
