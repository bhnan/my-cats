import Foundation

/// Read installed package reports without hiding unreadable or invalid JSON.
public struct ImportReportSummary: Equatable, Sendable {
  public let text: String
  public let reports: [URL]

  public static func read(directories: [URL], fileManager: FileManager = .default) -> Self {
    var lines: [String] = []
    var reports: [URL] = []
    for directory in directories {
      let packages: [URL]
      do {
        packages = try fileManager.contentsOfDirectory(
          at: directory, includingPropertiesForKeys: nil)
      } catch {
        lines.append("报告目录读取失败：\(directory.lastPathComponent)")
        continue
      }
      for package in packages where ["character", "pair", "toy"].contains(package.pathExtension) {
        let json = package.appendingPathComponent("report.json")
        let html = package.appendingPathComponent("report.html")
        do {
          let data = try Data(contentsOf: json)
          let report = try JSONDecoder().decode(QualityReport.self, from: data)
          lines.append("\(package.lastPathComponent)：\(report.result.rawValue)")
          if fileManager.fileExists(atPath: html.path) { reports.append(html) }
        } catch {
          lines.append("报告读取失败：\(package.lastPathComponent)")
        }
      }
    }
    let text =
      lines.isEmpty ? "未找到质检报告。" : "质检摘要（含历史报告）：\n" + lines.sorted().joined(separator: "\n")
    return Self(text: text, reports: reports.sorted { $0.path < $1.path })
  }
}
