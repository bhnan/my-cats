import Foundation
import Testing

@testable import PetPackKit

@Test func compilesBallAndRecordsPhysicalDefaults() throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(
    "mycats-toy-\(UUID().uuidString)")
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let w = 512
  let h = 512
  var bytes = [UInt8](repeating: 0, count: w * h * 4)
  for i in 0..<(w * h) {
    bytes[i * 4] = 64
    bytes[i * 4 + 1] = 177
    bytes[i * 4 + 2] = 0
    bytes[i * 4 + 3] = 255
  }
  for y in 200..<300 {
    for x in 200..<300 {
      let p = (y * w + x) * 4
      bytes[p] = 80
      bytes[p + 1] = 90
      bytes[p + 2] = 130
    }
  }
  let input = root.appendingPathComponent("toy_yarn_ball.png")
  try RasterImage(width: w, height: h, bgra: bytes).writePNG(input)
  let out = try ToyCompiler.compile(input: input, outputRoot: root)
  let package = try PackCodec.readToy(Data(contentsOf: out.appendingPathComponent("toy.json")))
    .value
  #expect(package.type == .ball)
  #expect(package.collision?.kind == .circle)
  #expect(package.anchors == nil)
  #expect(package.physics?.density == 1)
  #expect(package.physics?.rollingResistance == 0.02)
  #expect(FileManager.default.fileExists(atPath: out.appendingPathComponent("report.html").path))
}

@Test func foodPackageHasTransparentImageAndNoPhysics() throws {
  let fm = FileManager.default
  let root = fm.temporaryDirectory.appendingPathComponent("mycats-food-\(UUID().uuidString)")
  try fm.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? fm.removeItem(at: root) }
  let w = 512
  var bytes = [UInt8](repeating: 0, count: w * w * 4)
  for i in 0..<(w * w) {
    bytes[i * 4] = 64
    bytes[i * 4 + 1] = 177
    bytes[i * 4 + 3] = 255
  }
  for y in 200..<300 {
    for x in 200..<300 {
      let i = (y * w + x) * 4
      bytes[i] = 40
      bytes[i + 1] = 70
      bytes[i + 2] = 150
    }
  }
  let input = root.appendingPathComponent("food_treat.png")
  try RasterImage(width: w, height: w, bgra: bytes).writePNG(input)
  let out = try ToyCompiler.compile(input: input, outputRoot: root)
  let data = try Data(contentsOf: out.appendingPathComponent("toy.json"))
  let pkg = try PackCodec.readToy(data).value
  #expect(pkg.type == .food && pkg.displaySizeBodies == 0.18)
  #expect(pkg.bodyType == nil && pkg.collision == nil && pkg.physics == nil && pkg.anchors == nil)
  let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
  #expect(json["bodyType"] == nil && json["collision"] == nil && json["physics"] == nil)
  let image = try RasterImage.readPNG(out.appendingPathComponent(pkg.image))
  #expect(image.bgra[3] == 0)
  #expect(image.bgra[(250 * w + 250) * 4 + 3] > 0)
  #expect(try PackageValidator.validate(at: out).isEmpty)
  var bad = json
  bad["physics"] = ["density": 1]
  #expect(throws: (any Error).self) {
    _ = try PackCodec.readToy(JSONSerialization.data(withJSONObject: bad))
  }
  bad = json
  bad.removeValue(forKey: "displaySizeBodies")
  #expect(throws: (any Error).self) {
    _ = try PackCodec.readToy(JSONSerialization.data(withJSONObject: bad))
  }
}
