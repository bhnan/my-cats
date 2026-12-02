import Foundation

/// Upgrades built-in packs as one transaction. Build markers are local sidecars; pack formats stay compatible.
public enum BuiltinPackInstaller {
  public struct Result {
    public let installed: [String]
    public let replaced: [String]
    public let backup: URL?
  }

  private struct Pack {
    let url: URL
    let id: String
    let format: Int
    let build: Int
  }
  private struct Change {
    let group: String
    let source: Pack
    let target: URL
    let old: URL?
  }

  private static func read(_ url: URL, kind: String) throws -> Pack {
    let data = try Data(contentsOf: url.appendingPathComponent("\(kind).json"))
    guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
      let id = object["id"] as? String, !id.isEmpty,
      let format = object["format"] as? String,
      let version = Int(format.split(separator: "/").last ?? ""), version > 0
    else { throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: url.path]) }
    let marker = url.appendingPathComponent(".mycats-builtin-build")
    let markerValue = (try? String(contentsOf: marker, encoding: .utf8))
      .flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    let build = markerValue ?? (object["build"] as? Int) ?? 0
    return Pack(url: url, id: id, format: version, build: build)
  }

  public static func upgrade(from source: URL, into destination: AppDirectories) throws -> Result {
    try upgrade(from: source, into: destination, afterBackup: { _ in })
  }

  // The injection point lets tests exercise a real interrupted replacement and rollback.
  static func upgrade(from source: URL, into destination: AppDirectories,
    afterBackup: (String) throws -> Void) throws -> Result
  {
    let fm = FileManager.default
    try destination.create()
    let groups = [("characters", destination.characters, "character"),
      ("pairs", destination.pairs, "pair"), ("toys", destination.toys, "toy")]
    var changes: [Change] = []
    for (group, targetDir, kind) in groups {
      let sourceDir = source.appendingPathComponent(group)
      let bundled = try fm.contentsOfDirectory(at: sourceDir, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == kind }.sorted { $0.lastPathComponent < $1.lastPathComponent }
      guard !bundled.isEmpty else {
        throw CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: sourceDir.path])
      }
      let installedURLs = try fm.contentsOfDirectory(at: targetDir, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == kind }
      var installed: [String: Pack] = [:]
      for url in installedURLs {
        let pack = try read(url, kind: kind)
        guard installed[pack.id] == nil else {
          throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: url.path])
        }
        installed[pack.id] = pack
      }
      var seen = Set<String>()
      for url in bundled {
        let pack = try read(url, kind: kind)
        guard seen.insert(pack.id).inserted else {
          throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: url.path])
        }
        let old = installed[pack.id]
        if let old, pack.format < old.format || (pack.format == old.format && pack.build <= old.build) {
          continue
        }
        let target = old?.url ?? targetDir.appendingPathComponent(url.lastPathComponent)
        guard old != nil || !fm.fileExists(atPath: target.path) else {
          throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: target.path])
        }
        changes.append(Change(group: group, source: pack, target: target, old: old?.url))
      }
    }
    guard !changes.isEmpty else { return Result(installed: [], replaced: [], backup: nil) }
    let staging = destination.root.appendingPathComponent(".builtin-\(UUID().uuidString)")
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
    let backup = destination.root.appendingPathComponent("backup/\(formatter.string(from: Date()))-\(UUID().uuidString.prefix(8))")
    try fm.createDirectory(at: staging, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: staging) }
    for (index, change) in changes.enumerated() {
      try fm.copyItem(at: change.source.url, to: staging.appendingPathComponent("\(index)"))
    }
    var completed: [(Change, URL?)] = []
    var current: (Change, URL?)?
    do {
      for (index, change) in changes.enumerated() {
        var saved: URL?
        if let old = change.old {
          let dir = backup.appendingPathComponent(change.group)
          try fm.createDirectory(at: dir, withIntermediateDirectories: true)
          let to = dir.appendingPathComponent(old.lastPathComponent)
          try fm.moveItem(at: old, to: to)
          saved = to
        }
        current = (change, saved)
        try afterBackup(change.source.id)
        try fm.moveItem(at: staging.appendingPathComponent("\(index)"), to: change.target)
        completed.append((change, saved))
        current = nil
      }
    } catch {
      var rollbackErrors: [String] = []
      if let (change, saved) = current, let saved {
        do { try fm.moveItem(at: saved, to: change.target) }
        catch { rollbackErrors.append("\(change.target.path): \(error)") }
      }
      for (change, saved) in completed.reversed() {
        do {
          try fm.removeItem(at: change.target)
          if let saved { try fm.moveItem(at: saved, to: change.target) }
        } catch { rollbackErrors.append("\(change.target.path): \(error)") }
      }
      if !rollbackErrors.isEmpty {
        throw NSError(domain: "BuiltinPackRollback", code: 1,
          userInfo: [NSLocalizedDescriptionKey: "upgrade failed: \(error); rollback failed: \(rollbackErrors.joined(separator: "; ")); backups: \(backup.path)"])
      }
      throw error
    }
    return Result(installed: changes.filter { $0.old == nil }.map { "\($0.group)/\($0.source.id)" },
      replaced: changes.filter { $0.old != nil }.map { "\($0.group)/\($0.source.id)" },
      backup: changes.contains { $0.old != nil } ? backup : nil)
  }
}
