import Core
import Testing

@testable import Mind

@Test func clickDurationAndDistance() {
  var g = GestureRecognizer()
  let p = WorldPoint(x: 0, y: 0)
  g.press(id: "cat", point: p, time: 0)
  #expect(g.release(id: "cat", point: WorldPoint(x: 3, y: 4), time: 0.3) == [.tap("cat")])
  g.press(id: "cat", point: p, time: 1)
  #expect(g.release(id: "cat", point: p, time: 1.301).isEmpty)
  g.press(id: "cat", point: p, time: 2)
  #expect(g.release(id: "cat", point: WorldPoint(x: 6, y: 0), time: 2.1).isEmpty)
  g.press(id: "cat", point: p, time: 3)
  _ = g.sample(id: "cat", point: WorldPoint(x: 20, y: 0), time: 3.1, bodyLength: 100)
  #expect(g.release(id: "cat", point: p, time: 3.2).isEmpty)
}
@Test func petNeedsReversalsDistanceAndStopsAfterOneSecond() {
  var g = GestureRecognizer()
  let pts = [0.0, 30.0, 0.0, 30.0]
  var events: [GestureEvent] = []
  for (i, x) in pts.enumerated() {
    events += g.sample(
      id: "cat", point: WorldPoint(x: x, y: 0), time: Double(i) * 0.3, bodyLength: 100)
  }
  #expect(events == [.petStart("cat")])
  #expect(g.sample(id: "cat", point: WorldPoint(x: 30, y: 0), time: 1.8, bodyLength: 100).isEmpty)
  #expect(
    g.sample(id: "cat", point: WorldPoint(x: 30, y: 0), time: 1.9, bodyLength: 100) == [
      .petEnd("cat")
    ])
}
@Test func oneWayMotionAndSlowZigzagDoNotCount() {
  var g = GestureRecognizer()
  var events: [GestureEvent] = []
  for (i, x) in [0.0, 30, 60, 90].enumerated() {
    events += g.sample(
      id: "cat", point: WorldPoint(x: x, y: 0), time: Double(i) * 0.3, bodyLength: 100)
  }
  #expect(events.isEmpty)
  for (i, x) in [0.0, 30, 0, 30].enumerated() {
    events += g.sample(
      id: "other", point: WorldPoint(x: x, y: 0), time: 5 + Double(i) * 0.6, bodyLength: 100)
  }
  #expect(events.isEmpty)
}

@Test func petEndsOneSecondAfterLeavingCat() {
  var g = GestureRecognizer()
  for (i, x) in [0.0, 30, 0, 30].enumerated() {
    _ = g.sample(id: "cat", point: WorldPoint(x: x, y: 0), time: Double(i) * 0.3, bodyLength: 100)
  }
  #expect(g.sample(id: nil, point: WorldPoint(x: 300, y: 0), time: 1.3, bodyLength: 1).isEmpty)
  #expect(
    g.sample(id: nil, point: WorldPoint(x: 300, y: 0), time: 2.0, bodyLength: 1) == [.petEnd("cat")]
  )
}

@Test func pressingEndsPettingImmediately() {
  var recognizer = GestureRecognizer()
  let points: [(Double, Double)] = [(0, 0), (0.1, 40), (0.2, 0), (0.3, 40), (0.4, 0)]
  var events: [GestureEvent] = []
  for (t, x) in points {
    events += recognizer.sample(id: "cat", point: .init(x: x, y: 0), time: t, bodyLength: 100)
  }
  #expect(events.contains(.petStart("cat")))
  #expect(recognizer.stopPetting() == [.petEnd("cat")])
  #expect(recognizer.stopPetting().isEmpty)
}
