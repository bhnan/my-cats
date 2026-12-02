import Core
import Testing

@testable import Mind

@Test func treatsClampLimitClaimAndRelease() {
  var store = TreatStore()
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 100, maxY: 100)
  #expect(store.place(.init(x: -2, y: 120), bounds: bounds) == .placed(1, .init(x: 0, y: 100)))
  #expect(store.place(.init(x: 10, y: 10), bounds: bounds) != nil)
  #expect(store.place(.init(x: 20, y: 20), bounds: bounds) != nil)
  #expect(store.place(.init(x: 30, y: 30), bounds: bounds) == nil)
  #expect(store.claim(1, actor: "a") == .claimed(1, "a"))
  #expect(store.claim(1, actor: "b") == nil)
  #expect(store.claim(2, actor: "a") == nil)
  #expect(store.startEating(1, actor: "a", at: 0, duration: 2) == .started(1, "a"))
  #expect(store.advance(to: 1).isEmpty)
  #expect(store.treats[0].scale == 0.5)
  #expect(store.release(actor: "a") == .released(1, "a"))
  #expect(store.treats[0].scale == 1)
  #expect(store.treats[0].owner == nil)
  #expect(store.claim(1, actor: "b") == .claimed(1, "b"))
  #expect(store.startEating(1, actor: "b", at: 2, duration: 2) == .started(1, "b"))
  #expect(store.advance(to: 4) == [.completed(1, "b")])
  #expect(store.advance(to: 5).isEmpty)
  #expect(store.treats.count == 2)
}

@Test func scriptedFoodSlideRequiresOwnerAndClampsToActivityArea() {
  var store = TreatStore()
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 100, maxY: 100)
  _ = store.place(.init(x: 70, y: 30), bounds: bounds)
  _ = store.claim(1, actor: "cat")
  let other = store.move(1, actor: "other", to: .init(x: 90, y: 30), bounds: bounds)
  let owner = store.move(1, actor: "cat", to: .init(x: 150, y: 30), bounds: bounds)
  #expect(!other && owner)
  #expect(store.treats[0].ground == .init(x: 100, y: 30))
}
