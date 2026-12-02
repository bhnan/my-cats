import Core
import RuntimeAdapters
import Testing

private let main = DisplayArea(
  id: 1, frame: .init(minX: 0, minY: 0, maxX: 1000, maxY: 800),
  available: .init(minX: 0, minY: 25, maxX: 1000, maxY: 780), scale: 2)
private let left = DisplayArea(
  id: 2, frame: .init(minX: -1200, minY: 0, maxX: 0, maxY: 900),
  available: .init(minX: -1200, minY: 25, maxX: 0, maxY: 880), scale: 1)

@Test func displayLayoutHandlesSeamsNegativeOriginsAndIndependentScale() {
  let layout = DisplayLayout(displays: [main, left], mainID: 1)
  #expect(layout.display(at: .init(x: -0.1, y: 300))?.id == 2)
  #expect(layout.display(at: .init(x: 0, y: 300), retaining: 2)?.id == 1)
  #expect(layout.display(id: 1)?.scale == 2)
  #expect(layout.display(id: 2)?.scale == 1)
  #expect(layout.display(at: .init(x: -1500, y: 300), retaining: 2)?.id == 2)
  #expect(layout.clamped(.init(x: -40, y: 900), on: 1) == .init(x: 0, y: 780))
}

@Test func screenOwnershipIsIndependentForHeldCatsBallFoodAndWand() {
  let layout = DisplayLayout(displays: [main, left], mainID: 1)
  var membership = DisplayMembership()
  for item in ["lift", "hold", "ball", "food", "wand", "otherCat"] {
    membership.assign(item, to: 1)
  }
  for item in ["lift", "hold", "ball", "food", "wand"] {
    let result = membership.drag(item, pointer: .init(x: -50, y: 400), layout: layout)
    #expect(result?.from == 1 && result?.to == 2)
    #expect(membership.owners[item] == 2)
  }
  #expect(!membership.sameDisplay("lift", "otherCat"))
  #expect(membership.sameDisplay("lift", "hold"))
  #expect(membership.drag("ball", pointer: .init(x: -90, y: 400), layout: layout) == nil)
}

@Test func displayUnplugMigratesOnlyObjectsOnRemovedDisplay() {
  let both = DisplayLayout(displays: [main, left], mainID: 1)
  let remaining = DisplayLayout(displays: [main], mainID: 1)
  var membership = DisplayMembership()
  membership.assign("cat", to: 2)
  membership.assign("ball", to: 2)
  membership.assign("other", to: 1)
  #expect(both.display(id: 2) != nil)
  let changes = membership.reconcile(
    layout: remaining, held: ["cat"], pointer: .init(x: 50, y: 500))
  #expect(changes.count == 2)
  #expect(membership.owners["cat"] == 1)
  #expect(membership.owners["ball"] == 1)
  #expect(membership.owners["other"] == 1)
}

@Test func heldObjectFollowsPointerOnAnotherSurvivingScreenAfterUnplug() {
  let right = DisplayArea(
    id: 3, frame: .init(minX: 1000, minY: 0, maxX: 2000, maxY: 800),
    available: .init(minX: 1000, minY: 30, maxX: 2000, maxY: 780), scale: 2)
  let layout = DisplayLayout(displays: [main, right], mainID: 1)
  var membership = DisplayMembership()
  membership.assign("heldCat", to: 2)
  membership.assign("idleCat", to: 2)
  let changes = membership.reconcile(
    layout: layout, held: ["heldCat"], pointer: .init(x: 1500, y: 400))
  #expect(changes.count == 2)
  #expect(membership.owners["heldCat"] == 3)
  #expect(membership.owners["idleCat"] == 1)
  #expect(!membership.sameDisplay("heldCat", "idleCat"))
}

@Test func unregisteredObjectsCannotBeAssumedToShareScreen() {
  var membership = DisplayMembership()
  membership.assign("cat", to: 1)
  #expect(!membership.sameDisplay("cat", "unregistered"))
  membership.remove("cat")
  #expect(!membership.sameDisplay("cat", "cat"))
}
