import Foundation

public enum ReportWriter {
  private static func escape(_ text: String) -> String {
    text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
      .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
  }
  public static func write(_ report: QualityReport, to directory: URL) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try PackCodec.encode(report).write(
      to: directory.appendingPathComponent("report.json"), options: .atomic)
    func number(_ value: Double?) -> String { value.map { String(format: "%.4f", $0) } ?? "—" }
    func interval(_ value: PackFrameRange?) -> String {
      value.map { "[\($0.start), \($0.end))" } ?? "—"
    }
    let rows = report.entries.map { entry -> String in
      let removed =
        entry.specks.map { "远 \($0.distanceOnly) / 脚下 \($0.belowOnly) / 两者 \($0.both)" } ?? "—"
      let candidateText = [entry.shortLoopCandidate, entry.longLoopCandidate].compactMap {
        c -> String? in
        guard let c else { return nil }
        return
          "[\(c.range.start),\(c.range.end)) IoU=\(number(c.iou)) RGB=\(number(c.meanRGBDifference))\(c.selected ? " 已选" : "")"
      }.joined(separator: " / ")
      let pairInfo =
        entry.pair.map { p in
          "置信度首/尾 \(number(p.firstConfidence))/\(number(p.lastConfidence)); 大小差首/尾 \(number(p.firstSizeDifference))/\(number(p.lastSizeDifference)); 对参考首/尾 \(String(describing:p.firstRelativeToHub))/\(String(describing:p.lastRelativeToHub)); 出口位移 \(String(describing:p.exitFootDeltas))"
        } ?? "—"
      let previews = [
        entry.firstPoseThumbnail, entry.firstThumbnail, entry.lastThumbnail,
        entry.lastPoseThumbnail, entry.pawThumbnail,
      ].compactMap { path -> String? in
        guard let path else { return nil }
        return "<img src=\"\(escape(path))\" alt=\"缩略图\">"
      }.joined()
      return
        "<tr><th>\(escape(entry.clip))</th><td>\(number(entry.firstIoU)) / \(number(entry.lastIoU))</td><td>\(number(entry.appendixFirstIoU)) / \(number(entry.appendixLastIoU))</td><td>\(number(entry.loopIoU))</td><td>\(entry.trim.map { "\($0.leadingFrames)/\($0.trailingFrames)" } ?? "—")</td><td>\(number(entry.playbackRate))</td><td>\(entry.colorFallback.map { $0 ? "颜色" : "遮罩" } ?? "—")</td><td>\(interval(entry.movingRange)) / \(interval(entry.stableRange)) / \(interval(entry.loopRange))</td><td>\(escape(candidateText))</td><td>\(entry.edgeFrames.map(String.init).joined(separator:", "))</td><td>\(removed)</td><td>\(escape(pairInfo))</td><td>\(escape(entry.result.rawValue))<br>\(escape(entry.reasons.joined(separator:"；")))<br>已知问题：\(escape((entry.knownIssues ?? []).joined(separator:"；")))</td><td>\(previews)</td></tr>"
    }.joined(separator: "\n")
    let html = """
      <!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><title>素材质检</title>
      <style>body{font-family:system-ui,sans-serif;margin:24px}table{border-collapse:collapse}th,td{border:1px solid #bbb;padding:6px;vertical-align:top}img{width:160px;background:#f0f;margin:3px}</style></head>
      <body><h1>素材质检：\(escape(report.result.rawValue))</h1><table><thead><tr><th>动作</th><th>剪后首/尾拟合 IoU</th><th>原始首/尾附录口径 IoU (360px)</th><th>接缝 IoU</th><th>首/尾剪除帧</th><th>播放倍率</th><th>动作量口径</th><th>运动/稳定/循环区间</th><th>短/长候选</th><th>出画帧</th><th>删块次数</th><th>双宠指标</th><th>结论</th><th>起始姿势 / 首帧 / 尾帧 / 结束姿势 / 爪子</th></tr></thead><tbody>\(rows)</tbody></table></body></html>
      """
    try Data(html.utf8).write(to: directory.appendingPathComponent("report.html"), options: .atomic)
  }
}
