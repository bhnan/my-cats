import Core
import Testing
@testable import Mind

@Test func movingTargetsFinishCurrentGaitBeforeFreshRestart() {
  for _ in ["ball", "lure", "treat"] {
    var gate = MovingTargetGate()
    let old = WorldPoint(x: 100, y: 100), changed = WorldPoint(x: 500, y: 100)
    #expect(gate.update(now: 0, position: old, held: false, moving: true) == .unchanged)
    #expect(gate.update(now: 0.24, position: changed, held: false, moving: true) == .unchanged)
    #expect(gate.update(now: 0.25, position: changed, held: false, moving: true) == .wait)
    #expect(gate.update(now: 1, position: .init(x: 600, y: 100), held: false, moving: true) == .wait)
    #expect(gate.update(now: 3, position: .init(x: 700, y: 100), held: false, moving: true, boundary: true) == .replan)
  }
}
@Test func heldTargetWaitsUntilDroppedWithoutLosingOwnership() {
  var gate = MovingTargetGate()
  let point = WorldPoint(x: 50, y: 80)
  #expect(gate.update(now: 0, position: point, held: false, moving: true) == .unchanged)
  #expect(gate.update(now: 0.1, position: point, held: true, moving: true) == .stop)
  #expect(gate.update(now: 2, position: .init(x: 500, y: 80), held: true, moving: false) == .wait)
  #expect(gate.update(now: 3, position: .init(x: 500, y: 80), held: false, moving: false) == .restart)
}
