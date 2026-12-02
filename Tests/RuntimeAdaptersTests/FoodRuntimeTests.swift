import Core
import Foundation
import PetPackKit
import Testing

@testable import RuntimeAdapters

@Test @MainActor func foodRuntimeUsesGroundDepthAndVisibleBodyRelativeSize() throws {
  let fm = FileManager.default
  let root = fm.temporaryDirectory.appendingPathComponent("mycats-food-render-\(UUID().uuidString)")
  try fm.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? fm.removeItem(at: root) }
  let w = 512
  var pixels = [UInt8](repeating: 0, count: w * w * 4)
  for i in 0..<(w * w) {
    pixels[i * 4] = 64
    pixels[i * 4 + 1] = 177
    pixels[i * 4 + 3] = 255
  }
  for y in 200..<300 {
    for x in 200..<300 {
      let i = (y * w + x) * 4
      pixels[i] = 40
      pixels[i + 1] = 70
      pixels[i + 2] = 150
    }
  }
  let input = root.appendingPathComponent("food_treat.png")
  try RasterImage(width: w, height: w, bgra: pixels).writePNG(input)
  let pkg = try ToyCompiler.compile(input: input, outputRoot: root)
  let runtime = try FoodRuntime(packageRoot: pkg)
  let ground = WorldPoint(x: 150, y: 70)
  _ = runtime.store.place(ground, bounds: .init(minX: 0, minY: 0, maxX: 500, maxY: 500))
  let sprite = try #require(runtime.sprites(bodyLength: 100).first)
  let visible = try #require(sprite.visibleMaskBounds)
  #expect(sprite.hit(.init(x: (visible.minX + visible.maxX) / 2, y: (visible.minY + visible.maxY) / 2)))
  #expect(sprite.groundFoot == ground && sprite.foot == ground)
  #expect(abs(sprite.scale * 100 - 18) < 0.05)
  #expect(sprite.castsShadow)
  _ = runtime.store.place(
    .init(x: 100, y: 100),
    bounds: .init(minX: 0, minY: 0, maxX: 500, maxY: 500), bodyLength: 150, dragging: true)
  let dragged = try #require(runtime.sprites(bodyLength: 100).last)
  #expect(abs(dragged.scale * 100 - 27) < 0.05)
  #expect(dragged.frontmost)
  _ = runtime.store.claim(1, actor: "a")
  _ = runtime.store.startEating(1, actor: "a", at: 0, duration: 3)
  #expect(runtime.sprites(bodyLength: 100).first?.visibleMaskBounds == nil)
}

@Test @MainActor func foodLookupPrefersInstalledAndMissingDisables() throws {
  let fm = FileManager.default
  let base = fm.temporaryDirectory.appendingPathComponent("mycats-food-lookup-\(UUID().uuidString)")
  defer { try? fm.removeItem(at: base) }
  let user = base.appendingPathComponent("user")
  let builtin = base.appendingPathComponent("builtin")
  #expect(FoodRuntime.locate(in: [user, builtin]) == nil)
  let packaged = builtin.appendingPathComponent("food_treat.toy")
  try fm.createDirectory(at: packaged, withIntermediateDirectories: true)
  #expect(FoodRuntime.locate(in: [user, builtin])?.path == packaged.path)
  let installed = user.appendingPathComponent("food_treat.toy")
  try fm.createDirectory(at: installed, withIntermediateDirectories: true)
  #expect(FoodRuntime.locate(in: [user, builtin])?.path == installed.path)
}

@Test @MainActor func simultaneousFoodCompletionsRemainIndividuallyObservable() throws {
  let fm = FileManager.default
  let root = fm.temporaryDirectory.appendingPathComponent(
    "mycats-food-completion-\(UUID().uuidString)")
  try fm.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? fm.removeItem(at: root) }
  let w = 512
  var pixels = [UInt8](repeating: 0, count: w * w * 4)
  for i in 0..<(w * w) {
    pixels[i * 4] = 64
    pixels[i * 4 + 1] = 177
    pixels[i * 4 + 3] = 255
  }
  for y in 200..<300 {
    for x in 200..<300 {
      let i = (y * w + x) * 4
      pixels[i] = 40
      pixels[i + 1] = 70
      pixels[i + 2] = 150
    }
  }
  let input = root.appendingPathComponent("food_treat.png")
  try RasterImage(width: w, height: w, bgra: pixels).writePNG(input)
  let runtime = try FoodRuntime(packageRoot: ToyCompiler.compile(input: input, outputRoot: root))
  let bounds = WorldRect(minX: 0, minY: 0, maxX: 500, maxY: 500)
  _ = runtime.store.place(.init(x: 100, y: 100), bounds: bounds)
  _ = runtime.store.place(.init(x: 200, y: 100), bounds: bounds)
  _ = runtime.store.claim(1, actor: "a")
  _ = runtime.store.claim(2, actor: "b")
  _ = runtime.store.startEating(1, actor: "a", at: 0, duration: 2)
  _ = runtime.store.startEating(2, actor: "b", at: 0, duration: 2)
  #expect(runtime.advance(to: 2).count == 2)
  #expect(runtime.takeCompletion(treat: 2))
  #expect(runtime.takeCompletion(treat: 1))
  #expect(!runtime.takeCompletion(treat: 1))
}
