import Core
import Foundation

/// Receives Body's frame commands after the app has supplied their decoded surfaces.
@MainActor public final class StageBridge: StageSurface {
  private var window: StageWindow
  private var sprites: [String: StageSprite] = [:]
  private var transition: StagePairTransition?, pair: StageSprite?
  private var hidden: Set<String> = []
  private var primaryID: UInt32?
  private var otherWindows: [UInt32: StageWindow] = [:]
  private var actorDisplays: [String: UInt32] = [:]
  private var lastSecondary: [UInt32: [StageSprite]] = [:]
  private var lastPrimary: [StageSprite] = []
  private var revisions: [UInt32: UInt64] = [:]
  private var previouslyVisible: Set<UInt32> = []
  public var onEvent: ((StageEvent) -> Void)?
  public var onDisplayPresent: ((UInt32, [String]) -> Void)?
  public init(window: StageWindow) { self.window = window }
  /// The animation clock and Body stay intact when an OS session transition
  /// requires a fresh normal-space window.
  public func replacePrimaryWindow(_ replacement: StageWindow) {
    window = replacement
    lastPrimary = []
    lastSecondary.removeAll()
    revisions.removeAll()
    previouslyVisible.removeAll()
  }
  /// The host supplies screen ownership; Stage never creates another clock.
  public func configureDisplays(
    primaryID: UInt32, others: [UInt32: StageWindow], actorDisplays: [String: UInt32]
  ) {
    if self.primaryID == primaryID, self.actorDisplays == actorDisplays,
      otherWindows.count == others.count,
      others.allSatisfy({ otherWindows[$0.key] === $0.value })
    {
      return
    }
    if self.primaryID != primaryID {
      lastPrimary = []
      lastSecondary.removeAll()
      revisions.removeAll()
      previouslyVisible.removeAll()
    }
    self.primaryID = primaryID
    otherWindows = others
    self.actorDisplays = actorDisplays
    lastSecondary = lastSecondary.filter { others[$0.key] != nil }
    revisions = revisions.filter { $0.key == primaryID || others[$0.key] != nil }
  }
  public func prepare(
    _ sprites: [StageSprite], hidden: Set<String> = [], transition: StagePairTransition? = nil,
    pair: StageSprite? = nil
  ) {
    self.sprites = Dictionary(uniqueKeysWithValues: sprites.map { ($0.id, $0) })
    self.hidden = hidden
    self.transition = transition
    self.pair = pair
  }
  public func present(_ characters: [CharacterPresentation]) throws {
    let ordered = try characters.map { command -> StageSprite in
      guard let sprite = sprites[command.id], sprite.foot == command.foot,
        sprite.facing == command.facing, sprite.reference == command.frame
      else {
        throw StageDecodeError.message(
          "prepared frame does not match Body command for \(command.id)")
      }
      return sprite
    }
    guard let primaryID else {
      try window.present(
        ordered.filter { !hidden.contains($0.id) }, transition: transition, pair: pair,
        pairShadows: pair == nil ? [] : ordered.filter { hidden.contains($0.id) })
      return
    }
    func onScreen(_ sprite: StageSprite, _ id: UInt32) -> Bool {
      (actorDisplays[sprite.id] ?? primaryID) == id
    }
    let primary = ordered.filter { onScreen($0, primaryID) }
    // A joint sequence stays on the screen of its actors.
    let pairScreen =
      ordered.first(where: { hidden.contains($0.id) }).map {
        actorDisplays[$0.id] ?? primaryID
      } ?? primaryID
    let primaryVisible = primary.filter { !hidden.contains($0.id) }
    let primarySame =
      lastPrimary.count == primaryVisible.count
      && zip(lastPrimary, primaryVisible)
        .allSatisfy { $0.hasSameRenderState(as: $1) }
    let primaryHasPair = pairScreen == primaryID && (pair != nil || transition != nil)
    let primaryHasContent = !primaryVisible.isEmpty || window.hasForegroundSprites || primaryHasPair
    if (primaryHasContent || previouslyVisible.contains(primaryID))
      && (!primarySame || revisions[primaryID] != window.foregroundRevision || primaryHasPair
        || (window.debugEnabled && primaryHasContent))
    {
      try window.present(
        primaryVisible, transition: pairScreen == primaryID ? transition : nil,
        pair: pairScreen == primaryID ? pair : nil,
        pairShadows: pairScreen == primaryID && pair != nil
          ? primary.filter { hidden.contains($0.id) } : [])
      lastPrimary = primaryVisible
      revisions[primaryID] = window.foregroundRevision
      onDisplayPresent?(primaryID, primaryVisible.map(\.id) + window.foregroundIDs)
    }
    if primaryHasContent {
      previouslyVisible.insert(primaryID)
    } else {
      previouslyVisible.remove(primaryID)
    }
    window.setInputMonitoring(
      !primaryVisible.isEmpty || primaryHasPair || window.hasInteractiveContent
        || window.isCapturingPointer)
    for (id, other) in otherWindows {
      let group = ordered.filter { onScreen($0, id) }
      let visible = group.filter { !hidden.contains($0.id) }
      let prior = lastSecondary[id] ?? []
      let same =
        prior.count == visible.count
        && zip(prior, visible).allSatisfy {
          $0.hasSameRenderState(as: $1)
        }
      let hasPair = pairScreen == id && (pair != nil || transition != nil)
      let hasContent = !visible.isEmpty || other.hasForegroundSprites || hasPair
      if (hasContent || previouslyVisible.contains(id))
        && (!same || revisions[id] != other.foregroundRevision || hasPair
          || (other.debugEnabled && hasContent))
      {
        try other.present(
          visible, transition: pairScreen == id ? transition : nil,
          pair: pairScreen == id ? pair : nil,
          pairShadows: hasPair && pair != nil ? group.filter { hidden.contains($0.id) } : [])
        lastSecondary[id] = visible
        revisions[id] = other.foregroundRevision
        onDisplayPresent?(id, visible.map(\.id) + other.foregroundIDs)
      }
      if hasContent { previouslyVisible.insert(id) } else { previouslyVisible.remove(id) }
      other.setInputMonitoring(
        !visible.isEmpty || hasPair || other.hasInteractiveContent || other.isCapturingPointer)
    }
  }
  public func handle(_ event: StageEvent) { onEvent?(event) }
}
