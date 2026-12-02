import Core
import Foundation
import Testing

@testable import Mind

private struct SimResult {
  let due: Double, token: Int, actor: String, social: Bool, action: MindAction?, step: ScriptStep?
}
@Test func thirtyMinuteIntegratedSocialSimulationExercisesFiveScripts() throws {
  let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(
    "Resources/scripts")
  let library = try ScriptLibrary.load(directory: root)
  let scripts = library.scripts.filter { $0.kind == .social }
  let kinds = Dictionary(uniqueKeysWithValues: library.scripts.map { ($0.id, $0.kind) })
  let caps: Set<String> = [
    "idle", "selfcare", "sleep", "react.tap", "react.pet", "move.walk", "social.greet",
  ]
  var actors = [
    MindActor(
      id: "x", tags: ["cat"], capabilities: caps, foot: WorldPoint(x: 300, y: 200), bodyLength: 60),
    MindActor(
      id: "y", tags: ["cat"], capabilities: caps, foot: WorldPoint(x: 400, y: 200), bodyLength: 60),
  ]
  let joint: Set<String> = [
    "joint.groom", "joint.playfight", "joint.cuddle.in", "joint.cuddle.loop", "joint.cuddle.out",
  ]
  let seed = UInt64(ProcessInfo.processInfo.environment["MYCATS_SIM_SEED"] ?? "1") ?? 1
  let engine = ScriptEngine(
    library: library, bounds: WorldRect(minX: 0, minY: 0, maxX: 1500, maxY: 900), seed: seed)
  var director = SocialDirector(seed: seed)
  var queue: [SimResult] = []
  var pairReady = false
  var lastHistory = 0
  var jointCuddleCount = 0
  for tick in 0...3600 {
    let now = Double(tick) / 2
    let due = queue.filter { $0.due <= now }
    queue.removeAll { $0.due <= now }
    var regular: [MindFeedback] = []
    var social: [MindFeedback] = []
    for item in due {
      if let i = actors.firstIndex(where: { $0.id == item.actor }) {
        if case .pose(let value)? = item.action {
          actors[i].state = value == "sleep" ? "sleep" : "idle"
        }
        if case .go? = item.action {
          actors[i].state = "idle"
          pairReady = false
        }
        if let step = item.step {
          if step.kind == .pose { actors[i].state = step.value == "sleep" ? "sleep" : "idle" }
          if step.kind == .goto {
            actors[i].state = "idle"
            pairReady = false
          }
        }
      }
      if item.social {
        social.append(MindFeedback(token: item.token, success: true))
      } else {
        regular.append(MindFeedback(token: item.token, success: true))
      }
    }
    engine.deliver(regular)
    engine.deliverSocial(social)
    let eligible = Set(
      actors.filter { a in engine.reservations[a.id].map { kinds[$0] == .autonomous } ?? true }.map(
        \.id))
    let relation = SocialPair(
      actors: ["x", "y"], capabilities: joint, positioned: pairReady ? ["joint.cuddle.in"] : [])
    let dueCheck = now >= director.nextCheck
    func estimates(_ cast: [String: String]) -> [String: Double] {
      Dictionary(
        uniqueKeysWithValues: cast.values.map { id in
          (id, actors.first(where: { $0.id == id })?.state == "sleep" ? 25 : 15)
        })
    }
    let selection = director.select(
      now: now, scripts: scripts, actors: actors, pairs: [relation], eligible: eligible,
      prepareSeconds: { _, cast in estimates(cast).values.max() })
    if dueCheck {
      print(
        "SOCIAL-CHECK time=\(now) states=\(actors.map(\.state)) ready=\(pairReady) selected=\(selection?.scriptID ?? "none")"
      )
    }
    if let pick = selection, let script = scripts.first(where: { $0.id == pick.scriptID }),
      let prepared = SocialTiming.preparing(script, estimates: estimates(pick.cast)),
      engine.beginSocial(
        prepared, cast: pick.cast, at: now, actors: actors, pairs: [relation],
        estimates: estimates(pick.cast))
    {
      director.committed(pick, at: now)
    }
    for cmd in engine.tick(at: now, actors: actors) {
      if cmd.action == .cancel || cmd.action == .cancelPreservingPose {
        queue.removeAll { $0.actor == cmd.actor && !$0.social }
        continue
      }
      let delay: Double
      switch cmd.action {
      case .go, .goWithGait: delay = 8
      case .pose: delay = 3
      case .play(_, _, let duration, _): delay = duration ?? 5
      case .face, .effect, .chase, .strike: delay = 0.5
      case .consume(_, let duration): delay = duration
      case .cancel, .cancelPreservingPose: delay = 0
      }
      queue.append(
        SimResult(
          due: now + delay, token: cmd.token, actor: cmd.actor, social: false, action: cmd.action,
          step: nil))
    }
    for cmd in engine.tickSocial(at: now, actors: actors) {
      switch cmd.action {
      case .cancel: queue.removeAll { cmd.actors.contains($0.actor) && $0.social }
      case .step(let step):
        if step.kind == .joint && step.value == "joint.cuddle" { jointCuddleCount += 1 }
        let delay: Double =
          step.kind == .goto ? 8 : (step.kind == .pose ? 3 : (step.kind == .joint ? 20 : 2))
        // Joint feedback is one command for both; other built-ins use one actor.
        queue.append(
          SimResult(
            due: now + delay, token: cmd.token, actor: cmd.actors[0], social: true, action: nil,
            step: step))
      }
    }
    if lastHistory < engine.history.count {
      for event in engine.history[lastHistory...]
      where event.script == "sleep_next" && event.event == "complete" { pairReady = true }
      lastHistory = engine.history.count
    }
    #expect(engine.reservations.count <= 2)
  }
  let starts = engine.history.filter {
    $0.event == "start" && scripts.map(\.id).contains($0.script)
  }
  var seen = Set(starts.map(\.script))
  if jointCuddleCount > 0 { seen.insert("cuddle") }
  print("SOCIAL-SIM starts=\(starts.map(\.script)) cuddleJoint=\(jointCuddleCount)")
  #expect(seen == Set(["greeting", "sleep_next", "cuddle", "groom_each_other", "play_fight"]))
}
