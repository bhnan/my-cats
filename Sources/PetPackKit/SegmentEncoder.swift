@preconcurrency import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

public enum SegmentEncoder {
  /// A fresh HEVC-with-alpha writer is created per segment. The first encoded
  /// sample is checked for sync before a segment is accepted.
  public static func encode(
    output: URL, width: Int, height: Int, frameCount: Int, frame: (Int) throws -> RasterImage
  ) throws {
    try autoreleasepool {
      guard width > 0, height > 0, width % 2 == 0, height % 2 == 0, frameCount > 0 else {
        throw PackValidationError("segment", "invalid dimensions or frame count")
      }
      let fm = FileManager.default
      try fm.createDirectory(
        at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
      if fm.fileExists(atPath: output.path) { try fm.removeItem(at: output) }
      let writer = try AVAssetWriter(outputURL: output, fileType: .mov)
      var success = false
      defer {
        if !success {
          writer.cancelWriting()
          try? fm.removeItem(at: output)
        }
      }
      // Keep format metadata and rate control identical across every role segment.
      let colors: [String: Any] = [
        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
      ]
      let compression: [String: Any] = [
        AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main_AutoLevel,
        AVVideoExpectedSourceFrameRateKey: 24, AVVideoAverageBitRateKey: 4_000_000,
        AVVideoAllowFrameReorderingKey: false,
        kVTCompressionPropertyKey_TargetQualityForAlpha as String: 1.0,
        kVTCompressionPropertyKey_AlphaChannelMode as String:
          kVTAlphaChannelMode_PremultipliedAlpha,
      ]
      let settings: [String: Any] = [
        AVVideoCodecKey: AVVideoCodecType.hevcWithAlpha, AVVideoWidthKey: width,
        AVVideoHeightKey: height,
        AVVideoColorPropertiesKey: colors, AVVideoCompressionPropertiesKey: compression,
      ]
      let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
      input.expectsMediaDataInRealTime = false
      guard writer.canAdd(input) else {
        throw PackValidationError("segment.writer", "cannot add video input")
      }
      writer.add(input)
      let adaptor = AVAssetWriterInputPixelBufferAdaptor(
        assetWriterInput: input,
        sourcePixelBufferAttributes: [
          kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
          kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
          kCVPixelBufferIOSurfacePropertiesKey as String: [:],
        ])
      guard writer.startWriting() else {
        throw PackValidationError(
          "segment.writer", writer.error?.localizedDescription ?? "cannot start")
      }
      writer.startSession(atSourceTime: .zero)
      for index in 0..<frameCount {
        let image = try frame(index)
        guard image.width == width, image.height == height else {
          throw PackValidationError("segment.frames[\(index)]", "canvas size differs")
        }
        guard let pool = adaptor.pixelBufferPool else {
          throw PackValidationError("segment.writer", "pixel pool unavailable")
        }
        var out: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out) == kCVReturnSuccess, let out
        else { throw PackValidationError("segment.writer", "cannot allocate pixel buffer") }
        CVPixelBufferLockBaseAddress(out, [])
        guard let base = CVPixelBufferGetBaseAddress(out) else {
          CVPixelBufferUnlockBaseAddress(out, [])
          throw PackValidationError("segment.writer", "no pixel memory")
        }
        let stride = CVPixelBufferGetBytesPerRow(out)
        image.bgra.withUnsafeBytes { source in
          for y in 0..<height {
            memcpy(
              base.advanced(by: y * stride), source.baseAddress!.advanced(by: y * width * 4),
              width * 4)
          }
        }
        CVPixelBufferUnlockBaseAddress(out, [])
        while !input.isReadyForMoreMediaData {
          if writer.status == .failed || writer.status == .cancelled {
            throw PackValidationError(
              "segment.writer", writer.error?.localizedDescription ?? "writer stopped")
          }
          Thread.sleep(forTimeInterval: 0.005)
        }
        guard adaptor.append(out, withPresentationTime: CMTime(value: Int64(index), timescale: 24))
        else {
          throw PackValidationError(
            "segment.writer", writer.error?.localizedDescription ?? "append failed")
        }
      }
      input.markAsFinished()
      let done = DispatchSemaphore(value: 0)
      writer.finishWriting { done.signal() }
      done.wait()
      guard writer.status == .completed else {
        throw PackValidationError(
          "segment.writer", writer.error?.localizedDescription ?? "finish failed")
      }
      guard try startsWithKeyframe(output) else {
        throw PackValidationError("segment.keyframe", "first sample is not a sync frame")
      }
      success = true
    }
  }
  public static func startsWithKeyframe(_ url: URL) throws -> Bool {
    let asset = AVURLAsset(url: url)
    guard let track = asset.tracks(withMediaType: .video).first else {
      throw PackValidationError("segment.track", "no video track")
    }
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
    guard reader.canAdd(output) else {
      throw PackValidationError("segment.track", "cannot read compressed samples")
    }
    reader.add(output)
    guard reader.startReading() else {
      throw PackValidationError("segment.track", "cannot start compressed reader")
    }
    var first: CMSampleBuffer?
    while let candidate = output.copyNextSampleBuffer() {
      if CMSampleBufferGetNumSamples(candidate) > 0 {
        first = candidate
        break
      }
    }
    guard let sample = first else {
      throw PackValidationError("segment.track", "no encoded frames")
    }
    let attachments =
      CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
      as? [[CFString: Any]]
    let notSync = attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false
    reader.cancelReading()
    return !notSync
  }
}
