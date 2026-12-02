import AppKit

@MainActor final class ImportWindowController: NSWindowController {
  private let message = NSTextField(wrappingLabelWithString: "准备导入…")
  private let progress = NSProgressIndicator(),
    report = NSButton(title: "打开完整报告", target: nil, action: nil)
  private let reports = NSPopUpButton()
  private var reportURLs: [URL] = []
  init() {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 500, height: 260), styleMask: [.titled, .closable],
      backing: .buffered, defer: false)
    window.title = "导入素材"
    window.isReleasedWhenClosed = false
    super.init(window: window)
    progress.style = .spinning
    progress.isIndeterminate = true
    progress.startAnimation(nil)
    report.target = self
    report.action = #selector(openReport)
    report.isEnabled = false
    reports.isEnabled = false
    let stack = NSStackView(views: [message, progress, reports, report])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 16
    stack.translatesAutoresizingMaskIntoConstraints = false
    window.contentView?.addSubview(stack)
    if let content = window.contentView {
      NSLayoutConstraint.activate([
        stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
        stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
        stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
      ])
    }
    window.center()
  }
  required init?(coder: NSCoder) { nil }
  func update(_ text: String) { message.stringValue = text }
  func finish(_ text: String, reports: [URL]) {
    message.stringValue = text
    progress.stopAnimation(nil)
    reportURLs = reports
    self.reports.removeAllItems()
    self.reports.addItems(
      withTitles: reports.map { $0.deletingLastPathComponent().lastPathComponent })
    self.reports.isEnabled = !reports.isEmpty
    report.isEnabled = !reports.isEmpty
  }
  @objc private func openReport() {
    let index = reports.indexOfSelectedItem
    if reportURLs.indices.contains(index) { NSWorkspace.shared.open(reportURLs[index]) }
  }
}
