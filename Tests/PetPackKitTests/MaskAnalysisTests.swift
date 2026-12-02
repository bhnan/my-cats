import Testing

@testable import PetPackKit

@Test func distantSmallComponentsAreRemovedButNearAndLargeRemain() {
  let width = 100
  let height = 40
  var plane = [UInt8](repeating: 0, count: width * height)
  for y in 10..<20 { for x in 10..<20 { plane[y * width + x] = 255 } }
  plane[15 * width + 22] = 128  // three pixels from main subject, retained
  plane[5 * width + 70] = 255  // distant, below 5%
  for x in 70..<76 { plane[30 * width + x] = 255 }  // distant but >= 5%
  var mask = AlphaMask(width: width, height: height, alpha: plane)
  #expect(mask.removeDistantSpecks() == 1)
  #expect(mask.alpha[5 * width + 70] == 0)
  #expect(mask.alpha[15 * width + 22] == 128)
  #expect(mask.alpha[30 * width + 70] == 255)
}

@Test func edgeFadeIsOnlyAppliedWhenAndWhereSubjectTouches() {
  let width = 100
  let height = 100
  var plane = [UInt8](repeating: 0, count: width * height)
  for x in 0...4 { plane[50 * width + x] = 255 }
  plane[50 * width + 99] = 0
  var mask = AlphaMask(width: width, height: height, alpha: plane)
  let edges = mask.fadeTouchedEdges()
  #expect(edges == [.left])
  #expect(mask.alpha[50 * width] == 0)
  #expect(mask.alpha[50 * width + 1] == 85)
  #expect(mask.alpha[50 * width + 3] == 255)
}

@Test func faintBoundaryNoiseDoesNotCountAsClipped() {
  var pixels = [UInt8](repeating: 0, count: 100)
  pixels[10] = 127
  let mask = AlphaMask(width: 10, height: 10, alpha: pixels)
  #expect(mask.touchedEdges().isEmpty)
  pixels[10] = 128
  #expect(AlphaMask(width: 10, height: 10, alpha: pixels).touchedEdges() == [.left])
}

@Test func removesSmallBelowBodyButKeepsNearbyWhisker() {
  let w = 100
  let h = 50
  var plane = [UInt8](repeating: 0, count: w * h)
  for y in 10..<20 { for x in 10..<20 { plane[y * w + x] = 255 } }
  plane[21 * w + 15] = 200  // close but below the subject, remove
  plane[15 * w + 22] = 120  // close and above its bottom, preserve
  plane[5 * w + 70] = 180  // far, remove
  var mask = AlphaMask(width: w, height: h, alpha: plane)
  let stats = mask.removeSpecks()
  #expect(stats.belowOnly == 1)
  #expect(stats.distanceOnly == 1)
  #expect(stats.both == 0)
  #expect(mask.alpha[21 * w + 15] == 0)
  #expect(mask.alpha[15 * w + 22] == 120)
}
