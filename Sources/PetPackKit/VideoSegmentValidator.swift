@preconcurrency import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

public enum VideoSegmentValidator {
  @discardableResult public static func validate(
    _ url: URL, frames: Int, width: Int, height: Int, field: String
  ) throws -> CMFormatDescription {
    let asset = AVURLAsset(url: url)
    guard let track = asset.tracks(withMediaType: .video).first else {
      throw PackValidationError(field, "no video track")
    }
    let size = track.naturalSize
    guard Int(abs(size.width).rounded()) == width, Int(abs(size.height).rounded()) == height else {
      throw PackValidationError(field, "video canvas differs from manifest")
    }
    guard abs(Double(track.nominalFrameRate) - 24) < 0.01 else {
      throw PackValidationError(field, "video is not 24 fps")
    }
    guard let format = track.formatDescriptions.first else {
      throw PackValidationError(field, "missing video format")
    }
    let description = format as! CMFormatDescription
    let subtype = CMFormatDescriptionGetMediaSubType(description)
    let extensions = CMFormatDescriptionGetExtensions(description) as? [String: Any]
    let hasAlpha =
      (extensions?[kCMFormatDescriptionExtension_ContainsAlphaChannel as String] as? Bool) == true
    guard
      subtype == kCMVideoCodecType_HEVCWithAlpha || (subtype == kCMVideoCodecType_HEVC && hasAlpha)
    else { throw PackValidationError(field, "expected HEVC with alpha") }
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
    guard reader.canAdd(output) else {
      throw PackValidationError(field, "cannot read compressed video")
    }
    reader.add(output)
    guard reader.startReading() else {
      throw PackValidationError(field, "cannot start video reader")
    }
    var count = 0
    while let sample = output.copyNextSampleBuffer() {
      let numSamples = CMSampleBufferGetNumSamples(sample)
      if numSamples == 0 { continue }  // metadata/marker buffer, not a video frame
      if count == 0 {
        let attachments =
          CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
          as? [[CFString: Any]]
        if attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool == true {
          throw PackValidationError(field, "first frame is not a keyframe")
        }
      }
      count += numSamples
    }
    guard reader.status == .completed else { throw PackValidationError(field, "video read failed") }
    guard count == frames else {
      throw PackValidationError(field, "expected \(frames) frames, found \(count)")
    }
    return description
  }
  /// Every segment must be accepted by a session initialized from every other segment.
  public static func validateCompatible(
    _ formats: [(field: String, description: CMFormatDescription)]
  ) throws {
    for reference in formats {
      try autoreleasepool {
        var session: VTDecompressionSession?
        var callback = VTDecompressionOutputCallbackRecord(
          decompressionOutputCallback: { _, _, _, _, _, _, _ in }, decompressionOutputRefCon: nil)
        let attrs =
          [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferIOSurfacePropertiesKey: [:],
          ] as CFDictionary
        let status = VTDecompressionSessionCreate(
          allocator: nil, formatDescription: reference.description, decoderSpecification: nil,
          imageBufferAttributes: attrs, outputCallback: &callback, decompressionSessionOut: &session
        )
        guard status == noErr, let active = session else {
          throw PackValidationError(reference.field, "cannot create VT decode session: \(status)")
        }
        for other in formats
        where !VTDecompressionSessionCanAcceptFormatDescription(
          active, formatDescription: other.description)
        {
          VTDecompressionSessionInvalidate(active)
          throw PackValidationError(
            other.field, "video format incompatible with \(reference.field)")
        }
        VTDecompressionSessionInvalidate(active)
      }
    }
  }
}
