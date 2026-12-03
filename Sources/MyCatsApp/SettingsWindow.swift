import AppKit
import Core
import ServiceManagement

/// UI changes only this application's preferences. Login item registration is
/// performed solely in response to an explicit user click.
@MainActor final class SettingsWindowController: NSWindowController {
  var onChange: ((AppPreferences) -> Void)?
  private var preferences: AppPreferences
  private let size = NSPopUpButton(), activity = NSPopUpButton(), screen = NSPopUpButton()
  private let folders = NSButton(checkboxWithTitle: "允许使用桌面文件夹", target: nil, action: nil)
  private let quickActions = NSButton(checkboxWithTitle: "显示快捷表情", target: nil, action: nil)
  private let interestBubbles = NSButton(checkboxWithTitle: "显示兴趣气泡", target: nil, action: nil)
  private let login = NSButton(checkboxWithTitle: "开机启动", target: nil, action: nil)
  private var screenIDs: [UInt32?] = [nil]
  init(preferences: AppPreferences) {
    self.preferences = preferences
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 440, height: 360), styleMask: [.titled, .closable],
      backing: .buffered, defer: false)
    window.title = "我家的猫设置"
    window.isReleasedWhenClosed = false
    super.init(window: window)
    size.addItems(withTitles: ["小（120 点）", "中（160 点）", "大（200 点）"])
    size.selectItem(at: AppPreferences.Size.allCases.firstIndex(of: preferences.size) ?? 1)
    activity.addItems(withTitles: ["低", "中", "高"])
    activity.selectItem(
      at: AppPreferences.Activity.allCases.firstIndex(of: preferences.activity) ?? 0)
    screen.addItem(withTitle: "自动（优先实体屏幕）")
    for (i, display) in NSScreen.screens.enumerated() {
      guard
        let id = (display.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?
          .uint32Value
      else { continue }
      screenIDs.append(id)
      screen.addItem(
        withTitle: "显示器 \(i+1)（\(Int(display.frame.width)) × \(Int(display.frame.height)) 点）")
    }
    screen.selectItem(
      at: screenIDs.firstIndex(where: { $0 == preferences.preferredDisplayID }) ?? 0)
    folders.state = preferences.foldersEnabled ? .on : .off
    quickActions.state = preferences.showQuickActions ? .on : .off
    interestBubbles.state = preferences.showInterestBubbles ? .on : .off
    login.state = SMAppService.mainApp.status == .enabled ? .on : .off
    for control in [size, activity, screen] {
      control.target = self
      control.action = #selector(changed(_:))
    }
    folders.target = self
    folders.action = #selector(changed(_:))
    quickActions.target = self
    quickActions.action = #selector(changed(_:))
    interestBubbles.target = self
    interestBubbles.action = #selector(changed(_:))
    login.target = self
    login.action = #selector(loginChanged(_:))
    func row(_ title: String, _ view: NSView) -> NSStackView {
      let label = NSTextField(labelWithString: title)
      label.widthAnchor.constraint(equalToConstant: 100).isActive = true
      let result = NSStackView(views: [label, view])
      result.orientation = .horizontal
      result.spacing = 12
      result.alignment = .centerY
      return result
    }
    let hint = NSTextField(wrappingLabelWithString: "显示大小和活跃度立即生效；显示器选择在下次启动时生效。")
    hint.textColor = .secondaryLabelColor
    let stack = NSStackView(views: [
      row("显示大小", size), row("活跃度", activity), row("启动时在哪块屏幕", screen), folders, quickActions, interestBubbles,
      login,
      hint,
    ])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 16
    stack.translatesAutoresizingMaskIntoConstraints = false
    window.contentView?.addSubview(stack)
    if let content = window.contentView {
      NSLayoutConstraint.activate([
        stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 22),
        stack.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -22),
        stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 24),
      ])
    }
    window.center()
  }
  required init?(coder: NSCoder) { nil }
  @objc private func changed(_ sender: Any?) {
    preferences.size = AppPreferences.Size.allCases[size.indexOfSelectedItem]
    preferences.activity = AppPreferences.Activity.allCases[activity.indexOfSelectedItem]
    if let control = sender as? NSPopUpButton, control === screen {
      preferences.displayID = screenIDs[screen.indexOfSelectedItem]
      preferences.explicitDisplaySelection = preferences.displayID != nil
    }
    preferences.foldersEnabled = folders.state == .on
    preferences.quickActionsEnabled = quickActions.state == .on
    preferences.interestBubblesEnabled = interestBubbles.state == .on
    onChange?(preferences)
  }
  @objc private func loginChanged(_ sender: Any?) {
    do {
      if login.state == .on {
        try SMAppService.mainApp.register()
      } else {
        try SMAppService.mainApp.unregister()
      }
    } catch {
      login.state = SMAppService.mainApp.status == .enabled ? .on : .off
      let alert = NSAlert(error: error)
      alert.messageText = "无法更改开机启动"
      alert.runModal()
    }
  }
}
