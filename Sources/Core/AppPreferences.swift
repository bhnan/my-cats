import Foundation

public struct AppPreferences: Codable, Equatable, Sendable {
  public enum Size: String, Codable, CaseIterable, Sendable {
    case small, medium, large
    /// Temporary display heights in screen points; medium is the specified default.
    public var sittingHeight: Double {
      switch self {
      case .small: return 120
      case .medium: return 160
      case .large: return 200
      }
    }
  }
  public enum Activity: String, Codable, CaseIterable, Sendable { case low, medium, high }
  public var size: Size = .medium
  public var activity: Activity = .low
  /// Core Graphics display ID; nil means the main screen.
  public var displayID: UInt32?
  /// Legacy settings did not record whether display choice was intentional.
  /// Treat them as automatic until a display is explicitly reselected.
  public var explicitDisplaySelection: Bool?
  public var preferredDisplayID: UInt32? {
    explicitDisplaySelection == true ? displayID : nil
  }
  public var foldersEnabled: Bool = true
  /// Missing in first-version settings means enabled.
  public var quickActionsEnabled: Bool?
  public var showQuickActions: Bool { quickActionsEnabled ?? true }
  public var interestBubblesEnabled: Bool?
  public var showInterestBubbles: Bool { interestBubblesEnabled ?? true }
  public var visible: [String: Bool] = [:]
  public var displayNames: [String: String] = [:]
  public init() {}
}

/// Isolated UserDefaults-backed preferences. Login-item state is managed by
/// ServiceManagement and is deliberately not inferred from a stored Boolean.
public struct PreferencesStore {
  private let defaults: UserDefaults, key: String
  public init(defaults: UserDefaults = .standard, key: String = "mycats.preferences.v1") {
    self.defaults = defaults
    self.key = key
  }
  public func load() throws -> AppPreferences {
    guard let data = defaults.data(forKey: key) else { return AppPreferences() }
    return try JSONDecoder().decode(AppPreferences.self, from: data)
  }
  public func save(_ value: AppPreferences) throws {
    defaults.set(try JSONEncoder().encode(value), forKey: key)
  }
}

public struct AppDirectories: Sendable {
  public let root: URL, characters: URL, pairs: URL, toys: URL, scripts: URL, sources: URL
  public init(root: URL) {
    self.root = root
    characters = root.appendingPathComponent("characters", isDirectory: true)
    pairs = root.appendingPathComponent("pairs", isDirectory: true)
    toys = root.appendingPathComponent("toys", isDirectory: true)
    scripts = root.appendingPathComponent("scripts", isDirectory: true)
    sources = root.appendingPathComponent("sources", isDirectory: true)
  }
  public static var standard: AppDirectories {
    AppDirectories(
      root: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
        "Library/Application Support/MyCats", isDirectory: true))
  }
  public func create() throws {
    for url in [root, characters, pairs, toys, scripts, sources] {
      try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
  }
}
