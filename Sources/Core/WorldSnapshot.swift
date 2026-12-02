import Foundation

/// Immutable screen-space values in AppKit points, main-screen bottom-left origin.
public struct WorldWindow: Equatable, Sendable {
  public let ownerPID: Int32, number: UInt32, bounds: WorldRect
  public init(ownerPID: Int32, number: UInt32, bounds: WorldRect) {
    self.ownerPID = ownerPID
    self.number = number
    self.bounds = bounds
  }
}
public struct WorldFolder: Equatable, Sendable {
  /// Opaque Finder identity; never a title and never needed for opening the item.
  public let id: String, bounds: WorldRect
  public init(id: String, bounds: WorldRect) {
    self.id = id
    self.bounds = bounds
  }
}
public struct WorldSnapshot: Equatable, Sendable {
  public let available: WorldRect, frontWindow: WorldWindow?, folders: [WorldFolder],
    foldersAuthorized: Bool
  /// Front-to-back ordinary windows, positions only; never titles.
  public let windows: [WorldWindow]
  public init(
    available: WorldRect, frontWindow: WorldWindow?, folders: [WorldFolder],
    foldersAuthorized: Bool,
    windows: [WorldWindow] = []
  ) {
    self.available = available
    self.frontWindow = frontWindow
    self.folders = folders
    self.foldersAuthorized = foldersAuthorized
    self.windows = windows
  }
}
