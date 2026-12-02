import Testing

@testable import PetPackKit

@Test func separatesTwoSubjectsAtLowestMiddleColumn() throws {
  let w = 100
  let h = 50
  var a = [UInt8](repeating: 0, count: w * h)
  for y in 10..<40 {
    for x in 10..<40 { a[y * w + x] = 255 }
    for x in 60..<90 { a[y * w + x] = 255 }
  }
  let split = try PairSeparation.split(AlphaMask(width: w, height: h, alpha: a))
  #expect(split.x >= 40 && split.x < 60)
  #expect(split.columnForeground == 0)
}
@Test func overlappingPairRequiresOverride() {
  let w = 100
  let h = 50
  var a = [UInt8](repeating: 0, count: w * h)
  for y in 10..<40 { for x in 10..<90 { a[y * w + x] = 255 } }
  #expect(throws: PackValidationError.self) {
    try PairSeparation.split(AlphaMask(width: w, height: h, alpha: a))
  }
}
@Test func assignmentRequiresConfidence() throws {
  let result = try PairSeparation.assign(
    left: [0.9, 0.1], right: [0.1, 0.9], references: ["a": [[1, 0]], "b": [[0, 1]]])
  #expect(result.leftID == "a" && result.rightID == "b")
  #expect(result.confidence > 0.1)
  #expect(throws: PackValidationError.self) {
    try PairSeparation.assign(
      left: [0.5, 0.5], right: [0.5, 0.5], references: ["a": [[1, 0]], "b": [[0, 1]]])
  }
}
