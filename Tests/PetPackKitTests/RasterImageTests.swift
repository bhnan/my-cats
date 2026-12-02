import Foundation
import Testing

@testable import PetPackKit

@Test func pngRoundTripPreservesTopLeftCoordinates() throws {
  var data = [UInt8](repeating: 0, count: 4 * 4 * 4)
  for i in 0..<16 { data[i * 4 + 3] = 255 }
  data[2] = 255  // red pixel at top-left
  let image = RasterImage(width: 4, height: 4, bgra: data)
  let url = FileManager.default.temporaryDirectory.appendingPathComponent(
    "mycats-raster-\(UUID().uuidString).png")
  defer { try? FileManager.default.removeItem(at: url) }
  try image.writePNG(url)
  let reread = try RasterImage.readPNG(url)
  #expect(reread.bgra == data)
}
@Test func greenBackgroundRemovedAndSubjectKept() throws {
  let w = 30
  let h = 30
  var b = [UInt8](repeating: 0, count: w * h * 4)
  for i in 0..<(w * h) {
    b[i * 4] = 64
    b[i * 4 + 1] = 177
    b[i * 4 + 2] = 0
    b[i * 4 + 3] = 255
  }
  for y in 10..<20 {
    for x in 10..<20 {
      let p = (y * w + x) * 4
      b[p] = 100
      b[p + 1] = 110
      b[p + 2] = 120
    }
  }
  var image = RasterImage(width: w, height: h, bgra: b)
  let mask = try image.extractForeground()
  #expect(mask.alpha[0] == 0)
  #expect(mask.alpha[15 * w + 15] == 255)
  #expect(image.bgra[3] == 0)
}
