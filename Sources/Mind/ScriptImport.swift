import Foundation

public struct ScriptImportFailure: Error, CustomStringConvertible, Sendable {
  public let message: String
  public var description: String { message }
}
public enum ScriptImport {
  /// Validate the candidate and duplicate IDs before atomically replacing the
  /// selected file. Existing scripts and invalid unrelated files stay intact.
  @discardableResult public static func importFile(_ source: URL, builtin: URL, user: URL) throws
    -> ScriptLibrary
  {
    let name = source.lastPathComponent
    guard name.hasSuffix(".scripts.json"), name != ".scripts.json" else {
      throw ScriptImportFailure(message: "\(name): expected *.scripts.json")
    }
    let fm = FileManager.default
    try fm.createDirectory(at: user, withIntermediateDirectories: true)
    let temp = fm.temporaryDirectory.appendingPathComponent(
      "mycats-script-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: temp) }
    let copy = temp.appendingPathComponent(name)
    try fm.copyItem(at: source, to: copy)
    let candidate = try ScriptLibrary.load(directory: temp)
    if let issue = candidate.issues.first(where: { !$0.warning }) {
      throw ScriptImportFailure(message: "\(issue.file):\(issue.path): \(issue.message)")
    }
    guard !candidate.scripts.isEmpty else {
      throw ScriptImportFailure(message: "\(name): no valid scripts")
    }
    let baseline = temp.appendingPathComponent("existing", isDirectory: true)
    try fm.createDirectory(at: baseline, withIntermediateDirectories: true)
    for file in try fm.contentsOfDirectory(at: user, includingPropertiesForKeys: nil)
    where file.lastPathComponent.hasSuffix(".scripts.json") && file.lastPathComponent != name {
      try fm.copyItem(at: file, to: baseline.appendingPathComponent(file.lastPathComponent))
    }
    let existing = try ScriptLibrary.load(directories: [builtin, baseline])
    let ids = Set(existing.scripts.map(\.id))
    if let duplicate = candidate.scripts.first(where: { ids.contains($0.id) }) {
      throw ScriptImportFailure(message: "\(name):$.id: duplicate id \(duplicate.id)")
    }
    try Data(contentsOf: copy).write(to: user.appendingPathComponent(name), options: .atomic)
    return try ScriptLibrary.load(directories: [builtin, user])
  }
}
