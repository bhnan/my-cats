import Testing

@testable import PetPackKit

@Test func rejectsInvalidResolutionAspectAndDuration() {
  #expect(throws: PackValidationError.self) {
    try InputValidation.image(width: 511, height: 511, aspect: .square, minimumShortSide: 512)
  }
  #expect(throws: PackValidationError.self) {
    try InputValidation.video(width: 1280, height: 700, aspect: .landscape16x9, duration: 4)
  }
  #expect(throws: PackValidationError.self) {
    try InputValidation.video(width: 720, height: 720, aspect: .square, duration: 0)
  }
}
@Test func acceptsWithinAspectTolerance() throws {
  try InputValidation.image(width: 1010, height: 1000, aspect: .square, minimumShortSide: 512)
  try InputValidation.video(width: 1280, height: 720, aspect: .landscape16x9, duration: 4)
}
