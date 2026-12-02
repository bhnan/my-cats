@preconcurrency import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import CoreVideo
import Foundation

public struct DecodedVideo {
  public let sourceWidth: Int
  public let sourceHeight: Int
  public let sourceFrameRate: Double
  public let duration: Double
  /// Nearest-neighbor resampled to 24 Hz; frames share values via Swift COW.
  public let frames: [RasterImage]
}

public enum VideoDecoder {
  /// Reads a video to a common analysis raster while preserving aspect ratio.
  public static func decode(_ url: URL, aspect: InputValidation.Aspect, analysisWidth: Int = 360)
    throws -> DecodedVideo
  {
    let asset = AVURLAsset(url: url)
    guard let track = asset.tracks(withMediaType: .video).first else {
      throw PackValidationError("video.track", "no video track")
    }
    let natural = track.naturalSize
    let width = Int(abs(natural.width).rounded())
    let height = Int(abs(natural.height).rounded())
    // Audio is discarded: resampling stops at the video track duration.
    let duration = track.timeRange.duration.seconds
    try InputValidation.video(width: width, height: height, aspect: aspect, duration: duration)
    guard analysisWidth > 0 else {
      throw PackValidationError("video.analysisWidth", "must be positive")
    }
    let outputHeight = max(
      1, Int((Double(analysisWidth) * Double(height) / Double(width)).rounded()))
    let reader: AVAssetReader
    do { reader = try AVAssetReader(asset: asset) } catch {
      throw PackValidationError("video.reader", error.localizedDescription)
    }
    let output = AVAssetReaderTrackOutput(
      track: track,
      outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    output.alwaysCopiesSampleData = false
    guard reader.canAdd(output) else {
      throw PackValidationError("video.track", "cannot decode track")
    }
    reader.add(output)
    guard reader.startReading() else {
      throw PackValidationError(
        "video.reader", reader.error?.localizedDescription ?? "failed to start")
    }
    let context = CIContext(options: [.useSoftwareRenderer: true])
    let color = CGColorSpaceCreateDeviceRGB()
    var times: [Double] = []
    var frames: [RasterImage] = []
    var startTime: Double?
    while let sample = output.copyNextSampleBuffer() {
      guard let pixels = CMSampleBufferGetImageBuffer(sample) else {
        throw PackValidationError("video.frame", "decoded frame has no image")
      }
      let pts = CMSampleBufferGetPresentationTimeStamp(sample).seconds
      guard pts.isFinite else {
        throw PackValidationError("video.timestamps", "invalid presentation timestamp")
      }
      if startTime == nil { startTime = pts }
      let relative = max(0, pts - startTime!)
      guard times.last.map({ relative >= $0 }) ?? true else {
        throw PackValidationError("video.timestamps", "frames are not in presentation order")
      }
      let ci = CIImage(cvPixelBuffer: pixels)
      guard let image = context.createCGImage(ci, from: ci.extent) else {
        throw PackValidationError("video.frame", "cannot construct image")
      }
      var bytes = [UInt8](repeating: 0, count: analysisWidth * outputHeight * 4)
      let ok = bytes.withUnsafeMutableBytes { buffer -> Bool in
        guard
          let cg = CGContext(
            data: buffer.baseAddress, width: analysisWidth, height: outputHeight,
            bitsPerComponent: 8, bytesPerRow: analysisWidth * 4, space: color,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
              | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return false }
        cg.interpolationQuality = .high
        cg.draw(image, in: CGRect(x: 0, y: 0, width: analysisWidth, height: outputHeight))
        return true
      }
      guard ok else { throw PackValidationError("video.frame", "cannot allocate decoded bitmap") }
      times.append(relative)
      frames.append(RasterImage(width: analysisWidth, height: outputHeight, bgra: bytes))
    }
    guard reader.status == .completed else {
      throw PackValidationError(
        "video.reader", reader.error?.localizedDescription ?? "decoding did not finish")
    }
    let indices = try VideoTimeSampler.indices(sourceTimes: times, duration: duration)
    return DecodedVideo(
      sourceWidth: width, sourceHeight: height, sourceFrameRate: Double(track.nominalFrameRate),
      duration: duration, frames: indices.map { frames[$0] })
  }
}
