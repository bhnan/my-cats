import Foundation
import PetPackKit

/// Resolves authored handling variants without relying on clip filenames.
public enum HandlingClipSelector {
  public enum Mode: Sendable { case lift, hold }
  public enum Selection: Equatable, Sendable {
    case animated(intro: String, loop: String, outro: String, fadeToRest: Bool)
    case staticLift
    case unavailable
  }
  public static func select(
    character: CharacterPackage, pose: String, mode: Mode, activeClip: String? = nil
  ) -> Selection {
    guard character.format == "meowyard.character/2" else {
      return mode == .lift ? .staticLift : .unavailable
    }
    let prefix = mode == .lift ? "handle.lift." : "handle.hold."
    func clips(_ suffix: String) -> [CharacterClip] {
      character.clips.filter { $0.capabilities.contains(prefix + suffix) }
    }
    guard let loop = clips("loop").first, let outro = clips("out").first else {
      return mode == .lift ? .staticLift : .unavailable
    }
    let intros = clips("in")
    let activeCapabilities =
      character.clips.first(where: { $0.id == activeClip })?.capabilities ?? []
    let exceptional = activeCapabilities.contains { capability in
      ["fear.startle", "fear.cower", "play.strike", "move.jump", "handle."].contains {
        capability.hasPrefix($0)
      }
    }
    if !exceptional, let intro = intros.first(where: { $0.fromPose == pose }) {
      return .animated(intro: intro.id, loop: loop.id, outro: outro.id, fadeToRest: false)
    }
    // Other poses have no authored entry; jump directly to the held loop.
    return .animated(intro: loop.id, loop: loop.id, outro: outro.id, fadeToRest: true)
  }
}
