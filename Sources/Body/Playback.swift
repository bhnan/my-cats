import Core
import Foundation
import PetPackKit

/// One scheduler is driven by the shared 24 Hz clock, never by its own timer.
public struct PlaybackScheduler {
  public let character: CharacterPackage
  public private(set) var pose: String
  public private(set) var activeClip: String?
  public private(set) var segmentIndex = 0
  public private(set) var frameIndex = 0
  private var pending: String?
  private var queue: [String] = []
  private var endingGait = false
  private var finishGaitWithoutNextClip = false
  private var previous: FrameReference?
  private var lastShown: FrameReference?
  private var exitFade = 0
  private var fadeLength = 0
  private var fadeIndex = 0
  /// Fractional source-frame progress on the shared 24 Hz clock.
  private var rateRemainder = 0.0
  private var requestedHandlingRate: (clip: String, rate: Double)?
  private var activeHandlingRate: Double?
  private var frozenForHandling = false
  private var completedHandlingClips: [String] = []
  public mutating func takeCompletedHandlingClips() -> [String] {
    let result = completedHandlingClips
    completedHandlingClips.removeAll()
    return result
  }

  public init(character: CharacterPackage, pose: String) {
    self.character = character
    self.pose = pose
  }
  public mutating func request(_ clip: String) throws {
    guard character.clips.contains(where: { $0.id == clip }) else {
      throw BodyError.missingClip(clip)
    }
    pending = clip
    finishGaitWithoutNextClip = false
    queue = []
    requestedHandlingRate = nil
  }
  /// Finish a behavior-owned gait at its authored pose without requesting rest.
  /// Like ordinary interruption, this waits for the current loop and outro.
  public mutating func finishGaitAtPose() throws {
    guard let id = activeClip, let clip = lookup(id), clip.type == .gait else {
      throw BodyError.invalidRoute
    }
    pending = nil
    queue = []
    finishGaitWithoutNextClip = true
  }
  /// Cancel a previously scheduled gait exit while still in its loop.
  public mutating func continueGaitLoop() throws {
    guard let id = activeClip, let clip = lookup(id), clip.type == .gait,
      clip.segments.indices.contains(segmentIndex), clip.segments[segmentIndex].name == "loop"
    else { throw BodyError.invalidRoute }
    pending = nil
    queue = []
    finishGaitWithoutNextClip = false
    endingGait = false
  }
  /// In/out use their own bounded wall durations; loop remains at source rate.
  public mutating func requestHandlingTransition(_ clipID: String) throws {
    guard let clip = character.clips.first(where: { $0.id == clipID }) else {
      throw BodyError.missingClip(clipID)
    }
    let caps = Set(clip.capabilities)
    let entry = caps.contains("handle.lift.in") || caps.contains("handle.hold.in")
    let exit =
      caps.contains("handle.lift.out") || caps.contains("handle.hold.out")
      || caps.contains("handle.hold.escape")
    let loop = caps.contains("handle.lift.loop") || caps.contains("handle.hold.loop")
    guard entry || exit || loop else { throw BodyError.missingClip(clipID) }
    let frames = clip.segments.reduce(0) { $0 + $1.frames }
    let rate =
      entry
      ? max(clip.playbackRate ?? 1, Double(frames) / 6)
      : exit ? max(clip.playbackRate ?? 1, Double(frames) / 24) : 1
    try request(clipID)
    requestedHandlingRate = (clipID, rate)
  }
  /// The hand channel overrides ordinary safe-point waiting. It crossfades
  /// from the last displayed frame into the selected, authored entry variant.
  public mutating func interruptForHandling(_ clipID: String) throws {
    guard let clip = character.clips.first(where: { $0.id == clipID }),
      clip.capabilities.contains(where: {
        ["handle.lift.in", "handle.hold.in", "handle.lift.loop", "handle.hold.loop"].contains($0)
      })
    else { throw BodyError.missingClip(clipID) }
    let outgoing = lastShown
    completedHandlingClips.removeAll()
    try requestHandlingTransition(clipID)
    pose = clip.fromPose
    activeClip = nil
    previous = outgoing
    exitFade = outgoing == nil ? 0 : (clip.type == .loop ? 3 : 4)
    endingGait = false
  }
  /// Emergency platform removal: start the authored air loop immediately,
  /// retaining the last image for a crossfade rather than playing takeoff.
  public mutating func beginEmergencyFall(_ clipID: String) throws {
    guard let clip = character.clips.first(where: { $0.id == clipID }),
      clip.capabilities.contains("move.jump"),
      character.poses.contains(where: { $0.name == clip.fromPose && $0.purpose == .air }),
      clip.fromPose == clip.toPose
    else { throw BodyError.missingClip(clipID) }
    let outgoing = lastShown
    try request(clipID)
    pose = clip.fromPose
    activeClip = nil
    previous = outgoing
    exitFade = outgoing == nil ? 0 : 4
    endingGait = false
  }
  /// A v1/missing-lift fallback holds the first resting frame, without sway.
  public mutating func freezeRestForHandling() throws {
    guard let rest = character.poses.first(where: { $0.purpose == .rest }),
      let idle = character.clips.first(where: { $0.id == "idle" && $0.fromPose == rest.name })
    else { throw BodyError.missingClip("idle") }
    let outgoing = lastShown
    try request(idle.id)
    pose = rest.name
    activeClip = nil
    previous = outgoing
    exitFade = outgoing == nil ? 0 : 4
    frozenForHandling = true
  }
  public mutating func unfreezeHandling() { frozenForHandling = false }
  public mutating func hardCutAfterRecovery() {
    frozenForHandling = false
    previous = nil
    lastShown = nil
    exitFade = 0
    fadeLength = 0
    fadeIndex = 0
    completedHandlingClips.removeAll()
  }
  private func lookup(_ id: String) -> CharacterClip? { character.clips.first { $0.id == id } }
  private func reference(_ clip: CharacterClip, _ segment: Int, _ frame: Int) -> FrameReference {
    let offset = clip.segments.prefix(segment).reduce(0) { $0 + $1.frames }
    return FrameReference(
      clip: clip.id, segment: clip.segments[segment].name, frame: frame, maskFrame: offset + frame)
  }
  private mutating func startNext() throws {
    if queue.isEmpty, let requested = pending {
      queue = try ActionGraph(character: character).path(from: pose, toClip: requested)
      pending = nil
    }
    guard !queue.isEmpty else {
      activeClip = nil
      return
    }
    let next = queue.removeFirst()
    guard let clip = lookup(next), let segment = clip.segments.first else {
      throw BodyError.missingClip(next)
    }
    activeClip = next
    if let requested = requestedHandlingRate, requested.clip == next {
      activeHandlingRate = requested.rate
      requestedHandlingRate = nil
    } else {
      activeHandlingRate = nil
    }
    segmentIndex = 0
    frameIndex = 0
    rateRemainder = 0
    endingGait = false
    let fade = max(
      exitFade,
      clip.transitions.first { $0.from == clip.fromPose && $0.to == segment.name }?.crossfadeFrames
        ?? 0)
    exitFade = 0
    if previous != nil && fade > 0 {
      fadeLength = fade
      fadeIndex = 0
    } else {
      fadeLength = 0
    }
  }
  /// Best known next segment, used only as an advisory predecode hint.
  public var predictedNext: (clip: String, segment: String)? {
    get throws {
      guard let id = activeClip, let clip = lookup(id), clip.segments.indices.contains(segmentIndex)
      else { return nil }
      let segment = clip.segments[segmentIndex]
      if segment.name == "loop" {
        if clip.type == .gait && (pending != nil || finishGaitWithoutNextClip),
          let outro = clip.segments.first(where: { $0.name == "outro" })
        {
          return (id, outro.name)
        }
        if pending == nil { return (id, "loop") }
      } else if segmentIndex + 1 < clip.segments.count && !endingGait {
        return (id, clip.segments[segmentIndex + 1].name)
      }
      let nextID: String?
      if let queued = queue.first {
        nextID = queued
      } else if let pending {
        nextID = try ActionGraph(character: character).path(from: clip.toPose, toClip: pending)
          .first
      } else {
        nextID = nil
      }
      guard let nextID, let next = lookup(nextID), let first = next.segments.first else {
        return nil
      }
      return (nextID, first.name)
    }
  }
  /// Visible frame and optional outgoing frame/opacity for a crossfade.
  public struct Frame: Equatable, Sendable {
    public let current: FrameReference
    public let outgoing: FrameReference?
    public let opacity: Double
    public let segmentFrames: Int
    public init(
      current: FrameReference, outgoing: FrameReference?, opacity: Double, segmentFrames: Int
    ) {
      self.current = current
      self.outgoing = outgoing
      self.opacity = opacity
      self.segmentFrames = segmentFrames
    }
  }
  public mutating func tick() throws -> Frame? {
    if let id = activeClip, let clip = lookup(id), pending != nil,
      clip.type != .gait, clip.segments[segmentIndex].name == "loop"
    {
      let segment = clip.segments[segmentIndex]
      var outgoing = lastShown ?? reference(clip, segmentIndex, frameIndex)
      let fade: Int?
      if let ranges = clip.exitRanges {
        func eligible(_ frame: Int) -> Bool {
          ranges.contains { $0.start <= frame && frame < $0.end }
        }
        if outgoing.clip == id && outgoing.segment == "loop" && eligible(outgoing.frame) {
          fade = 4
        } else if eligible(frameIndex) {
          outgoing = reference(clip, segmentIndex, frameIndex)
          fade = 4
        } else if (1..<12).contains(where: { eligible((frameIndex + $0) % segment.frames) }) {
          fade = nil
        } else {
          fade = 8
        }
      } else {
        fade = 8
      }
      if let fade {
        previous = outgoing
        pose = clip.fromPose
        queue = []
        activeClip = nil
        exitFade = fade
      }
    }
    if activeClip == nil { try startNext() }
    guard let id = activeClip, let clip = lookup(id) else { return nil }
    let segment = clip.segments[segmentIndex]
    let current = reference(clip, segmentIndex, frameIndex)
    let outgoing = fadeLength > 0 ? previous : nil
    let opacity = fadeLength > 0 ? min(1, Double(fadeIndex + 1) / Double(fadeLength)) : 1
    let result = Frame(
      current: current, outgoing: outgoing, opacity: opacity, segmentFrames: segment.frames)
    lastShown = current
    if fadeLength > 0 {
      fadeIndex += 1
      if fadeIndex >= fadeLength {
        fadeLength = 0
        previous = nil
      }
    }
    if frozenForHandling { return result }
    let requestedRate = activeHandlingRate ?? clip.playbackRate ?? 1
    let upper = activeHandlingRate == nil ? 2.0 : Double.greatestFiniteMagnitude
    let rate = requestedRate.isFinite ? max(1, min(upper, requestedRate)) : 1
    rateRemainder += rate
    let step = Int(rateRemainder)
    rateRemainder -= Double(step)
    frameIndex += step
    guard frameIndex >= segment.frames else { return result }
    let overflow = frameIndex - segment.frames
    let last = current
    if segment.name == "loop" {
      if clip.type == .gait && (pending != nil || finishGaitWithoutNextClip) {
        endingGait = true
        if let outro = clip.segments.firstIndex(where: { $0.name == "outro" }) {
          let fade =
            clip.transitions.first { $0.from == segment.name && $0.to == "outro" }?.crossfadeFrames
            ?? 0
          if fade > 0 {
            previous = last
            fadeLength = fade
            fadeIndex = 0
          }
          segmentIndex = outro
          frameIndex = min(overflow, max(0, clip.segments[outro].frames - 1))
          return result
        }
        pose = clip.toPose
        activeClip = nil
        finishGaitWithoutNextClip = false
        previous = last
        queue = []
        return result
      }
      frameIndex = overflow % segment.frames
      let fade =
        clip.transitions.first { $0.from == "loop" && $0.to == "loop" }?.crossfadeFrames ?? 0
      if fade > 0 {
        previous = last
        fadeLength = fade
        fadeIndex = 0
      }
      return result
    }
    if segmentIndex + 1 < clip.segments.count && !endingGait {
      let next = clip.segments[segmentIndex + 1].name
      let fade =
        clip.transitions.first { $0.from == segment.name && $0.to == next }?.crossfadeFrames ?? 0
      if fade > 0 {
        previous = last
        fadeLength = fade
        fadeIndex = 0
      }
      segmentIndex += 1
      frameIndex = min(overflow, max(0, clip.segments[segmentIndex].frames - 1))
      return result
    }
    exitFade =
      clip.transitions.first { $0.from == segment.name && $0.to == clip.toPose }?.crossfadeFrames
      ?? 0
    pose = clip.toPose
    if clip.capabilities.contains(where: { $0.hasPrefix("handle.") }) {
      completedHandlingClips.append(clip.id)
    }
    activeClip = nil
    finishGaitWithoutNextClip = false
    previous = last
    return result
  }
}
