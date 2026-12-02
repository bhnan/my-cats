import Core
import Foundation
import Testing

@testable import Body

@Test func handlingInterpolatesGripClampsAndProjectsShadow() {
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 500, maxY: 400)
  var motion = HandlingMotion(
    mode: .lift, foot: .init(x: 100, y: 100), gripOffset: .init(x: 10, y: 80), sittingHeight: 100,
    bounds: bounds, pointer: .init(x: 110, y: 180), at: 0)
  let first = motion.advance(pointer: .init(x: 200, y: 200), at: 0)
  #expect(first.foot == .init(x: 100, y: 100))
  let end = motion.advance(pointer: .init(x: 600, y: 500), at: 0.5)
  #expect(end.grip == .init(x: 600, y: 500))
  #expect(end.shadow == .init(x: 500, y: 400))
  #expect(abs(end.angleDegrees) <= 12)
}

@Test func handlingUsesNewBoundsAfterScreenRemoval() {
  var motion = HandlingMotion(
    mode: .lift, foot: .init(x: 100, y: 100), gripOffset: .init(x: 0, y: 50), sittingHeight: 100,
    bounds: .init(minX: 0, minY: 0, maxX: 800, maxY: 600),
    pointer: .init(x: 100, y: 150), at: 0)
  motion.updateBounds(.init(minX: 0, minY: 0, maxX: 300, maxY: 200))
  let frame = motion.advance(pointer: .init(x: 700, y: 500), at: 1)
  #expect(frame.grip == .init(x: 700, y: 500))
  #expect(frame.shadow == .init(x: 300, y: 200))
}

@Test func handlingAtRestProducesAnIdenticalVisualFrame() {
  let pointer = WorldPoint(x: 110, y: 180)
  var motion = HandlingMotion(
    mode: .hold, foot: .init(x: 100, y: 100),
    gripOffset: .init(x: 10, y: 80), sittingHeight: 100,
    bounds: .init(minX: 0, minY: 0, maxX: 500, maxY: 400), pointer: pointer, at: 0)
  let first = motion.advance(pointer: pointer, at: 1)
  let second = motion.advance(pointer: pointer, at: 1.0 + 1.0 / 60)
  #expect(first == second)
}

@Test func gripCatchesPointerWithinOneTenthSecond() {
  var motion = HandlingMotion(
    mode: .lift, foot: .init(x: 100, y: 100),
    gripOffset: .init(x: 0, y: 30), sittingHeight: 100,
    bounds: .init(minX: 0, minY: 0, maxX: 1000, maxY: 1000),
    pointer: .init(x: 300, y: 300), at: 0, transitionSeconds: 0.1)
  let frame = motion.advance(pointer: .init(x: 300, y: 300), at: 0.1)
  #expect(hypot(frame.grip.x - 300, frame.grip.y - 300) < 0.001)
}
