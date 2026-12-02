import Foundation
import Testing

@testable import PetPackKit

@Test func maskBinaryRoundTripAndBitOrder() throws {
  var pixels = [UInt8](repeating: 0, count: 64 * 64)
  pixels[0] = 255
  pixels[7] = 255
  pixels[8] = 255
  pixels[63 * 64 + 63] = 255
  let mask = AlphaMask(width: 64, height: 64, alpha: pixels)
  let bytes = try MaskFile.encode([mask, mask])
  #expect(bytes.count == 14 + 2 * 512)
  #expect(bytes[14] == 0x81)
  #expect(bytes[15] == 0x80)
  #expect(try MaskFile.decode(bytes) == [mask, mask])
}
@Test func maskBinaryRejectsTruncation() throws {
  let mask = AlphaMask(width: 64, height: 64, alpha: [UInt8](repeating: 0, count: 4096))
  let data = try MaskFile.encode([mask])
  #expect(throws: PackValidationError("masks.header.frames", "frame count does not match payload"))
  {
    try MaskFile.decode(data.dropLast())
  }
}
