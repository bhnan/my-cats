import Core
import Foundation

public struct FinderQueryFailure: Error, Sendable {
  public let code: Int, message: String
  public init(code: Int, message: String) {
    self.code = code
    self.message = message
  }
  public var isDenied: Bool { code == -1743 }
}
public enum FinderFolderParser {
  public static let folderClass: UInt32 = 0x6366_6f6c  // Finder 'cfol', not disks
  public static func parse(
    classes: [UInt32], positions: [WorldPoint], iconSize: Double, screen: WorldRect
  ) throws -> [WorldFolder] {
    guard classes.count == positions.count else {
      throw FinderQueryFailure(
        code: -1, message: "item class/position count mismatch: \(classes.count)/\(positions.count)"
      )
    }
    guard iconSize > 0 && iconSize.isFinite else {
      throw FinderQueryFailure(code: -1, message: "invalid icon size")
    }
    return zip(classes, positions).compactMap { kind, p in
      guard kind == folderClass else { return nil }
      let x = screen.minX + p.x
      let y = screen.maxY - p.y
      let half = iconSize / 2
      // Position is the only user-supplied identity: moving/deleting that
      // location invalidates its reservation without reading a name or path.
      return WorldFolder(
        id: "desktop@\(p.x),\(p.y)",
        bounds: WorldRect(minX: x - half, minY: y - half, maxX: x + half, maxY: y + half))
    }
  }
}

/// One compiled AppleScript execution retrieves only class, desktop position,
/// and the icon size; no item names, contents, paths or window titles are read.
/// The caller must run inside the signed application (not osascript/Terminal).
public enum FinderQuery {
  public static let source = """
    tell application "Finder"
      return {class of every item of desktop, desktop position of every item of desktop, icon size of icon view options of window of desktop}
    end tell
    """
  #if MYCATS_TEST_DRIVER
  /// Read only geometry for all desktop icons using the same Finder query as Sense.
  /// No names, file paths, or icon contents are read.
  public static func fetchAllIconBounds(screen: WorldRect) -> Result<[WorldRect], FinderQueryFailure> {
    guard let script = NSAppleScript(source: source) else {
      return .failure(.init(code: -1, message: "cannot create AppleScript"))
    }
    var info: NSDictionary?
    let result = script.executeAndReturnError(&info)
    if let info {
      return .failure(.init(code: (info[NSAppleScript.errorNumber] as? NSNumber)?.intValue ?? -1,
        message: "Finder Apple Event failed"))
    }
    guard result.numberOfItems == 3, let kinds = result.atIndex(1),
      let positions = result.atIndex(2), let size = result.atIndex(3),
      kinds.numberOfItems == positions.numberOfItems,
      size.descriptorType == 0x6c6f_6e67, size.int32Value > 0
    else { return .failure(.init(code: -1, message: "invalid Finder icon response")) }
    var points: [WorldPoint] = []
    if kinds.numberOfItems > 0 {
      for i in 1...kinds.numberOfItems {
        guard let position = positions.atIndex(i), position.numberOfItems >= 2,
          let x = position.atIndex(1), let y = position.atIndex(2),
          x.descriptorType == 0x6c6f_6e67, y.descriptorType == 0x6c6f_6e67
        else { return .failure(.init(code: -1, message: "malformed icon position")) }
        points.append(.init(x: Double(x.int32Value), y: Double(y.int32Value)))
      }
    }
    do {
      let folders = try FinderFolderParser.parse(
        classes: Array(repeating: FinderFolderParser.folderClass, count: points.count),
        positions: points, iconSize: Double(size.int32Value), screen: screen)
      return .success(folders.map(\.bounds))
    } catch { return .failure(.init(code: -1, message: "cannot parse icon positions")) }
  }
  #endif

  public static func fetch(screen: WorldRect) -> Result<[WorldFolder], FinderQueryFailure> {
    guard let script = NSAppleScript(source: source) else {
      return .failure(.init(code: -1, message: "cannot create AppleScript"))
    }
    var info: NSDictionary?
    let result = script.executeAndReturnError(&info)
    if let info {
      let code = (info[NSAppleScript.errorNumber] as? NSNumber)?.intValue ?? -1
      return .failure(.init(code: code, message: "Finder Apple Event failed"))
    }
    guard result.numberOfItems == 3, let kinds = result.atIndex(1),
      let positions = result.atIndex(2), let size = result.atIndex(3)
    else {
      return .failure(.init(code: -1, message: "invalid Finder response"))
    }
    guard kinds.numberOfItems == positions.numberOfItems else {
      return .failure(
        .init(
          code: -1,
          message:
            "item class/position count mismatch: \(kinds.numberOfItems)/\(positions.numberOfItems)")
      )
    }
    var classes: [UInt32] = []
    var points: [WorldPoint] = []
    if kinds.numberOfItems > 0 {
      for i in 1...kinds.numberOfItems {
        guard let kind = kinds.atIndex(i) else {
          return .failure(.init(code: -1, message: "malformed Finder class at index \(i)"))
        }
        let code = kind.typeCodeValue
        classes.append(code)
        if code != FinderFolderParser.folderClass {
          points.append(WorldPoint(x: 0, y: 0))
          continue
        }
        guard let p = positions.atIndex(i), p.numberOfItems >= 2, let x = p.atIndex(1),
          let y = p.atIndex(2)
        else {
          return .failure(
            .init(code: -1, message: "malformed Finder folder position at index \(i)"))
        }
        points.append(WorldPoint(x: Double(x.int32Value), y: Double(y.int32Value)))
      }
    }
    do {
      return .success(
        try FinderFolderParser.parse(
          classes: classes, positions: points, iconSize: Double(size.int32Value), screen: screen))
    } catch let e as FinderQueryFailure { return .failure(e) } catch {
      return .failure(.init(code: -1, message: "cannot parse Finder response"))
    }
  }
}
