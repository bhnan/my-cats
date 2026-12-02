import Testing

@testable import PetPackKit

@Test func catTemplateRequiresIdleAndWalk() {
  #expect(throws: CatTemplateError.missingFile("walk.mp4 or .mov")) {
    try CatTemplate.select(availableFiles: ["idle.mp4"])
  }
}
@Test func catTemplateBuildsCorrectCapabilitiesAndTransitions() throws {
  let files: Set<String> = [
    "idle.mp4", "walk.mp4", "stand_up.mp4", "sit_down.mp4", "base_front.png", "base_side.png",
    "bat.mp4",
  ]
  let clips = try CatTemplate.select(availableFiles: files)
  let bat = try #require(clips.first { $0.id == "bat" })
  #expect(bat.capability == "play.strike.forward")
  #expect(bat.fromPose == "side" && bat.toPose == "side")
  #expect(try #require(clips.first { $0.id == "walk" }).type == "gait")
}
@Test func catTemplateDetectsUnreachablePoses() {
  let files: Set<String> = [
    "idle.mp4", "walk.mp4", "stand_up.mp4", "base_front.png", "base_side.png",
  ]
  #expect(throws: CatTemplateError.unreachablePose("side")) {
    try CatTemplate.select(availableFiles: files)
  }
}

@Test func catTemplateAcceptsMOVInsteadOfMP4() throws {
  let files: Set<String> = [
    "idle.mov", "walk.mov", "stand_up.mov", "sit_down.mov", "base_front.png", "base_side.png",
  ]
  let clips = try CatTemplate.select(availableFiles: files)
  #expect(try #require(clips.first { $0.id == "idle" }).filename == "idle.mov")
  #expect(try #require(clips.first { $0.id == "walk" }).filename == "walk.mov")
}

@Test func missingGripVariantsRecordSixFrameFallbacks() throws {
  let names: Set<String> = [
    "idle.mp4", "walk.mp4", "base_front.png", "base_side.png", "base_sleep.png", "base_dangle.png",
    "base_held.png", "stand_up.mp4", "sit_down.mp4", "lie_down.mp4", "wake_up.mp4",
    "pickup_sit.mp4", "land.mp4", "hold_sit.mp4", "hold_down.mp4",
  ]
  let clips = try CatTemplate.select(availableFiles: names)
  let fallback = CatTemplate.missingVariantFallbacks(clips)
  #expect(fallback.count == 4)
  #expect(fallback.allSatisfy { $0.crossfadeFrames == 6 })
  #expect(fallback.contains { $0.fromPose == "sleep" && $0.clip == "pickup_sit" })
  #expect(fallback.contains { $0.fromPose == "side" && $0.clip == "hold_sit" })
}
