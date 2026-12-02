import Foundation

/// mycats.mask/1: MCMK magic, LE u16 version, u16 width, u16 height,
/// LE u32 frame count; 64 rows of 8 bytes per frame, x=0 is the high bit.
public enum MaskFile {
  public static let format = "mycats.mask/1"
  private static let magic: [UInt8] = [77, 67, 77, 75]
  public static func encode(_ frames: [AlphaMask]) throws -> Data {
    guard !frames.isEmpty, frames.count <= Int(UInt32.max) else {
      throw PackValidationError("masks.frames", "must contain at least one frame")
    }
    let width = frames[0].width
    let height = frames[0].height
    guard frames.allSatisfy({ $0.width == width && $0.height == height }) else {
      throw PackValidationError("masks.frames", "frame canvas sizes differ")
    }
    var bytes = magic + [1, 0, 64, 0, 64, 0]
    let n = UInt32(frames.count)
    bytes += [
      UInt8(n & 255), UInt8((n >> 8) & 255), UInt8((n >> 16) & 255), UInt8((n >> 24) & 255),
    ]
    for frame in frames {
      for y in 0..<64 {
        let sy = min(height - 1, Int((Double(y) + 0.5) * Double(height) / 64))
        for group in 0..<8 {
          var bits: UInt8 = 0
          for bit in 0..<8 {
            let x = group * 8 + bit
            let sx = min(width - 1, Int((Double(x) + 0.5) * Double(width) / 64))
            if frame.alpha[sy * width + sx] >= 128 { bits |= UInt8(1 << (7 - bit)) }
          }
          bytes.append(bits)
        }
      }
    }
    return Data(bytes)
  }
  public static func decode(_ data: Data) throws -> [AlphaMask] {
    let bytes = [UInt8](data)
    guard bytes.count >= 14, Array(bytes[0..<4]) == magic else {
      throw PackValidationError("masks.header.magic", "expected MCMK")
    }
    guard bytes[4] == 1 && bytes[5] == 0 else {
      throw PackValidationError("masks.header.version", "unsupported version")
    }
    guard bytes[6] == 64 && bytes[7] == 0 && bytes[8] == 64 && bytes[9] == 0 else {
      throw PackValidationError("masks.header.size", "expected 64x64")
    }
    let n = Int(
      UInt32(bytes[10]) | UInt32(bytes[11]) << 8 | UInt32(bytes[12]) << 16 | UInt32(bytes[13]) << 24
    )
    guard n > 0, n <= (bytes.count - 14) / 512, bytes.count == 14 + n * 512 else {
      throw PackValidationError("masks.header.frames", "frame count does not match payload")
    }
    var frames: [AlphaMask] = []
    for frame in 0..<n {
      var alpha = [UInt8](repeating: 0, count: 64 * 64)
      for y in 0..<64 {
        for group in 0..<8 {
          let b = bytes[14 + frame * 512 + y * 8 + group]
          for bit in 0..<8 where b & UInt8(1 << (7 - bit)) != 0 {
            alpha[y * 64 + group * 8 + bit] = 255
          }
        }
      }
      frames.append(AlphaMask(width: 64, height: 64, alpha: alpha))
    }
    return frames
  }
}
