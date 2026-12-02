@preconcurrency import AVFoundation
import CoreGraphics
import CoreImage
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers

let url = URL(fileURLWithPath: CommandLine.arguments[1])
let asset = AVURLAsset(url: url)
guard let track = asset.tracks(withMediaType: .video).first else { fatalError("no video") }
let reader = try AVAssetReader(asset: asset)
let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
reader.add(output)
guard reader.startReading() else { fatalError("reader failed") }
var frames = 0
var first: CVPixelBuffer?
var middle: CVPixelBuffer?
let target = Int((asset.duration.seconds * 24).rounded()) / 2
while let sample = output.copyNextSampleBuffer() {
  if let p = CMSampleBufferGetImageBuffer(sample) {
    if frames == 0 { first = p }
    if frames == target { middle = p }
  }
  frames += 1
}
guard reader.status == .completed, let first, let middle else { fatalError("reading incomplete") }
func inspect(_ buffer: CVPixelBuffer, label: String) {
  CVPixelBufferLockBaseAddress(buffer, .readOnly)
  defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
  let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer), stride = CVPixelBufferGetBytesPerRow(buffer)
  let bytes = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
  func a(_ x: Int, _ y: Int) -> UInt8 { bytes[y * stride + x * 4 + 3] }
  print("\(label) alpha corners=[\(a(0,0)), \(a(w-1,0)), \(a(0,h-1)), \(a(w-1,h-1))] center=\(a(w/2,h/2))")
}
print("file=\(url.lastPathComponent) frames=\(frames) duration=\(asset.duration.seconds) size=\((try FileManager.default.attributesOfItem(atPath: url.path)[.size]) ?? 0)")
inspect(first, label: "first")
inspect(middle, label: "middle")
if CommandLine.arguments.count > 2 {
  let ci = CIImage(cvPixelBuffer: middle)
  let context = CIContext()
  let frame = context.createCGImage(ci, from: ci.extent)!
  let space = CGColorSpaceCreateDeviceRGB()
  let cg = CGContext(data: nil, width: 640, height: 640, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  cg.setFillColor(CGColor(red: 1, green: 0, blue: 1, alpha: 1)); cg.fill(CGRect(x: 0, y: 0, width: 640, height: 640))
  cg.draw(frame, in: CGRect(x: 0, y: 0, width: 640, height: 640))
  let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: CommandLine.arguments[2]) as CFURL, UTType.png.identifier as CFString, 1, nil)!
  CGImageDestinationAddImage(dest, cg.makeImage()!, nil)
  guard CGImageDestinationFinalize(dest) else { fatalError("PNG failed") }
}
