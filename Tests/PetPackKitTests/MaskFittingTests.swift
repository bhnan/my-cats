import Foundation
import Testing

@testable import PetPackKit

@Test func fittingRecoversKnownScaleAndTranslation() throws {
  let w = 100
  let h = 100
  var src = [UInt8](repeating: 0, count: w * h)
  for y in 25..<65 { for x in 20..<55 where (x < 43 || y < 42) { src[y * w + x] = 255 } }
  let scale = 1.2
  let dx = 4.0
  let dy = -3.0
  var dst = [UInt8](repeating: 0, count: w * h)
  for y in 0..<h {
    for x in 0..<w {
      let sx = Int(floor((Double(x) + 0.5 - 50 - dx) / scale + 50))
      let sy = Int(floor((Double(y) + 0.5 - 50 - dy) / scale + 50))
      if sx >= 0 && sx < w && sy >= 0 && sy < h { dst[y * w + x] = src[sy * w + sx] }
    }
  }
  let ref = AlphaMask(width: w, height: h, alpha: src)
  let obs = AlphaMask(width: w, height: h, alpha: dst)
  let fit = try #require(MaskFitting.fit(reference: ref, observed: obs))
  #expect(abs(fit.scale - scale) / scale < 0.01)
  #expect(abs(fit.translateX - dx) < 1)
  #expect(abs(fit.translateY - dy) < 1)
  #expect(fit.iou > 0.98)
}

@Test func emptyMaskCannotBeFitted() {
  let empty = AlphaMask(width: 10, height: 10, alpha: [UInt8](repeating: 0, count: 100))
  #expect(MaskFitting.fit(reference: empty, observed: empty) == nil)
}
