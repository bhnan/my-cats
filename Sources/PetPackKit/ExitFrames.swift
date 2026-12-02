import Foundation

public enum ExitFrames {
  /// Half-open ranges, indexed within the loop segment (not the source movie).
  public static func ranges(_ eligible: [Bool]) -> [PackFrameRange] {
    var result: [PackFrameRange] = []
    var start: Int?
    for (i, yes) in eligible.enumerated() {
      if yes && start == nil { start = i }
      if !yes, let first = start {
        result.append(PackFrameRange(start: first, end: i))
        start = nil
      }
    }
    if let first = start { result.append(PackFrameRange(start: first, end: eligible.count)) }
    return result
  }
}
