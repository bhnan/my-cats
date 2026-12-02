import CoreVideo
import Foundation
import PetPackKit
import Testing

@testable import Stage

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_STAGE_PACKAGE"] != nil))
@MainActor func frameProviderNeverDecodesOnMainAndPrefetchesThreeFrames() throws {
  let root = URL(
    fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MYCATS_STAGE_PACKAGE"]))
  let pkg = try PackCodec.readCharacter(
    Data(contentsOf: root.appendingPathComponent("character.json"))
  ).value
  let decoder = try PersistentDecoder(package: pkg, root: root)
  let provider = AsyncFrameProvider(decoder: decoder, package: pkg)
  defer { provider.close() }
  provider.setPaused(true)
  #expect(provider.frame(clip: "idle", segment: "loop", index: 0) == nil)
  Thread.sleep(forTimeInterval: 0.05)
  #expect(decoder.metrics.callbacks == 0)
  provider.setPaused(false)
  let start = ProcessInfo.processInfo.systemUptime
  let first = provider.frame(clip: "idle", segment: "loop", index: 0)
  let lookupMS = (ProcessInfo.processInfo.systemUptime - start) * 1000
  #expect(first == nil)
  #expect(lookupMS < 20)
  var frame = first
  for _ in 0..<200 where frame == nil {
    Thread.sleep(forTimeInterval: 0.005)
    frame = provider.frame(clip: "idle", segment: "loop", index: 0)
  }
  #expect(frame != nil)
  for _ in 0..<200 where decoder.metrics.callbacks < 3 { Thread.sleep(forTimeInterval: 0.005) }
  let stats = decoder.metrics
  #expect(stats.callbacks >= 3)
  #expect(stats.mainThreadCalls == 0)
  print(
    "ASYNC-PROBE role=\(pkg.id) mainLookupMS=\(lookupMS) callbacks=\(stats.callbacks) decodeOnMain=\(stats.mainThreadCalls)"
  )
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_STAGE_PACKAGE"] != nil))
@MainActor func twoProvidersShareDecoderOwnedSerialQueue() throws {
  let root = URL(
    fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MYCATS_STAGE_PACKAGE"]))
  let package = try PackCodec.readCharacter(
    Data(contentsOf: root.appendingPathComponent("character.json"))
  ).value
  let decoder = try PersistentDecoder(package: package, root: root)
  let first = AsyncFrameProvider(decoder: decoder, package: package)
  let second = AsyncFrameProvider(decoder: decoder, package: package)
  defer {
    first.close()
    second.close()
  }
  var a = first.frame(clip: "idle", segment: "loop", index: 0)
  var b = second.frame(clip: "idle", segment: "loop", index: 1)
  for _ in 0..<400 where a == nil || b == nil {
    Thread.sleep(forTimeInterval: 0.005)
    if a == nil { a = first.frame(clip: "idle", segment: "loop", index: 0) }
    if b == nil { b = second.frame(clip: "idle", segment: "loop", index: 1) }
  }
  #expect(a != nil)
  #expect(b != nil)
  #expect(decoder.sessionCreations == 1)
  #expect(decoder.metrics.mainThreadCalls == 0)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MYCATS_STAGE_PACKAGE"] != nil))
@MainActor func acceleratedSampleDecodeKeepsFirstAndLastFrames() throws {
  let root = URL(
    fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MYCATS_STAGE_PACKAGE"]))
  let package = try PackCodec.readCharacter(
    Data(contentsOf: root.appendingPathComponent("character.json"))
  ).value
  let clip = try #require(
    package.clips.first(where: { $0.capabilities.contains("handle.lift.out") }))
  let segment = try #require(clip.segments.first)
  let decoder = try PersistentDecoder(package: package, root: root)
  let provider = AsyncFrameProvider(decoder: decoder, package: package)
  defer { provider.close() }
  provider.prepareSampled(clip: clip.id, segment: segment.name, count: 24)
  var last: (Int, CVPixelBuffer)?
  for _ in 0..<600 {
    last = provider.cachedAtOrBefore(
      clip: clip.id, segment: segment.name, index: segment.frames - 1)
    if last?.0 == segment.frames - 1 { break }
    Thread.sleep(forTimeInterval: 0.005)
  }
  #expect(last?.0 == segment.frames - 1)
  #expect(provider.cachedAtOrBefore(clip: clip.id, segment: segment.name, index: 0)?.0 == 0)
  #expect(decoder.metrics.mainThreadCalls == 0)
}
