import Core
import CoreVideo
import Foundation
import PetPackKit
import Testing

@testable import Stage

@Test func ballHitUsesCircleNotCanvasSquare() {
  let center = WorldPoint(x: 100, y: 200)
  #expect(ToyHit.circle(point: WorldPoint(x: 130, y: 200), center: center, radius: 30))
  #expect(!ToyHit.circle(point: WorldPoint(x: 129, y: 229), center: center, radius: 30))
  #expect(!ToyHit.circle(point: center, center: center, radius: 0))
}

@Test func hitUsesMirroredBinaryMaskInTopLeftCoordinates() throws {
  var pixel: CVPixelBuffer?
  #expect(
    CVPixelBufferCreate(nil, 2, 2, kCVPixelFormatType_32BGRA, nil, &pixel) == kCVReturnSuccess)
  let buffer = try #require(pixel)
  var alpha = [UInt8](repeating: 0, count: 64 * 64)
  alpha[10 * 64 + 5] = 255
  let mask = AlphaMask(width: 64, height: 64, alpha: alpha)
  let canvas = try JSONDecoder().decode(
    PackSize.self, from: Data("{\"width\":640,\"height\":640}".utf8))
  let anchor = try JSONDecoder().decode(PackPoint.self, from: Data("{\"x\":240,\"y\":480}".utf8))
  let right = StageSprite(
    id: "cat", foot: WorldPoint(x: 400, y: 300), facing: .right, canvas: canvas, anchor: anchor,
    scale: 0.5, frame: buffer, outgoing: nil, blend: 1, mask: mask, label: "")
  let r = right.rect
  #expect(right.hit(WorldPoint(x: r.minX + 5.5 / 64 * r.width, y: r.maxY - 10.5 / 64 * r.height)))
  #expect(!right.hit(WorldPoint(x: r.minX + 30.5 / 64 * r.width, y: r.maxY - 10.5 / 64 * r.height)))
  let left = StageSprite(
    id: "cat", foot: WorldPoint(x: 400, y: 300), facing: .left, canvas: canvas, anchor: anchor,
    scale: 0.5, frame: buffer, outgoing: nil, blend: 1, mask: mask, label: "")
  let l = left.rect
  #expect(
    left.hit(WorldPoint(x: l.minX + (1 - 5.5 / 64) * l.width, y: l.maxY - 10.5 / 64 * l.height)))
  #expect(!left.hit(WorldPoint(x: l.minX + 5.5 / 64 * l.width, y: l.maxY - 10.5 / 64 * l.height)))
}

@Test func selfCheckExercisesMirroredPointsAndTransparentCases() throws {
  var pixel: CVPixelBuffer?
  #expect(
    CVPixelBufferCreate(nil, 2, 2, kCVPixelFormatType_32BGRA, nil, &pixel) == kCVReturnSuccess)
  var alpha = [UInt8](repeating: 0, count: 64 * 64)
  for y in 10..<50 { for x in 10..<45 { alpha[y * 64 + x] = 255 } }
  let canvas = try JSONDecoder().decode(
    PackSize.self, from: Data("{\"width\":640,\"height\":640}".utf8))
  let anchor = try JSONDecoder().decode(PackPoint.self, from: Data("{\"x\":240,\"y\":480}".utf8))
  let sprite = StageSprite(
    id: "cat", foot: WorldPoint(x: 400, y: 300), facing: .right, canvas: canvas, anchor: anchor,
    scale: 0.5, frame: try #require(pixel), outgoing: nil, blend: 1,
    mask: AlphaMask(width: 64, height: 64, alpha: alpha), label: "")
  let observations = HitTestSelfCheck.run(sprite, sittingHeight: 300)
  #expect(observations.count == 10)
  #expect(observations.allSatisfy { $0.expected == $0.actual })
  #expect(observations.filter { $0.name == "body_center" }.allSatisfy { $0.actual })
  #expect(
    observations.filter { $0.name == "canvas_transparent" || $0.name == "outside" }.allSatisfy {
      !$0.actual
    })
}

@Test func turnCrossfadeHasFourSharedTicksAndPreservesPreviousFacing() {
  var tracker = TurnFadeTracker()
  #expect(tracker.advance(to: .right, amount: nil) == nil)
  let frames = [0.25, 0.5, 0.75, 1.0].compactMap { tracker.advance(to: .left, amount: $0) }
  #expect(frames.map(\.amount) == [0.25, 0.5, 0.75, 1])
  #expect(frames.allSatisfy { $0.from == .right })
  #expect(tracker.advance(to: .left, amount: nil) == nil)
  #expect(tracker.advance(to: .right, amount: 0.25)?.amount == 0.25)
}

@Test func asymmetricMirrorAxisKeepsAxisWorldCoordinateStable() throws {
  var pixel: CVPixelBuffer?
  #expect(
    CVPixelBufferCreate(nil, 2, 2, kCVPixelFormatType_32BGRA, nil, &pixel) == kCVReturnSuccess)
  let canvas = try JSONDecoder().decode(
    PackSize.self, from: Data("{\"width\":640,\"height\":640}".utf8))
  let anchor = try JSONDecoder().decode(PackPoint.self, from: Data("{\"x\":344,\"y\":480}".utf8))
  let mask = AlphaMask(width: 64, height: 64, alpha: [UInt8](repeating: 255, count: 4096))
  func sprite(_ face: Facing) -> StageSprite {
    StageSprite(
      id: "cat", foot: WorldPoint(x: 400, y: 300), facing: face, canvas: canvas, anchor: anchor,
      scale: 0.5, frame: pixel!, outgoing: nil, blend: 1, mask: mask, label: "", mirrorAxisX: 334.5)
  }
  let right = sprite(.right)
  let left = sprite(.left)
  #expect(abs((right.rect.minX + 334.5 * 0.5) - (left.rect.minX + (640 - 334.5) * 0.5)) < 0.0001)
  #expect(left.hit(WorldPoint(x: left.rect.midX, y: left.rect.midY)))
}

@Test func pairShadowUsesBothCharacterFeetNotCanvasOrigin() throws {
  var pixel: CVPixelBuffer?
  #expect(
    CVPixelBufferCreate(nil, 2, 2, kCVPixelFormatType_32BGRA, nil, &pixel) == kCVReturnSuccess)
  let canvas = try JSONDecoder().decode(
    PackSize.self, from: Data("{\"width\":640,\"height\":640}".utf8))
  let anchor = try JSONDecoder().decode(PackPoint.self, from: Data("{\"x\":320,\"y\":600}".utf8))
  let mask = AlphaMask(width: 64, height: 64, alpha: [UInt8](repeating: 255, count: 4096))
  func sprite(_ id: String, _ x: Double) -> StageSprite {
    StageSprite(
      id: id, foot: WorldPoint(x: x, y: 200), facing: .right, canvas: canvas, anchor: anchor,
      scale: 0.5, frame: pixel!, outgoing: nil, blend: 1, mask: mask, label: "")
  }
  let first = sprite("first", 400)
  let second = sprite("second", 550)
  let pair = sprite("pair", 150)
  #expect(
    StageShadowOwners.select(sprite: pair, pair: pair, pairShadows: [first, second]).map(\.foot.x)
      == [400, 550])
  #expect(
    StageShadowOwners.select(sprite: first, pair: pair, pairShadows: [first, second]).map(\.foot.x)
      == [400])
  #expect(
    StageShadowOwners.select(sprite: pair, pair: pair, pairShadows: []).map(\.foot.x) == [150])
}

@Test func rotatedHeldSpriteHitsUsingInverseRotationAboutGrip() throws {
  var pixel: CVPixelBuffer?
  #expect(
    CVPixelBufferCreate(nil, 2, 2, kCVPixelFormatType_32BGRA, nil, &pixel) == kCVReturnSuccess)
  let buffer = try #require(pixel)
  var alpha = [UInt8](repeating: 0, count: 64 * 64)
  alpha[20 * 64 + 10] = 255
  let mask = AlphaMask(width: 64, height: 64, alpha: alpha)
  let canvas = try JSONDecoder().decode(
    PackSize.self, from: Data("{\"width\":640,\"height\":640}".utf8))
  let anchor = try JSONDecoder().decode(PackPoint.self, from: Data("{\"x\":320,\"y\":320}".utf8))
  let sprite = StageSprite(
    id: "cat", foot: .init(x: 300, y: 300), facing: .right,
    canvas: canvas, anchor: anchor, scale: 0.5, frame: buffer, outgoing: nil, blend: 1,
    mask: mask, label: "", rotation: .pi / 2, rotationPivot: .init(x: 0, y: 1), frontmost: true)
  let r = sprite.rect
  let original = WorldPoint(x: r.minX + 10.5 / 64 * r.width, y: r.maxY - 20.5 / 64 * r.height)
  let pivot = WorldPoint(x: r.midX, y: r.maxY)
  let rotated = WorldPoint(x: pivot.x - (original.y - pivot.y), y: pivot.y + (original.x - pivot.x))
  #expect(sprite.hit(rotated))
  #expect(!sprite.hit(original))
  #expect(sprite.frontmost)
}

@Test func quickBarBoundsFollowVisibleMaskAndMirroring() throws {
  var pixel: CVPixelBuffer?
  #expect(
    CVPixelBufferCreate(nil, 2, 2, kCVPixelFormatType_32BGRA, nil, &pixel) == kCVReturnSuccess)
  var alpha = [UInt8](repeating: 0, count: 4096)
  for y in 10..<30 { for x in 5..<15 { alpha[y * 64 + x] = 255 } }
  let mask = AlphaMask(width: 64, height: 64, alpha: alpha)
  let canvas = try JSONDecoder().decode(
    PackSize.self, from: Data("{\"width\":640,\"height\":640}".utf8))
  let anchor = try JSONDecoder().decode(PackPoint.self, from: Data("{\"x\":320,\"y\":640}".utf8))
  func sprite(_ facing: Facing) -> StageSprite {
    StageSprite(
      id: "a", foot: .init(x: 400, y: 300), facing: facing, canvas: canvas,
      anchor: anchor, scale: 0.5, frame: pixel!, outgoing: nil, blend: 1, mask: mask, label: "")
  }
  let right = try #require(sprite(.right).visibleMaskBounds)
  let left = try #require(sprite(.left).visibleMaskBounds)
  #expect(right.minX == 265 && right.maxX == 315)
  #expect(left.minX == 485 && left.maxX == 535)
  #expect(right.minY == 470 && right.maxY == 570)
  #expect(left.minY == right.minY && left.maxY == right.maxY)
}

@Test func unchangedSpriteIsNotConfusedWithMovedFadedOrNewPixels() throws {
  var a: CVPixelBuffer?
  var b: CVPixelBuffer?
  #expect(CVPixelBufferCreate(nil, 2, 2, kCVPixelFormatType_32BGRA, nil, &a) == kCVReturnSuccess)
  #expect(CVPixelBufferCreate(nil, 2, 2, kCVPixelFormatType_32BGRA, nil, &b) == kCVReturnSuccess)
  let first = try #require(a)
  let second = try #require(b)
  let mask = AlphaMask(width: 1, height: 1, alpha: [255])
  func sprite(
    foot: WorldPoint = .init(x: 20, y: 20), buffer: CVPixelBuffer,
    blend: Double = 1, facing: Facing = .right, shadowWidth: Double? = nil
  ) -> StageSprite {
    StageSprite(
      id: "cat", foot: foot, facing: facing, canvas: .init(width: 2, height: 2),
      anchor: .init(x: 1, y: 2), scale: 1, frame: buffer, outgoing: nil, blend: blend,
      mask: mask, label: "idle", shadowWidth: shadowWidth)
  }
  let original = sprite(buffer: first)
  #expect(original.hasSameRenderState(as: sprite(buffer: first)))
  #expect(!original.hasSameRenderState(as: sprite(foot: .init(x: 21, y: 20), buffer: first)))
  #expect(!original.hasSameRenderState(as: sprite(buffer: first, blend: 0.5)))
  #expect(!original.hasSameRenderState(as: sprite(buffer: first, facing: .left)))
  #expect(!original.hasSameRenderState(as: sprite(buffer: second)))
  #expect(!original.hasSameRenderState(as: sprite(buffer: first, shadowWidth: 76.8)))
}
