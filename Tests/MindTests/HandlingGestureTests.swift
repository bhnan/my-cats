import Core
import Testing

@testable import Mind

@Test func n4ClickLiftHoldAndLostMouseUp() {
  let origin = WorldPoint(x: 10, y: 10)
  var g = HandlingGesture()
  g.begin(actor: "cat", point: origin, time: 0, jointPlaying: false)
  #expect(
    g.update(point: origin, time: 0.5, buttonDown: false, jointPlaying: false, supportsHold: true)
      == [.tap("cat")])
  g.begin(actor: "cat", point: origin, time: 1, jointPlaying: false)
  #expect(
    g.update(
      point: .init(x: 16, y: 10), time: 1.1, buttonDown: true, jointPlaying: false,
      supportsHold: true) == [.began("cat", .lift)])
  #expect(
    g.update(
      point: .init(x: 25, y: 10), time: 1.2, buttonDown: false, jointPlaying: false,
      supportsHold: true) == [.ended("cat", .lift, .init(x: 25, y: 10))])
  g.begin(actor: "cat", point: origin, time: 2, jointPlaying: false)
  #expect(
    g.update(point: origin, time: 2.5, buttonDown: true, jointPlaying: false, supportsHold: true)
      == [.began("cat", .hold)])
  #expect(g.pause(point: origin) == [.ended("cat", .hold, origin)])
}

@Test func n4JointWaitAndMissingHoldAreSafe() {
  let p = WorldPoint(x: 100, y: 100)
  var g = HandlingGesture()
  g.begin(actor: "a", point: p, time: 0, jointPlaying: true)
  #expect(
    g.update(point: p, time: 1, buttonDown: true, jointPlaying: true, supportsHold: true).isEmpty)
  #expect(
    g.update(point: p, time: 2, buttonDown: true, jointPlaying: false, supportsHold: true) == [
      .began("a", .hold)
    ])
  _ = g.pause(point: p)
  g.begin(actor: "a", point: p, time: 10, jointPlaying: true)
  #expect(
    g.update(point: p, time: 15.01, buttonDown: true, jointPlaying: true, supportsHold: true) == [
      .cancelled("a")
    ])
  g.begin(actor: "b", point: p, time: 20, jointPlaying: false)
  #expect(
    g.update(point: p, time: 20.5, buttonDown: true, jointPlaying: false, supportsHold: false)
      .isEmpty)
  #expect(
    g.update(point: p, time: 21, buttonDown: false, jointPlaying: false, supportsHold: false)
      .isEmpty)
}

@Test func n4JointWaitPreservesEarlyLiftIntent() {
  let p = WorldPoint(x: 100, y: 100)
  var g = HandlingGesture()
  g.begin(actor: "a", point: p, time: 0, jointPlaying: true)
  #expect(
    g.update(
      point: .init(x: 110, y: 100), time: 0.1, buttonDown: true, jointPlaying: true,
      supportsHold: true
    ).isEmpty)
  #expect(
    g.update(
      point: .init(x: 130, y: 100), time: 1, buttonDown: true, jointPlaying: false,
      supportsHold: true) == [.began("a", .lift)])
}
