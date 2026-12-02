@preconcurrency import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import PetPackKit
@preconcurrency import VideoToolbox

public enum StageDecodeError: Error, CustomStringConvertible {
  case message(String)
  public var description: String {
    switch self {
    case .message(let value): return value
    }
  }
}
private struct CompressedSegment {
  let samples: [CMSampleBuffer]
  let format: CMFormatDescription
}
private final class FrameToken: @unchecked Sendable {
  let generation: Int
  let key: String
  let frame: Int
  let submittedAt: Double
  init(generation: Int, key: String, frame: Int) {
    self.generation = generation
    self.key = key
    self.frame = frame
    submittedAt = ProcessInfo.processInfo.systemUptime
  }
}

/// Compressed sample data is retained. One VT session serves all segments and loops of one role.
public final class PersistentDecoder: @unchecked Sendable {
  /// Mutable decode cursor state is confined to this per-decoder serial queue.
  /// VideoToolbox callbacks use `lock` independently; callers must not bypass it.
  public let decodingQueue = DispatchQueue(
    label: "local.mycats.decode.\(UUID().uuidString)", qos: .userInitiated)
  private var segments: [String: CompressedSegment] = [:]
  private var session: VTDecompressionSession?
  private let lock = NSLock()
  private var generation = 0, nextSample = 0, lastRequested = -1
  private var active: String?
  private var images: [String: [Int: CVPixelBuffer]] = [:]
  private var callbackError: OSStatus = noErr
  private var callbackMilliseconds = TimingHistogram(), callMilliseconds = TimingHistogram(),
    mainThreadCalls = 0
  public struct Metrics: Sendable {
    public let callbacks: Int, callbackP50: Double, callbackP95: Double, callbackMax: Double,
      calls: Int, callP95: Double, mainThreadCalls: Int
  }
  public var metrics: Metrics {
    lock.lock()
    defer { lock.unlock() }
    return Metrics(
      callbacks: callbackMilliseconds.count, callbackP50: callbackMilliseconds.quantile(0.5),
      callbackP95: callbackMilliseconds.quantile(0.95), callbackMax: callbackMilliseconds.max,
      calls: callMilliseconds.count, callP95: callMilliseconds.quantile(0.95),
      mainThreadCalls: mainThreadCalls)
  }
  public private(set) var sessionCreations = 0

  public convenience init(package: CharacterPackage, root: URL) throws {
    try self.init(
      segments: package.clips.flatMap { clip in clip.segments.map { (clip.id, $0) } }, root: root)
  }
  public convenience init(pair: PairPackage, root: URL) throws {
    try self.init(
      segments: pair.clips.flatMap { clip in clip.segments.map { (clip.id, $0) } }, root: root)
  }
  private init(segments entries: [(String, PackSegment)], root: URL) throws {
    for (clipID, segment) in entries {
      let key = clipID + "/" + segment.name
      let asset = AVURLAsset(url: root.appendingPathComponent(segment.file))
      guard let track = asset.tracks(withMediaType: .video).first else {
        throw StageDecodeError.message("no video: \(segment.file)")
      }
      let reader = try AVAssetReader(asset: asset)
      let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
      guard reader.canAdd(output) else {
        throw StageDecodeError.message("cannot read: \(segment.file)")
      }
      reader.add(output)
      guard reader.startReading() else {
        throw reader.error ?? StageDecodeError.message("cannot start reader")
      }
      var samples: [CMSampleBuffer] = []
      while let sample = output.copyNextSampleBuffer() {
        if CMSampleBufferGetNumSamples(sample) > 0 { samples.append(sample) }
      }
      guard reader.status == .completed, samples.count == segment.frames, let first = samples.first,
        let format = CMSampleBufferGetFormatDescription(first)
      else {
        throw StageDecodeError.message(
          "compressed frame count mismatch: \(segment.file) (\(samples.count)/\(segment.frames))")
      }
      segments[key] = CompressedSegment(samples: samples, format: format)
    }
    guard let format = segments.values.first?.format else {
      throw StageDecodeError.message("no segments")
    }
    let attributes =
      [
        kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
        kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true,
      ] as CFDictionary
    var callback = VTDecompressionOutputCallbackRecord(
      decompressionOutputCallback: { context, frameContext, status, _, image, _, _ in
        guard let context, let frameContext else { return }
        let owner = Unmanaged<PersistentDecoder>.fromOpaque(context).takeUnretainedValue()
        let token = Unmanaged<FrameToken>.fromOpaque(frameContext).takeRetainedValue()
        owner.accept(token: token, status: status, image: image)
      }, decompressionOutputRefCon: Unmanaged.passUnretained(self).toOpaque())
    var created: VTDecompressionSession?
    let status = VTDecompressionSessionCreate(
      allocator: nil, formatDescription: format, decoderSpecification: nil,
      imageBufferAttributes: attributes, outputCallback: &callback,
      decompressionSessionOut: &created)
    guard status == noErr, let created else {
      throw StageDecodeError.message("VTDecompressionSessionCreate: \(status)")
    }
    for (key, entry) in segments
    where !VTDecompressionSessionCanAcceptFormatDescription(
      created, formatDescription: entry.format)
    {
      VTDecompressionSessionInvalidate(created)
      throw StageDecodeError.message("incompatible segment format: \(key)")
    }
    session = created
    sessionCreations = 1
  }
  deinit {
    if let session {
      VTDecompressionSessionWaitForAsynchronousFrames(session)
      VTDecompressionSessionInvalidate(session)
    }
  }
  private func accept(token: FrameToken, status: OSStatus, image: CVImageBuffer?) {
    lock.lock()
    defer { lock.unlock() }
    guard token.generation == generation else { return }
    callbackMilliseconds.record((ProcessInfo.processInfo.systemUptime - token.submittedAt) * 1000)
    if status != noErr {
      callbackError = status
    } else if let image {
      images[token.key, default: [:]][token.frame] = image
    }
  }
  private func fetch(_ key: String, _ frame: Int) -> CVPixelBuffer? {
    lock.lock()
    defer { lock.unlock() }
    return images[key]?[frame]
  }
  private func activate(_ key: String, preserving old: String? = nil) {
    dispatchPrecondition(condition: .onQueue(decodingQueue))
    guard let session else { return }
    VTDecompressionSessionFinishDelayedFrames(session)
    VTDecompressionSessionWaitForAsynchronousFrames(session)
    lock.lock()
    generation += 1
    images = images.filter { $0.key == old }
    images[key] = [:]
    callbackError = noErr
    lock.unlock()
    active = key
    nextSample = 0
    lastRequested = -1
  }
  private func decode(until index: Int, key: String) throws {
    dispatchPrecondition(condition: .onQueue(decodingQueue))
    guard let entry = segments[key], let session else {
      throw StageDecodeError.message("unknown segment \(key)")
    }
    while fetch(key, index) == nil && nextSample < entry.samples.count {
      let sample = entry.samples[nextSample]
      let presentation = Int(
        (CMSampleBufferGetPresentationTimeStamp(sample).seconds * 24).rounded())
      let token = Unmanaged.passRetained(
        FrameToken(generation: generation, key: key, frame: presentation))
      let callStart = ProcessInfo.processInfo.systemUptime
      let isMain = Thread.isMainThread
      let status = VTDecompressionSessionDecodeFrame(
        session, sampleBuffer: sample, flags: [], frameRefcon: token.toOpaque(), infoFlagsOut: nil)
      let callTime = (ProcessInfo.processInfo.systemUptime - callStart) * 1000
      lock.lock()
      callMilliseconds.record(callTime)
      if isMain { mainThreadCalls += 1 }
      lock.unlock()
      if status != noErr {
        token.release()
        throw StageDecodeError.message("VT decode \(key):\(nextSample): \(status)")
      }
      nextSample += 1
    }
    if fetch(key, index) == nil && nextSample == entry.samples.count {
      VTDecompressionSessionFinishDelayedFrames(session)
      VTDecompressionSessionWaitForAsynchronousFrames(session)
    }
    lock.lock()
    let error = callbackError
    lock.unlock()
    if error != noErr { throw StageDecodeError.message("VT callback: \(error)") }
    guard fetch(key, index) != nil else {
      throw StageDecodeError.message("VT returned no frame \(key):\(index)")
    }
  }
  /// Call only on `decodingQueue`; use AsyncFrameProvider for nonblocking UI access.
  public func frame(clip: String, segment: String, index: Int) throws -> CVPixelBuffer {
    dispatchPrecondition(condition: .onQueue(decodingQueue))
    let key = clip + "/" + segment
    guard let entry = segments[key], index >= 0, index < entry.samples.count else {
      throw StageDecodeError.message("unknown frame \(key):\(index)")
    }
    if let cached = fetch(key, index) {
      if active == key { lastRequested = max(lastRequested, index) }
      lock.lock()
      images[key] = images[key]?.filter { $0.key >= index - 1 }
      lock.unlock()
      return cached
    }
    if active != key || (lastRequested >= 0 && index < lastRequested) { activate(key) }
    try decode(until: index, key: key)
    lastRequested = index
    guard let result = fetch(key, index) else {
      throw StageDecodeError.message("missing decoded frame")
    }
    lock.lock()
    images[key] = images[key]?.filter { $0.key >= index - 1 }
    lock.unlock()
    return result
  }
  /// Call only on `decodingQueue`. Near the end of the current segment, finish
  /// its compressed stream, then retain a few frames of the next segment.
  public func prefetch(
    currentClip: String, currentSegment: String, nextClip: String, nextSegment: String,
    count: Int = 3
  ) throws {
    dispatchPrecondition(condition: .onQueue(decodingQueue))
    let current = currentClip + "/" + currentSegment
    let next = nextClip + "/" + nextSegment
    guard current != next, active == current, let old = segments[current],
      let following = segments[next], count > 0
    else { return }
    try decode(until: old.samples.count - 1, key: current)
    activate(next, preserving: current)
    try decode(until: min(count, following.samples.count) - 1, key: next)
  }
}
