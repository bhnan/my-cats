import Core
import Foundation

/// Pure visibility and hit geometry; Stage draws the resulting buttons.
public struct QuickActionBar: Sendable {
  public struct Button: Equatable, Sendable {
    public let symbol: String
    public let frame: WorldRect
    public let enabled: Bool
  }
  public private(set) var actor: String?
  public private(set) var buttons: [Button] = []
  private var hoverActor: String?
  private var hoverStart: Double?
  private var outsideStart: Double?
  public init() {}
  private func contains(_ rect: WorldRect, _ p: WorldPoint) -> Bool {
    p.x >= rect.minX && p.x <= rect.maxX && p.y >= rect.minY && p.y <= rect.maxY
  }
  /// Host supplies the current alpha-mask hit and its bounds. `suppressed`
  /// includes dragging, handling, parkour and startle.
  public mutating func update(
    now: Double, pointer: WorldPoint, speed: Double, hitActor: String?,
    actorBounds: WorldRect?, symbols: [String], enabled: Bool, suppressed: Bool,
    treatCount: Int, hasBall: Bool, hasWand: Bool, canHold: Bool, hasFood: Bool = true,
    canParkour: Bool = false, interactionBlocked: Bool = false,
    parkourAvailable: Bool = true, ballOut: Bool = false, wandOut: Bool = false
  ) {
    guard enabled, !suppressed, now.isFinite, speed.isFinite else {
      actor = nil
      buttons = []
      hoverActor = nil
      hoverStart = nil
      outsideStart = nil
      return
    }
    if let shown = actor {
      if !hasFood { buttons.removeAll { $0.symbol == "🍗" } }
      let width = Double(buttons.count) * 28
      let left = actorBounds.map { ($0.minX + $0.maxX - width) / 2 }
      let bottom = actorBounds.map { $0.maxY + 8 }
      buttons = buttons.enumerated().map { i, button in
        let frame =
          left.flatMap { x in
            bottom.map { y in
              WorldRect(
                minX: x + Double(i) * 28, minY: y,
                maxX: x + Double(i + 1) * 28, maxY: y + 28)
            }
          } ?? button.frame
        return Button(
          symbol: button.symbol, frame: frame,
          enabled: (!interactionBlocked || ToyQuickToggle.isDismiss(button.symbol, ballOut: ballOut, wandOut: wandOut)) && (button.symbol != "🍗" || treatCount < 3)
            && (button.symbol != "⚡" || parkourAvailable))
      }
      let inBar = buttons.contains { contains($0.frame, pointer) }
      if hitActor == shown || inBar {
        outsideStart = nil
      } else if let start = outsideStart {
        if now - start >= 1 {
          actor = nil
          buttons = []
          outsideStart = nil
        }
      } else {
        outsideStart = now
      }
      if actor != nil { return }
    }
    guard let hitActor, let bounds = actorBounds, speed < 30 else {
      hoverActor = nil
      hoverStart = nil
      return
    }
    if hoverActor != hitActor {
      hoverActor = hitActor
      hoverStart = now
      return
    }
    guard let start = hoverStart, now - start >= 0.5 else { return }
    let visible = symbols.filter { symbol in
      switch symbol {
      case "🍗": return hasFood
      case "🧶": return hasBall
      case "🪶": return hasWand
      case "🤗": return canHold
      case "⚡": return canParkour
      default: return false
      }
    }
    guard !visible.isEmpty else { return }
    let width = Double(visible.count) * 28
    let left = (bounds.minX + bounds.maxX - width) / 2
    let bottom = bounds.maxY + 8
    buttons = visible.enumerated().map { i, symbol in
      let x = left + Double(i) * 28
      return Button(
        symbol: symbol, frame: WorldRect(minX: x, minY: bottom, maxX: x + 28, maxY: bottom + 28),
        enabled: (!interactionBlocked || ToyQuickToggle.isDismiss(symbol, ballOut: ballOut, wandOut: wandOut)) && (symbol != "🍗" || treatCount < 3)
          && (symbol != "⚡" || parkourAvailable))
    }
    actor = hitActor
    outsideStart = nil
  }
  /// Single-click food placement is relative to the actor's facing and is
  /// constrained to the current activity area.
  public static func foodPoint(
    foot: WorldPoint, facing: Facing, bodyLength: Double, bounds: WorldRect
  )
    -> WorldPoint?
  {
    guard bodyLength.isFinite, bodyLength > 0, foot.x.isFinite, foot.y.isFinite else { return nil }
    let sign = facing == .right ? 1.0 : -1.0
    return .init(
      x: min(bounds.maxX, max(bounds.minX, foot.x + sign * 0.8 * bodyLength)),
      y: min(bounds.maxY, max(bounds.minY, foot.y)))
  }
  public func hit(_ point: WorldPoint) -> String? {
    buttons.first { button in
      let cx = (button.frame.minX + button.frame.maxX) / 2
      let cy = (button.frame.minY + button.frame.maxY) / 2
      return button.enabled && hypot(point.x - cx, point.y - cy) <= 14
    }?.symbol
  }
}

/// Host-independent critical-state policy shared by button drawing and clicks.
public enum QuickInteractionPolicy {
  public static func blocked(
    handling: Bool, pendingHandling: Bool, joint: Bool, paused: Bool,
    draggingBall: Bool, parkour: Bool, startled: Bool
  ) -> Bool {
    handling || pendingHandling || joint || paused || draggingBall || parkour || startled
  }
  public static func displayBlocked(interactionBlocked: Bool, clipCapabilities: [String]) -> Bool {
    interactionBlocked
      || clipCapabilities.contains {
        $0.hasPrefix("fear.startle") || $0.hasPrefix("zoom.")
      }
  }
  public static func parkourAvailable(engineAccepts: Bool, eating: Bool, sleeping: Bool) -> Bool {
    engineAccepts && !eating && !sleeping
  }

}
