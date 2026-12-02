import CoreVideo
import Foundation
import PetPackKit

/// Per-role decode worker. All VT frame requests run on its serial background
/// queue; the UI thread only checks a bounded cache and never waits for VT.
public final class AsyncFrameProvider: @unchecked Sendable {
  private struct Key: Hashable, Sendable { let clip: String, segment: String, index: Int }
  private let decoder: PersistentDecoder, queue: DispatchQueue, lock = NSLock()
  private let sizes: [String: Int]
  private var cache: [Key: CVPixelBuffer] = [:], order: [Key] = [], pending: Set<Key> = []
  private var paused = false, closed = false, errorMessage: String?
  private var sampleGeneration = 0
  private let maxCached = 24, maxPending = 12
  public convenience init(decoder: PersistentDecoder, package: CharacterPackage) {
    self.init(
      decoder: decoder, id: package.id,
      segments: package.clips.flatMap { clip in clip.segments.map { (clip.id, $0) } })
  }
  public convenience init(decoder: PersistentDecoder, pair: PairPackage) {
    self.init(
      decoder: decoder, id: pair.id,
      segments: pair.clips.flatMap { clip in clip.segments.map { (clip.id, $0) } })
  }
  private init(decoder: PersistentDecoder, id: String, segments: [(String, PackSegment)]) {
    self.decoder = decoder
    queue = decoder.decodingQueue
    var count: [String: Int] = [:]
    for (clip, seg) in segments { count[clip + "/" + seg.name] = seg.frames }
    sizes = count
  }
  public var error: String? {
    lock.lock()
    defer { lock.unlock() }
    return errorMessage
  }
  public func setPaused(_ value: Bool) {
    lock.lock()
    paused = value
    lock.unlock()
  }
  public func close() {
    lock.lock()
    closed = true
    cache.removeAll()
    order.removeAll()
    lock.unlock()
  }
  private func enqueue(_ key: Key) {
    lock.lock()
    guard
      !closed && !paused && cache[key] == nil && !pending.contains(key)
        && pending.count < maxPending
    else {
      lock.unlock()
      return
    }
    pending.insert(key)
    lock.unlock()
    queue.async { [self] in
      lock.lock()
      let skip = closed || paused
      lock.unlock()
      if skip {
        lock.lock()
        pending.remove(key)
        lock.unlock()
        return
      }
      do {
        let pixels = try decoder.frame(clip: key.clip, segment: key.segment, index: key.index)
        lock.lock()
        pending.remove(key)
        if !closed {
          cache[key] = pixels
          order.removeAll { $0 == key }
          order.append(key)
          while order.count > maxCached {
            let old = order.removeFirst()
            cache.removeValue(forKey: old)
          }
        }
        lock.unlock()
      } catch {
        lock.lock()
        pending.remove(key)
        errorMessage = String(describing: error)
        lock.unlock()
      }
    }
  }
  /// Decode a monotonic set of authored frames on the existing serial VT queue.
  /// A new request cancels an older sample batch, without blocking the caller.
  public func prepareSampled(clip: String, segment: String, count: Int) {
    let size = sizes[clip + "/" + segment] ?? 0
    guard size > 0 && count > 0 else { return }
    let n = min(size, max(2, count))
    let indices = n == 1 ? [0] : (0..<n).map { $0 * (size - 1) / (n - 1) }
    lock.lock()
    sampleGeneration += 1
    let generation = sampleGeneration
    lock.unlock()
    queue.async { [self] in
      for index in indices {
        lock.lock()
        let skip = closed || paused || sampleGeneration != generation
        let cached = cache[Key(clip: clip, segment: segment, index: index)] != nil
        lock.unlock()
        if skip { return }
        if cached { continue }
        do {
          let pixels = try decoder.frame(clip: clip, segment: segment, index: index)
          let key = Key(clip: clip, segment: segment, index: index)
          lock.lock()
          if !closed && sampleGeneration == generation {
            cache[key] = pixels
            order.removeAll { $0 == key }
            order.append(key)
            while order.count > maxCached { cache.removeValue(forKey: order.removeFirst()) }
          }
          lock.unlock()
        } catch {
          lock.lock()
          errorMessage = String(describing: error)
          lock.unlock()
          return
        }
      }
    }
  }
  /// Last decoded frame at or before the requested source time; never use
  /// a different clip or segment for the pixel/mask pair.
  public func cachedAtOrBefore(clip: String, segment: String, index: Int) -> (Int, CVPixelBuffer)? {
    lock.lock()
    defer { lock.unlock() }
    guard
      let key = cache.keys.filter({ $0.clip == clip && $0.segment == segment && $0.index <= index })
        .max(by: { $0.index < $1.index }), let value = cache[key]
    else { return nil }
    return (key.index, value)
  }
  /// Returns immediately. Missing targets and the next 2 frames are queued;
  /// near a known boundary the next segment's first 3 frames are also queued.
  public func frame(
    clip: String, segment: String, index: Int, ahead: Int = 2,
    next: (clip: String, segment: String)? = nil
  ) -> CVPixelBuffer? {
    let key = Key(clip: clip, segment: segment, index: index)
    let size = sizes[clip + "/" + segment] ?? 0
    guard index >= 0, index < size else { return nil }
    lock.lock()
    let result = cache[key]
    lock.unlock()
    enqueue(key)
    if ahead > 0 {
      for d in 1...ahead where index + d < size {
        enqueue(Key(clip: clip, segment: segment, index: index + d))
      }
      if index + ahead >= size, let next, let n = sizes[next.clip + "/" + next.segment] {
        for i in 0..<min(3, n) { enqueue(Key(clip: next.clip, segment: next.segment, index: i)) }
      }
    }
    return result
  }
}
