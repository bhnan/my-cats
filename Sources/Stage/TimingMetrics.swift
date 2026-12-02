import Foundation

/// Bounded telemetry: 0.1 ms bins through 200 ms, then an overflow bin.
struct TimingHistogram {
  private var bins = [Int](repeating: 0, count: 2002)
  private(set) var count = 0
  private(set) var max = 0.0
  mutating func record(_ milliseconds: Double) {
    guard milliseconds.isFinite, milliseconds >= 0 else { return }
    let index = milliseconds >= 200.1 ? 2001 : Int(milliseconds * 10)
    bins[min(2001, index)] += 1
    count += 1
    max = Swift.max(max, milliseconds)
  }
  func quantile(_ fraction: Double) -> Double {
    guard count > 0 else { return 0 }
    let target = Swift.max(1, Int(ceil(Double(count) * Swift.min(1, Swift.max(0, fraction)))))
    var seen = 0
    for (index, n) in bins.enumerated() {
      seen += n
      if seen >= target { return Double(index) / 10 }
    }
    return max
  }
}
/// Counts real command-buffer commits, retaining at most the latest hour.
struct SubmissionCounter {
  private var origin: Double?
  private(set) var bins: [Int] = []
  private let capacity = 3600
  mutating func record(at now: Double) {
    guard now.isFinite else { return }
    if origin == nil { origin = now }
    var second = Int(Swift.max(0, now - (origin ?? now)))
    if second >= capacity {
      let advance = second - capacity + 1
      if advance >= bins.count { bins = [] } else { bins.removeFirst(advance) }
      origin = (origin ?? now) + Double(advance)
      second = capacity - 1
    }
    if bins.count <= second {
      bins.append(contentsOf: repeatElement(0, count: second - bins.count + 1))
    }
    bins[second] += 1
  }
}
