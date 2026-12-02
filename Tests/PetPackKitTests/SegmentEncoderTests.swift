@preconcurrency import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import Testing
import VideoToolbox

@testable import PetPackKit

@Test func alphaHEVCSegmentStartsWithKeyframe() throws {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent(
    "mycats-segment-\(UUID().uuidString).mov")
  defer { try? FileManager.default.removeItem(at: url) }
  let size = 64
  var bytes = [UInt8](repeating: 0, count: size * size * 4)
  for y in 20..<44 {
    for x in 20..<44 {
      let p = (y * size + x) * 4
      bytes[p + 2] = 200
      bytes[p + 3] = 255
    }
  }
  let image = RasterImage(width: size, height: size, bgra: bytes)
  try SegmentEncoder.encode(output: url, width: size, height: size, frameCount: 3) { _ in image }
  #expect(try SegmentEncoder.startsWithKeyframe(url))
  try VideoSegmentValidator.validate(url, frames: 3, width: size, height: size, field: "clip.file")
  #expect(throws: PackValidationError.self) {
    try VideoSegmentValidator.validate(
      url, frames: 4, width: size, height: size, field: "clip.file")
  }
}

@Test func encodedAlphaRoundTripsThroughAVAssetReader() throws {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent(
    "mycats-alpha-\(UUID().uuidString).mov")
  defer { try? FileManager.default.removeItem(at: url) }
  let size = 64
  var bytes = [UInt8](repeating: 0, count: size * size * 4)
  for y in 16..<48 {
    for x in 16..<48 {
      let p = (y * size + x) * 4
      bytes[p + 2] = 200
      bytes[p + 3] = 255
    }
  }
  let image = RasterImage(width: size, height: size, bgra: bytes)
  try SegmentEncoder.encode(output: url, width: size, height: size, frameCount: 3) { _ in image }
  let asset = AVURLAsset(url: url)
  let track = try #require(asset.tracks(withMediaType: .video).first)
  let reader = try AVAssetReader(asset: asset)
  let output = AVAssetReaderTrackOutput(
    track: track,
    outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
  reader.add(output)
  #expect(reader.startReading())
  let sample = try #require(output.copyNextSampleBuffer())
  let pixels = try #require(CMSampleBufferGetImageBuffer(sample))
  CVPixelBufferLockBaseAddress(pixels, .readOnly)
  defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
  let base = try #require(CVPixelBufferGetBaseAddress(pixels)).assumingMemoryBound(to: UInt8.self)
  let stride = CVPixelBufferGetBytesPerRow(pixels)
  #expect(base[3] == 0)
  #expect(base[32 * stride + 32 * 4 + 3] >= 250)
}

@Test func manyAlphaSegmentsKeepCompatibleFormatDescriptions() throws {
  let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
    "mycats-format-\(UUID().uuidString)", isDirectory: true)
  try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: dir) }
  let size = 64
  var bytes = [UInt8](repeating: 0, count: size * size * 4)
  for y in 16..<48 {
    for x in 16..<48 {
      let p = (y * size + x) * 4
      bytes[p + 1] = 80
      bytes[p + 3] = 255
    }
  }
  let image = RasterImage(width: size, height: size, bgra: bytes)
  var formats: [CMFormatDescription] = []
  for i in 0..<20 {
    let url = dir.appendingPathComponent("\(i).mov")
    try SegmentEncoder.encode(output: url, width: size, height: size, frameCount: 3) { _ in image }
    let asset = AVURLAsset(url: url)
    let track = try #require(asset.tracks(withMediaType: .video).first)
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
    reader.add(output)
    #expect(reader.startReading())
    var first: CMSampleBuffer?
    while let sample = output.copyNextSampleBuffer() {
      if CMSampleBufferGetNumSamples(sample) > 0 {
        first = sample
        break
      }
    }
    let sample = try #require(first)
    formats.append(try #require(CMSampleBufferGetFormatDescription(sample)))
    reader.cancelReading()
  }
  var callback = VTDecompressionOutputCallbackRecord(
    decompressionOutputCallback: { _, _, _, _, _, _, _ in }, decompressionOutputRefCon: nil)
  var session: VTDecompressionSession?
  let status = VTDecompressionSessionCreate(
    allocator: nil, formatDescription: formats[0], decoderSpecification: nil,
    imageBufferAttributes: nil, outputCallback: &callback, decompressionSessionOut: &session)
  #expect(status == noErr)
  let active = try #require(session)
  defer { VTDecompressionSessionInvalidate(active) }
  for format in formats {
    #expect(VTDecompressionSessionCanAcceptFormatDescription(active, formatDescription: format))
  }
  try VideoSegmentValidator.validateCompatible(
    formats.enumerated().map { (field: "clips[\($0.offset)]", description: $0.element) })
  var mismatched: CMVideoFormatDescription?
  let created = CMVideoFormatDescriptionCreate(
    allocator: nil, codecType: kCMVideoCodecType_HEVC, width: 128, height: 128,
    extensions: CMFormatDescriptionGetExtensions(formats[0]), formatDescriptionOut: &mismatched)
  #expect(created == noErr)
  let bad = try #require(mismatched)
  #expect(throws: PackValidationError.self) {
    try VideoSegmentValidator.validateCompatible([
      (field: "clips.good", description: formats[0]), (field: "clips.bad", description: bad),
    ])
  }
}
