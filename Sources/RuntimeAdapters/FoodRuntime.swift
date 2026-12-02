import Core
import CoreVideo
import Foundation
import Mind
import PetPackKit
import Stage

/// Runtime representation of a nonphysical food package. All image decoding is
/// done once; simulation state remains in the platform-independent TreatStore.
@MainActor public final class FoodRuntime {
  public let package: ToyPackage
  public var store = TreatStore()
  private var completedTreats: Set<Int> = []
  private let pixels: CVPixelBuffer
  private let canvas: PackSize
  private let imageAnchor: PackPoint
  private let foregroundWidth: Double
  private let hitMask: AlphaMask
  /// The installed user pack takes priority over the bundled default. Missing
  /// or invalid packages are never silently synthesized.
  public static func locate(in roots: [URL]) -> URL? {
    roots.map { $0.appendingPathComponent("food_treat.toy", isDirectory: true) }.first { url in
      var isDirectory: ObjCBool = false
      return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
        && isDirectory.boolValue
    }
  }
  public init(packageRoot: URL) throws {
    _ = try PackageValidator.validate(at: packageRoot)
    let package = try PackCodec.readToy(
      Data(contentsOf: packageRoot.appendingPathComponent("toy.json"))
    ).value
    guard package.type == .food else { throw PackValidationError("type", "expected food") }
    let raw = try RasterImage.readPNG(packageRoot.appendingPathComponent(package.image))
    let factor = min(1, 512 / Double(max(raw.width, raw.height)))
    let image = try raw.resized(
      width: max(1, Int(Double(raw.width) * factor)),
      height: max(1, Int(Double(raw.height) * factor)))
    var left = image.width
    var right = -1
    var bottom = -1
    for y in 0..<image.height {
      for x in 0..<image.width where image.bgra[(y * image.width + x) * 4 + 3] >= 128 {
        left = min(left, x)
        right = max(right, x)
        bottom = max(bottom, y)
      }
    }
    guard right >= left, bottom >= 0 else {
      throw PackValidationError("image", "food foreground is empty")
    }
    var buffer: CVPixelBuffer?
    let attrs = [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary
    guard
      CVPixelBufferCreate(
        kCFAllocatorDefault, image.width, image.height, kCVPixelFormatType_32BGRA, attrs, &buffer)
        == kCVReturnSuccess,
      let buffer
    else { throw PackValidationError("image", "cannot allocate food pixel buffer") }
    CVPixelBufferLockBaseAddress(buffer, [])
    guard let destination = CVPixelBufferGetBaseAddress(buffer) else {
      CVPixelBufferUnlockBaseAddress(buffer, [])
      throw PackValidationError("image", "food pixel memory unavailable")
    }
    let stride = CVPixelBufferGetBytesPerRow(buffer)
    image.bgra.withUnsafeBytes { bytes in
      guard let source = bytes.baseAddress else { return }
      for y in 0..<image.height {
        memcpy(
          destination.advanced(by: y * stride), source.advanced(by: y * image.width * 4),
          image.width * 4)
      }
    }
    CVPixelBufferUnlockBaseAddress(buffer, [])
    self.package = package
    pixels = buffer
    canvas = PackSize(width: image.width, height: image.height)
    foregroundWidth = Double(right - left + 1)
    imageAnchor = PackPoint(x: Double(left + right + 1) / 2, y: Double(bottom + 1))
    var alpha = [UInt8](repeating: 0, count: 64 * 64)
    for y in 0..<image.height {
      for x in 0..<image.width where image.bgra[(y * image.width + x) * 4 + 3] >= 128 {
        alpha[min(63, y * 64 / image.height) * 64 + min(63, x * 64 / image.width)] = 255
      }
    }
    hitMask = AlphaMask(width: 64, height: 64, alpha: alpha)
  }
  /// Collect all completions before any actor consumes its individual result.
  public func advance(to now: Double) -> [TreatStore.Event] {
    let events = store.advance(to: now)
    for event in events {
      if case .completed(let id, _) = event { completedTreats.insert(id) }
    }
    return events
  }
  public func takeCompletion(treat: Int) -> Bool {
    completedTreats.remove(treat) != nil
  }
  public func sprites(bodyLength: Double) -> [StageSprite] {
    guard bodyLength.isFinite, bodyLength > 0, let size = package.displaySizeBodies else {
      return []
    }
    let emptyMask = AlphaMask(width: 64, height: 64, alpha: [UInt8](repeating: 0, count: 4096))
    return store.treats.filter { $0.scale > 0 }.map { treat in
      StageSprite(
        id: "food.\(treat.id)", foot: treat.ground, facing: .right, canvas: canvas,
        anchor: imageAnchor,
        scale: (treat.bodyLength ?? bodyLength) * size * treat.scale / foregroundWidth,
        frame: pixels, outgoing: nil, blend: 1,
        mask: store.isBeingEaten(treat.id) ? emptyMask : hitMask, label: "food",
        groundFoot: treat.ground, shadowScale: treat.scale * foregroundWidth / Double(canvas.width),
        frontmost: treat.beingDragged)
    }
  }
}
