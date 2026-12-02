import AppKit
import Foundation
import NoctaSkyLight

/// Adapts Nocta's MIT-licensed SkyLightWindow-derived bridge. Never owns a
/// user's window: only a StageWindow created by this application may be passed.
@MainActor public final class LockScreenLayer {
  public enum Failure: Error, CustomStringConvertible {
    case unavailable, spaceCreationFailed(String), invalidWindow(Int)
    public var description: String {
      switch self {
      case .unavailable: "SkyLight framework or required symbol unavailable"
      case .spaceCreationFailed(let reason): reason
      case .invalidWindow(let number): "invalid window number \(number)"
      }
    }
  }
  private let bridge: SkyLightBridge
  public init() throws {
    guard SkyLightBridge.isAvailable else { throw Failure.unavailable }
    guard let bridge = SkyLightBridge() else {
      throw Failure.spaceCreationFailed(SkyLightBridge.lastFailure)
    }
    self.bridge = bridge
  }
  /// These private calls have a void ABI; issuing them is not proof of visibility.
  public func show() { bridge.showSpace() }
  public func attach(_ surface: StageWindow) throws {
    let window = surface.lockLayerWindow
    guard window.windowNumber > 0 else { throw Failure.invalidWindow(window.windowNumber) }
    bridge.adopt(window)
  }
}
