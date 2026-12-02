import Core
import Foundation

/// Owns folder claims, scheduling and invalidation. Body is read via a Core
/// protocol and actions are requested through the platform-independent engine.
@MainActor public final class ObjectCoordinator {
  public struct Assignment {
    public let claim: FolderClaim
    public let estimatedSeconds: Double
    public let timeoutSeconds: Double
  }
  private var director: FolderDirector
  private var reservations = FolderReservations()
  public var onDiagnostic: ((String) -> Void)?

  public var occupiedFolderIDs: Set<String> { Set(reservations.claims.values.map { $0.folder.id }) }
  public init(interval: Double, seed: UInt64) {
    director = FolderDirector(interval: interval, seed: seed)
  }
  @discardableResult public func release(actor: String) -> FolderClaim? {
    reservations.release(actor: actor)
  }
  public func reconcile(snapshot: WorldSnapshot, engine: ScriptEngine?, now: Double)
    -> [FolderClaim]
  {
    let removed = reservations.reconcile(snapshot)
    for claim in removed {
      engine?.cancelObject(
        actor: claim.actor, scriptID: claim.script, at: now,
        reason: "folder hidden, moved or deleted")
    }
    return removed
  }
  public func cleanup(engine: ScriptEngine, now: Double) {
    for (actor, claim) in reservations.claims
    where !engine.isScheduled(actor: actor, scriptID: claim.script) {
      _ = reservations.release(actor: actor)
      engine.cancelObject(
        actor: actor, scriptID: claim.script, at: now, reason: "no longer scheduled")
    }
  }
  public func selectAndReserve(
    now: Double, engine: ScriptEngine, scripts: [ScriptDefinition], actors: [MindActor],
    eligible: Set<String>, characters: [any SocialCharacterView], snapshot: WorldSnapshot,
    forRelocation: Bool = false
  ) -> Assignment? {
    var estimates: [String: Double] = [:]
    var exclusions: [String] = []
    let diagnostic: ((String) -> Void)? = { exclusions.append($0) }
    var selected = false
    defer {
      if forRelocation {
      var counts: [String: Int] = [:]
      for line in exclusions {
        let reason = line.components(separatedBy: "reason=").last?.split(separator: " ").first.map(String.init) ?? "unknown"
        counts[reason, default: 0] += 1
      }
      let summary = counts.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
      onDiagnostic?("folder excluded actor=\(eligible.sorted().joined(separator: ",")) summary {\(summary)}" + (!selected ? " candidates=[\(exclusions.joined(separator: ";"))]" : ""))
      }
    }
    func key(_ claim: FolderClaim) -> String {
      "\(claim.actor)|\(claim.folder.id)|\(claim.place.rawValue)|\(claim.script)"
    }
    guard
      let claim = director.select(
        now: now, scripts: scripts, actors: actors, eligible: eligible, snapshot: snapshot,
        reservations: reservations, onExcluded: diagnostic, isReachable: { claim in
          guard let actor = actors.first(where: { $0.id == claim.actor }),
            let script = scripts.first(where: { $0.id == claim.script }),
            engine.matches(script, actor, now)
          else {
            diagnostic?("folder excluded actor=\(claim.actor) script=\(claim.script) folder=\(claim.folder.id) place=\(claim.place.rawValue) foot=(\(claim.foot.x),\(claim.foot.y)) reason=script_ineligible")
            return false
          }
          guard let character = characters.first(where: { $0.socialID == claim.actor }) else {
            diagnostic?("folder excluded actor=\(claim.actor) script=\(claim.script) folder=\(claim.folder.id) place=\(claim.place.rawValue) foot=(\(claim.foot.x),\(claim.foot.y)) reason=missing_character")
            return false
          }
          do {
            estimates[key(claim)] = try character.estimatedFolderArrivalSeconds(
              to: claim.foot, available: snapshot.available, sleeping: claim.script == "folder_nap")
            return true
          } catch {
            diagnostic?("folder excluded actor=\(claim.actor) script=\(claim.script) folder=\(claim.folder.id) place=\(claim.place.rawValue) foot=(\(claim.foot.x),\(claim.foot.y)) reason=unreachable detail=\(error)")
            return false
          }
        }, bypassInterval: forRelocation),
      let actor = actors.first(where: { $0.id == claim.actor }),
      let estimate = estimates[key(claim)],
      reservations.reserve(claim)
    else { return nil }
    let facing: Facing? = claim.place == .left ? .right
      : (claim.place == .right ? .left : (claim.place == .below ? actor.facing : nil))
    let timeout = min(90, estimate * 1.5 + 5)
    if engine.requestObject(
      scriptID: claim.script, actor: actor, point: claim.foot, facing: facing,
      arrivalTimeout: timeout, at: now, asRelocation: forRelocation)
    {
      director.committed(claim, at: now)
      selected = true
      return Assignment(claim: claim, estimatedSeconds: estimate, timeoutSeconds: timeout)
    }
    _ = reservations.release(actor: claim.actor)
    return nil
  }
}
