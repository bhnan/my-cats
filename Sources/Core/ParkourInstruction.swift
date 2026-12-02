import Foundation

/// Renderer-independent instructions shared by the planner, Body estimator and script executor.
public enum ParkourInstruction: Equatable, Sendable {
  case play(String)
  case sprint(WorldPoint)
  case jump(WorldPoint)
}
