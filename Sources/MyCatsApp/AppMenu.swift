import AppKit
import Body
import Core
import CoreVideo
import Darwin
import Foundation
import Mind
import PetPackKit
import Physics
import RuntimeAdapters
import Sense
import Stage

@MainActor extension AppDelegate {
  var visibleCats: [CharacterPresentationAdapter] {
    cats.filter { preferences.visible[$0.package.id] != false }
  }
  func rebuildStatusMenu() {
    let menu = NSMenu()
    if let displayWarning {
      let warning = NSMenuItem(title: displayWarning, action: nil, keyEquivalent: "")
      warning.isEnabled = false
      menu.addItem(warning)
      menu.addItem(.separator())
    }
    for cat in cats {
      let id = cat.package.id
      let name = preferences.displayNames[id] ?? cat.package.name
      let item = NSMenuItem(title: name, action: nil, keyEquivalent: "")
      let sub = NSMenu(title: name)
      let toggle = NSMenuItem(
        title: pendingHiddenCharacters.contains(id)
          ? "取消隐藏（互动结束后）" : (preferences.visible[id] == false ? "显示" : "隐藏"),
        action: #selector(toggleCharacter(_:)), keyEquivalent: "")
      toggle.representedObject = id
      sub.addItem(toggle)
      let rename = NSMenuItem(
        title: "改显示名…", action: #selector(renameCharacter(_:)), keyEquivalent: "")
      rename.representedObject = id
      sub.addItem(rename)
      item.submenu = sub
      menu.addItem(item)
    }
    if !cats.isEmpty { menu.addItem(.separator()) }
    menu.addItem(withTitle: "导入素材或剧本…", action: #selector(chooseImport), keyEquivalent: "i")
    menu.addItem(withTitle: "放出毛线球", action: #selector(releaseBall), keyEquivalent: "")
    menu.addItem(withTitle: "收起毛线球", action: #selector(putBallAway), keyEquivalent: "")
    menu.addItem(withTitle: "拿起逗猫棒", action: #selector(takeWand), keyEquivalent: "")
    menu.addItem(withTitle: "放下逗猫棒", action: #selector(putWandAway), keyEquivalent: "")
    let canFeed = food != nil && (food?.store.treats.count ?? 3) < 3
    let feed = NSMenuItem(
      title: "喂冻干", action: canFeed ? #selector(feedTreat) : nil, keyEquivalent: "")
    feed.target = self
    feed.isEnabled = canFeed
    menu.addItem(feed)
    let pause = NSMenuItem(
      title: pausedAt == nil ? "全部暂停" : "恢复", action: #selector(togglePause(_:)), keyEquivalent: "p"
    )
    menu.addItem(pause)
    pauseItem = pause
    menu.addItem(withTitle: "设置…", action: #selector(showSettings), keyEquivalent: ",")
    let diagnostic = NSMenuItem(
      title: "显示调试信息", action: #selector(toggleDebug(_:)), keyEquivalent: "d")
    diagnostic.state = debug ? .on : .off
    menu.addItem(diagnostic)
    menu.addItem(
      withTitle: "退出", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    statusItem?.menu = menu
  }
  @objc func toggleCharacter(_ sender: NSMenuItem) {
    guard let id = sender.representedObject as? String else { return }
    if pendingHiddenCharacters.remove(id) != nil {
      rebuildStatusMenu()
      log("M8 pending hide cancelled id=\(id)")
      return
    }
    let hide = preferences.visible[id] != false
    setCharacterHidden(id, hide: hide)
  }
  func setCharacterHidden(_ id: String, hide: Bool) {
    guard let cat = cats.first(where: { $0.package.id == id }) else {
      pendingHiddenCharacters.remove(id)
      return
    }
    if hide {
      guard joint?.actors.contains(id) != true, engine?.forgetActor(id) != false else {
        pendingHiddenCharacters.insert(id)
        rebuildStatusMenu()
        log("M8 hide deferred during social scene: \(id)")
        return
      }
      actionQueue.removeAll { $0.command.actor == id }
      releaseFolder(actor: id)
      toys?.hideCat(id)
      CancellationReporting.attempt(
        actor: id,
        action: "hide/stop clip=\(cat.mover.scheduler.activeClip ?? "none")", log: log
      ) { try cat.mover.stop() }
      cat.provider.setPaused(true)
      lastSprites.removeValue(forKey: id)
      publishedRefs.removeValue(forKey: id)
    } else {
      cat.provider.setPaused(false)
    }
    pendingHiddenCharacters.remove(id)
    preferences.visible[id] = !hide
    do { try preferenceStore.save(preferences) } catch { log("M8 preferences error: \(error)") }
    requestRedraw("character_visibility")
    rebuildStatusMenu()
    log("M8 character \(hide ? "hidden":"shown") id=\(id)")
  }
  @objc func renameCharacter(_ sender: NSMenuItem) {
    guard let id = sender.representedObject as? String,
      let cat = cats.first(where: { $0.package.id == id })
    else { return }
    let alert = NSAlert()
    alert.messageText = "改显示名"
    alert.informativeText = "输入这个角色的新显示名。"
    alert.addButton(withTitle: "保存")
    alert.addButton(withTitle: "取消")
    let field = NSTextField(string: preferences.displayNames[id] ?? cat.package.name)
    field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
    alert.accessoryView = field
    NSApp.activate(ignoringOtherApps: true)
    guard alert.runModal() == .alertFirstButtonReturn else { return }
    let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.isEmpty else { return }
    preferences.displayNames[id] = value
    do { try preferenceStore.save(preferences) } catch { log("M8 preferences error: \(error)") }
    rebuildStatusMenu()
    log("M8 character renamed id=\(id)")
  }
}
