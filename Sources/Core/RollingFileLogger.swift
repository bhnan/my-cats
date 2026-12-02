import Foundation

public enum RollingLogError: Error { case entryTooLarge }
/// File names: mycats.log, mycats.log.1, mycats.log.2 (newest first).
/// Each file is bounded; rotation and writes are serialized within this instance.
public final class RollingFileLogger: @unchecked Sendable {
  public let directory: URL, maxBytes: Int, retainedFiles: Int
  private let lock = NSLock(), fm = FileManager.default
  public init(directory: URL, maxBytes: Int = 10 * 1024 * 1024, retainedFiles: Int = 3) {
    precondition(maxBytes > 0 && retainedFiles > 0)
    self.directory = directory
    self.maxBytes = maxBytes
    self.retainedFiles = retainedFiles
  }
  public static var standardDirectory: URL {
    FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
      "Library/Logs/MyCats", isDirectory: true)
  }
  private func file(_ index: Int) -> URL {
    directory.appendingPathComponent(index == 0 ? "mycats.log" : "mycats.log.\(index)")
  }
  public func append(_ line: String) throws {
    let data = Data((line.hasSuffix("\n") ? line : line + "\n").utf8)
    guard data.count <= maxBytes else { throw RollingLogError.entryTooLarge }
    lock.lock()
    defer { lock.unlock() }
    try fm.createDirectory(at: directory, withIntermediateDirectories: true)
    let active = file(0)
    let size = (try? fm.attributesOfItem(atPath: active.path)[.size] as? NSNumber)?.intValue ?? 0
    if size + data.count > maxBytes {
      if retainedFiles > 1 {
        for index in stride(from: retainedFiles - 1, through: 1, by: -1) {
          let dest = file(index)
          let source = file(index - 1)
          if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
          if fm.fileExists(atPath: source.path) { try fm.moveItem(at: source, to: dest) }
        }
      } else if fm.fileExists(atPath: active.path) {
        try fm.removeItem(at: active)
      }
    }
    if !fm.fileExists(atPath: active.path) {
      guard fm.createFile(atPath: active.path, contents: nil) else {
        throw CocoaError(.fileWriteUnknown)
      }
    }
    let handle = try FileHandle(forWritingTo: active)
    defer { try? handle.close() }
    try handle.seekToEnd()
    try handle.write(contentsOf: data)
  }
}
