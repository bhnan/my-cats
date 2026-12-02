import Testing

@testable import PetPackKit

@Test func backgroundChecksTheBorderRatherThanCenter() throws {
  let w = 40
  let h = 40
  var bytes = [UInt8](repeating: 0, count: w * h * 4)
  for i in 0..<(w * h) {
    bytes[i * 4] = 64
    bytes[i * 4 + 1] = 177
    bytes[i * 4 + 2] = 0
    bytes[i * 4 + 3] = 255
  }
  for y in 10..<30 {
    for x in 10..<30 {
      let i = (y * w + x) * 4
      bytes[i] = 100
      bytes[i + 1] = 100
      bytes[i + 2] = 100
    }
  }
  let stat = try GreenScreenBackground.validate(
    width: w, height: h, bytesPerRow: w * 4, bgra: bytes)
  #expect((90...176).contains(stat.medianHue))
  #expect(stat.medianSaturation >= 0.31)
}
@Test func grayScreenIsRejectedWithBackgroundField() {
  let bytes = [UInt8](repeating: 150, count: 20 * 20 * 4)
  #expect(throws: BackgroundValidationError.self) {
    try GreenScreenBackground.validate(width: 20, height: 20, bytesPerRow: 80, bgra: bytes)
  }
}
