import Foundation

public enum InputValidation {
  public enum Aspect { case square, landscape16x9 }
  public static func image(width: Int, height: Int, aspect: Aspect?, minimumShortSide: Int) throws {
    guard width > 0, height > 0 else {
      throw PackValidationError("image.size", "dimensions must be positive")
    }
    guard min(width, height) >= minimumShortSide else {
      throw PackValidationError(
        "image.size", "short side must be at least \(minimumShortSide) pixels")
    }
    if let aspect {
      let expected = aspect == .square ? 1.0 : 16.0 / 9.0
      let ratio = Double(width) / Double(height)
      guard abs(ratio / expected - 1) <= 0.02 else {
        throw PackValidationError(
          "image.aspect", "aspect ratio must be within 2% of \(aspect == .square ? "1:1" : "16:9")")
      }
    }
  }
  public static func video(width: Int, height: Int, aspect: Aspect, duration: Double) throws {
    guard duration.isFinite, duration > 0 else {
      throw PackValidationError("video.duration", "must be positive")
    }
    do { try image(width: width, height: height, aspect: aspect, minimumShortSide: 720) } catch let
      error as PackValidationError
    {
      throw PackValidationError(
        error.field.replacingOccurrences(of: "image.", with: "video."), error.reason)
    }
  }
}
