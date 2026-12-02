import Foundation

public enum VideoTimeSampler {
  /// Selects the nearest source presentation time at each 24 fps output time;
  /// ties select the earlier source frame. Source times are relative to t=0.
  public static func indices(sourceTimes: [Double], duration: Double, frameRate: Double = 24) throws
    -> [Int]
  {
    guard !sourceTimes.isEmpty, sourceTimes.allSatisfy({ $0.isFinite && $0 >= 0 }),
      zip(sourceTimes, sourceTimes.dropFirst()).allSatisfy({ $0 <= $1 })
    else { throw PackValidationError("video.timestamps", "must be nonempty, finite and ordered") }
    guard duration.isFinite, duration > 0, frameRate.isFinite, frameRate > 0 else {
      throw PackValidationError("video.duration", "duration and output frame rate must be positive")
    }
    let count = Int(ceil(duration * frameRate))
    var result: [Int] = []
    result.reserveCapacity(count)
    var source = 0
    for index in 0..<count {
      let time = Double(index) / frameRate
      while source + 1 < sourceTimes.count
        && abs(sourceTimes[source + 1] - time) < abs(sourceTimes[source] - time)
      { source += 1 }
      result.append(source)
    }
    return result
  }
}
