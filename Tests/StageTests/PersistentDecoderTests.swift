import CoreVideo
import Foundation
import PetPackKit
import Testing

@testable import Stage

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_STAGE_PACKAGE"] != nil))
func persistentDecoderRealSegmentsAndLoop() throws {
  let root = URL(
    fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MYCATS_STAGE_PACKAGE"]))
  let character = try PackCodec.readCharacter(
    Data(contentsOf: root.appendingPathComponent("character.json"))
  ).value
  let decoder = try PersistentDecoder(package: character, root: root)
  let idle = try #require(character.clips.first { $0.id == "idle" })
  let n = try #require(idle.segments.first).frames
  for frame in 0..<n {
    let pixel = try decoder.decodingQueue.sync {
      try decoder.frame(clip: "idle", segment: "loop", index: frame)
    }
    #expect(CVPixelBufferGetWidth(pixel) == 640)
    if frame == 0 {
      CVPixelBufferLockBaseAddress(pixel, .readOnly)
      let p = CVPixelBufferGetBaseAddress(pixel)!.assumingMemoryBound(to: UInt8.self)
      #expect(p[3] == 0)
      CVPixelBufferUnlockBaseAddress(pixel, .readOnly)
    }
  }
  _ = try decoder.decodingQueue.sync { try decoder.frame(clip: "idle", segment: "loop", index: 0) }
  let intro = try #require(
    character.clips.first { $0.id == "walk" }?.segments.first { $0.name == "intro" })
  for i in 0..<(intro.frames - 2) {
    _ = try decoder.decodingQueue.sync {
      try decoder.frame(clip: "walk", segment: "intro", index: i)
    }
  }
  try decoder.decodingQueue.sync {
    try decoder.prefetch(
      currentClip: "walk", currentSegment: "intro", nextClip: "walk", nextSegment: "loop")
  }
  _ = try decoder.decodingQueue.sync {
    try decoder.frame(clip: "walk", segment: "intro", index: intro.frames - 2)
  }
  _ = try decoder.decodingQueue.sync {
    try decoder.frame(clip: "walk", segment: "intro", index: intro.frames - 1)
  }
  _ = try decoder.decodingQueue.sync { try decoder.frame(clip: "walk", segment: "loop", index: 0) }
  _ = try decoder.decodingQueue.sync { try decoder.frame(clip: "idle", segment: "loop", index: 0) }
  #expect(decoder.sessionCreations == 1)
  print("VT persistent session=1 idleFrames=\(n) loop+segment switches=PASS")
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_STAGE_PACKAGE"] != nil))
func realDecoderReportsAlphaModeAndColorStatistics() throws {
  let root = URL(
    fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MYCATS_STAGE_PACKAGE"]))
  let character = try PackCodec.readCharacter(
    Data(contentsOf: root.appendingPathComponent("character.json"))
  ).value
  let decoder = try PersistentDecoder(package: character, root: root)
  let pixel = try decoder.decodingQueue.sync {
    try decoder.frame(clip: "idle", segment: "loop", index: 0)
  }
  let mode = CVBufferCopyAttachment(pixel, kCVImageBufferAlphaChannelModeKey, nil)
  let attrs = CVBufferCopyAttachments(pixel, .shouldPropagate) as? [String: Any] ?? [:]
  CVPixelBufferLockBaseAddress(pixel, .readOnly)
  defer { CVPixelBufferUnlockBaseAddress(pixel, .readOnly) }
  let bytes = try #require(CVPixelBufferGetBaseAddress(pixel)).assumingMemoryBound(to: UInt8.self)
  let stride = CVPixelBufferGetBytesPerRow(pixel)
  var semi = 0
  var exceeds = 0
  var opaque = 0
  for y in 0..<CVPixelBufferGetHeight(pixel) {
    for x in 0..<CVPixelBufferGetWidth(pixel) {
      let p = bytes.advanced(by: y * stride + x * 4)
      let a = Int(p[3])
      if a >= 250 { opaque += 1 }
      if a >= 10 && a <= 245 {
        semi += 1
        if max(Int(p[0]), Int(p[1]), Int(p[2])) > a + 8 { exceeds += 1 }
      }
    }
  }
  print(
    "ALPHA-PROBE role=\(character.id) attachment=\(String(describing:mode)) propagate=\(attrs) semi=\(semi) rgbGreaterThanAlphaPlus8=\(exceeds) opaque=\(opaque)"
  )
  #expect(opaque > 0)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_PAIR_PACKAGE"] != nil))
func pairPersistentDecoderSupportsEachClipAndLoops() throws {
  let root = URL(
    fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MYCATS_PAIR_PACKAGE"]))
  let pair = try PackCodec.readPair(Data(contentsOf: root.appendingPathComponent("pair.json")))
    .value
  let decoder = try PersistentDecoder(pair: pair, root: root)
  for clip in pair.clips {
    let segment = try #require(clip.segments.first)
    let frame = try decoder.decodingQueue.sync {
      try decoder.frame(clip: clip.id, segment: segment.name, index: 0)
    }
    #expect(CVPixelBufferGetWidth(frame) == pair.canvas.width)
    _ = try decoder.decodingQueue.sync {
      try decoder.frame(clip: clip.id, segment: segment.name, index: segment.frames - 1)
    }
    _ = try decoder.decodingQueue.sync {
      try decoder.frame(clip: clip.id, segment: segment.name, index: 0)
    }
  }
  #expect(decoder.sessionCreations == 1)
}
