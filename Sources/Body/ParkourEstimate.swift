import Core
import Foundation

extension CharacterMover {
  /// Runs the actual Body state machine on a value copy at 24 Hz. This includes
  /// authored rates, gait intro/outro, safe loop boundary and mirror fade.
  /// The caller uses the same ParkourInstruction list for actual execution.
  public func estimateParkour(_ instructions: [ParkourInstruction]) throws -> Double {
    var copy = self
    var frames = 0
    let maxFrames = 24 * 120
    func advance(_ condition: (CharacterMover) -> Bool) throws {
      while !condition(copy) {
        guard frames < maxFrames else { throw BodyError.invalidRoute }
        _ = try copy.tick()
        frames += 1
      }
    }
    if copy.isMoving {
      try copy.stop()
      try advance { !$0.isMoving }
    }
    for instruction in instructions {
      switch instruction {
      case .play(let capability):
        if capability == "zoom.in" && copy.parkourIntroAlreadySatisfied {
          frames += 1
          continue
        }
        let clips = copy.parkourCharacter.clips.filter { $0.capabilities.contains(capability) }
        guard let clip = clips.first(where: { $0.fromPose == copy.scheduler.pose }) ?? clips.first
        else {
          throw BodyError.missingClip(capability)
        }
        try copy.play(clip.id)
        var seen = false
        while true {
          guard frames < maxFrames else { throw BodyError.invalidRoute }
          _ = try copy.tick()
          frames += 1
          if copy.scheduler.activeClip == clip.id { seen = true }
          if seen && copy.scheduler.activeClip != clip.id { break }
        }
      case .sprint(let target):
        try copy.move(
          to: target, gait: "sprint", speedBodiesPerSecond: 3.5,
          maxSlope: tan(35 * .pi / 180))
        try advance { !$0.isMoving }
      case .jump(let target):
        let cat = copy.parkourCharacter
        let rise =
          (cat.body.jump?.upSittingHeights ?? 2.5) * cat.body.sittingHeight * copy.parkourScale
        let speed = 3.5 * cat.body.length * copy.parkourScale
        let duration = max(0.5, abs(target.x - copy.foot.x) / max(1, speed))
        try copy.jump(to: target, maxRise: rise, duration: duration)
        try advance { !$0.isMoving }
      }
      // Commands are delivered on the next shared tick by the host.
      frames += 1
    }
    return Double(frames) / 24
  }
}
