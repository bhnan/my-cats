import Foundation
import Testing

@testable import PetPackKit

@Test func importSummaryShowsUnreadableAndMalformedPackageReports() throws {
  let fm = FileManager.default
  let root = fm.temporaryDirectory.appendingPathComponent(
    "mycats-report-summary-" + UUID().uuidString)
  try fm.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? fm.removeItem(at: root) }
  let good = root.appendingPathComponent("good.character")
  let corrupt = root.appendingPathComponent("broken.pair")
  let missing = root.appendingPathComponent("missing.toy")
  for directory in [good, corrupt, missing] {
    try fm.createDirectory(at: directory, withIntermediateDirectories: true)
  }
  try Data("{\"format\":\"mycats.report/1\",\"entries\":[],\"result\":\"pass\"}".utf8)
    .write(to: good.appendingPathComponent("report.json"))
  try Data("<html></html>".utf8).write(to: good.appendingPathComponent("report.html"))
  try Data("not json".utf8).write(to: corrupt.appendingPathComponent("report.json"))
  try Data("<html>old</html>".utf8).write(to: corrupt.appendingPathComponent("report.html"))
  let summary = ImportReportSummary.read(directories: [root])
  #expect(summary.text.contains("good.character：pass"))
  #expect(summary.text.contains("报告读取失败：broken.pair"))
  #expect(summary.text.contains("报告读取失败：missing.toy"))
  #expect(
    summary.reports.map { $0.resolvingSymlinksInPath() } == [
      good.appendingPathComponent("report.html").resolvingSymlinksInPath()
    ])
}

@Test func importSummaryExplainsUnreadableDirectory() {
  let missing = FileManager.default.temporaryDirectory.appendingPathComponent(
    "mycats-missing-" + UUID().uuidString)
  let summary = ImportReportSummary.read(directories: [missing])
  #expect(summary.text.contains("报告目录读取失败：" + missing.lastPathComponent))
  #expect(summary.reports.isEmpty)
}

/// Run against a disposable copy of a real Application Support directory.
@Test(
  .enabled(
    if: ProcessInfo.processInfo.environment["MYCATS_REPORT_CHECK_ROOT"] != nil
      && ProcessInfo.processInfo.environment["MYCATS_REPORT_CHECK_INPUT"] != nil)
) func unchangedRealCharacterImportRetainsItsReport() throws {
  let environment = ProcessInfo.processInfo.environment
  guard let rootPath = environment["MYCATS_REPORT_CHECK_ROOT"],
    let inputPath = environment["MYCATS_REPORT_CHECK_INPUT"]
  else { return }
  let root = URL(fileURLWithPath: rootPath, isDirectory: true)
  let input = URL(fileURLWithPath: inputPath, isDirectory: true)
  let character = root.appendingPathComponent("characters/xiashu.character")
  let report = character.appendingPathComponent("report.html")
  let before = try Data(contentsOf: report)
  let events = ImportEventLog()
  try ImportCache.compile(input: input, outputRoot: root, categorized: true) { events.record($0) }
  #expect(events.snapshot().contains("SKIP " + character.path))
  #expect(try Data(contentsOf: report) == before)
  let summary = ImportReportSummary.read(
    directories: [
      root.appendingPathComponent("characters"), root.appendingPathComponent("pairs"),
      root.appendingPathComponent("toys"),
    ])
  #expect(
    summary.reports.map { $0.resolvingSymlinksInPath() }.contains(report.resolvingSymlinksInPath()))
  print("Unchanged xiashu import: SKIP; existing report.html is offered")
}

private final class ImportEventLog: @unchecked Sendable {
  private let lock = NSLock()
  private var messages: [String] = []
  func record(_ message: String) {
    lock.lock()
    messages.append(message)
    lock.unlock()
  }
  func snapshot() -> [String] {
    lock.lock()
    defer { lock.unlock() }
    return messages
  }
}
