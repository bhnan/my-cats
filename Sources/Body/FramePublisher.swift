import Core

/// Body drives the stage only through the Core protocol; the app retains the publisher.
@MainActor public final class FramePublisher {
  private weak var stage: (any StageSurface)?
  public init(stage: any StageSurface) { self.stage = stage }
  public func publish(_ presentations: [CharacterPresentation]) throws {
    try stage?.present(presentations)
  }
}
