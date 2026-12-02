import Core
import Foundation
import Testing

@testable import Mind

@Test func handlingReservationsArePerActorAndRejectInterference() throws {
  let engine = ScriptEngine(
    library: .init(scripts: [], issues: []),
    bounds: .init(minX: 0, minY: 0, maxX: 1000, maxY: 800), automatic: false)
  let caps: Set<String> = ["fear.startle", "eat.in", "eat.loop", "eat.out"]
  let a = MindActor(
    id: "a", capabilities: caps, stateFlags: ["sitting"],
    foot: .init(x: 100, y: 100), bodyLength: 100)
  let b = MindActor(
    id: "b", capabilities: caps, stateFlags: ["sitting"],
    foot: .init(x: 300, y: 100), bodyLength: 100)
  #expect(engine.beginHandling(actor: "a", at: 756.35))
  #expect(engine.beginHandling(actor: "b", at: 765.25))
  #expect(
    !engine.requestStartle(actor: a, refuge: .init(x: 500, y: 200), fearIncrement: 0.5, at: 766))
  #expect(!engine.requestAttention(actor: a, target: b.foot, source: "cursor", at: 766))
  #expect(
    !engine.requestFood(actor: a, treat: 1, target: b.foot, gait: "walk", duration: 2, at: 766))
  #expect(!engine.requestToy(scriptID: "toy_ball", actor: a, at: 766))
  engine.react(.tap("a"), at: 766, actors: [a, b])
  #expect(engine.isHandling(actor: "a") && engine.isHandling(actor: "b"))
  engine.endHandling(actor: "a", lifted: true, at: 767)
  #expect(!engine.isHandling(actor: "a") && engine.isHandling(actor: "b"))
  engine.endHandling(actor: "b", lifted: true, at: 768)
  #expect(!engine.isHandling(actor: "b"))
  #expect(engine.beginHandling(actor: "a", at: 815.235))
  #expect(engine.isHandling(actor: "a"))
  engine.endHandling(actor: "a", lifted: true, at: 817)
  #expect(!engine.isHandling(actor: "a"))
}

@Test func failedActorResetDoesNotResetOtherHandling() {
  let engine = ScriptEngine(
    library: .init(scripts: [], issues: []),
    bounds: .init(minX: 0, minY: 0, maxX: 1000, maxY: 800), automatic: false)
  #expect(engine.beginHandling(actor: "a", at: 0))
  #expect(engine.beginHandling(actor: "b", at: 0))
  engine.resetFailedActor("a", at: 1)
  #expect(!engine.isHandling(actor: "a"))
  #expect(engine.isHandling(actor: "b"))
}

@Test func newSocialCannotReserveActorInHand() {
  let script = ScriptDefinition(
    id: "social", kind: .social,
    cast: ["a": .init(), "b": .init()], score: .init(weight: 1),
    steps: [.init(kind: .wait, value: "timer", actor: "a", durationSec: 1)])
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 1000, maxY: 800)
  let a = MindActor(id: "a", capabilities: [], foot: .init(x: 100, y: 100), bodyLength: 100)
  let b = MindActor(id: "b", capabilities: [], foot: .init(x: 300, y: 100), bodyLength: 100)
  let control = ScriptEngine(
    library: .init(scripts: [script], issues: []), bounds: bounds, automatic: false)
  #expect(
    control.beginSocial(script, cast: ["a": "a", "b": "b"], at: 0, actors: [a, b], pairs: []))
  let engine = ScriptEngine(
    library: .init(scripts: [script], issues: []), bounds: bounds, automatic: false)
  #expect(engine.beginHandling(actor: "a", at: 0))
  #expect(
    !engine.beginSocial(script, cast: ["a": "a", "b": "b"], at: 0, actors: [a, b], pairs: []))
}
