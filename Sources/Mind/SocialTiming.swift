import Foundation

public enum SocialTiming {
  public static func arrivalTimeout(estimates: [String: Double]) -> Double? {
    guard !estimates.isEmpty, estimates.values.allSatisfy({ $0.isFinite && $0 >= 0 }) else {
      return nil
    }
    return min(90, (estimates.values.max() ?? 0) * 1.5 + 5)
  }
  /// Override only approach-move nodes and their container deadlines for this
  /// particular casting. Stored script files remain unchanged.
  public static func preparing(_ original: ScriptDefinition, estimates: [String: Double])
    -> ScriptDefinition?
  {
    guard let timeout = arrivalTimeout(estimates: estimates) else { return nil }
    func adjust(_ input: ScriptStep) -> (ScriptStep, Bool) {
      var step = input
      var has = step.kind == .goto
      if let children = step.steps {
        let changed = children.map(adjust)
        step.steps = changed.map(\.0)
        has = has || changed.contains(where: { $0.1 })
      }
      if has && [.goto, .parallel, .repeat].contains(step.kind) { step.timeoutSec = timeout }
      return (step, has)
    }
    var script = original
    script.steps = original.steps.map { adjust($0).0 }
    return script
  }
}
