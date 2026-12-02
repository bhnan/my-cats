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

final class ImportProgressEvents: @unchecked Sendable {
  private let lock = NSLock()
  private var values: [URL] = []
  func record(_ text: String) {
    guard text.hasPrefix("PASS "), let end = text.range(of: " seconds=") else { return }
    let path = String(text[text.index(text.startIndex, offsetBy: 5)..<end.lowerBound])
    lock.lock()
    values.append(URL(fileURLWithPath: path))
    lock.unlock()
  }
  func snapshot() -> [URL] {
    lock.lock()
    defer { lock.unlock() }
    return values
  }
}

@MainActor extension AppDelegate {
  @objc func chooseImport() {
    guard !importRunning else { return }
    let panel = NSOpenPanel()
    panel.title = "选择素材文件夹或剧本文件"
    panel.canChooseFiles = true
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    // Test-only: normal launches continue using the panel's remembered location.
    if args.contains("--debug"), let index = args.firstIndex(of: "--import-start-dir"),
      index + 1 < args.count
    {
      let candidate = URL(fileURLWithPath: args[index + 1], isDirectory: true)
      var isDirectory: ObjCBool = false
      if FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDirectory),
        isDirectory.boolValue
      {
        panel.directoryURL = candidate
      } else {
        log("M8 ignored invalid --import-start-dir")
      }
    }
    NSApp.activate(ignoringOtherApps: true)
    panel.begin { [weak self] response in
      guard response == .OK, let url = panel.url else { return }
      Task { @MainActor [weak self] in self?.beginImport(url) }
    }
  }
  func beginImport(_ url: URL) {
    guard !importRunning, let builtin = builtinScripts else { return }
    importRunning = true
    let controller = ImportWindowController()
    importWindow = controller
    controller.showWindow(nil)
    controller.window?.makeKeyAndOrderFront(nil)
    let root = appDirectories.root
    let userScripts = appDirectories.scripts
    Task.detached(priority: .userInitiated) { [weak self] in
      do {
        if url.lastPathComponent.hasSuffix(".scripts.json") {
          let library = try ScriptImport.importFile(url, builtin: builtin, user: userScripts)
          await MainActor.run { [weak self] in
            guard let self else { return }
            self.engine?.replaceLibrary(library)
            self.socialScripts = library.scripts.filter {
              $0.kind == .social || $0.when.trigger == "encounter"
            }
            self.objectScripts = library.scripts.filter { $0.kind == .object }
            self.importRunning = false
            self.importWindow?.finish(
              "剧本导入成功：\(url.lastPathComponent)\n警告：\(library.issues.filter(\.warning).count)",
              reports: [])
            self.log("M8 script import success: \(url.lastPathComponent)")
          }
        } else {
          let events = ImportProgressEvents()
          try ImportCache.compile(
            input: url, outputRoot: root, categorized: true,
            progress: { [weak self] text in
              events.record(text)
              Task { @MainActor [weak self] in self?.importWindow?.update("正在编译…\n\(text)") }
            })
          let changed = events.snapshot()
          await MainActor.run { [weak self] in
            guard let self else { return }
            do {
              try self.reloadImportedPackages(changed: changed)
              let summary = self.importReportSummary()
              let suffix = self.pendingPackageReloads.isEmpty ? "" : "\n部分更新将在当前互动或玩具收起后启用。"
              self.importWindow?.finish(summary.text + suffix, reports: summary.reports)
              self.log("M8 asset import success")
            } catch {
              self.importWindow?.finish("编译完成，但启用失败：\(error)", reports: [])
              self.log("M8 asset activation failed: \(error)")
            }
            self.importRunning = false
          }
        }
      } catch {
        let description = String(describing: error)
        await MainActor.run { [weak self] in
          guard let self else { return }
          let summary = self.importReportSummary()
          self.importRunning = false
          self.importWindow?.finish(
            "导入失败：\(description)\n已启用的旧包保持不变。\n" + summary.text, reports: summary.reports)
          self.log("M8 import failed: \(description)")
        }
      }
    }
  }
  func importReportSummary() -> (text: String, reports: [URL]) {
    let summary = ImportReportSummary.read(
      directories: [appDirectories.characters, appDirectories.pairs, appDirectories.toys])
    return (text: summary.text, reports: summary.reports)
  }
  func reloadImportedPackages(changed: [URL]) throws {
    guard !legacyPackages, let stage else { return }
    pendingPackageReloads.formUnion(changed)
    try applyPendingPackages(stage: stage)
  }
  func applyPendingPackages(stage: StageWindow) throws {
    for dir in pendingPackageReloads.sorted(by: { $0.path < $1.path })
    where dir.pathExtension == "character" {
      let pkg = try PackCodec.readCharacter(
        Data(contentsOf: dir.appendingPathComponent("character.json"))
      ).value
      let index = cats.firstIndex(where: { $0.package.id == pkg.id })
      let old = index.map { cats[$0] }
      if old != nil, engine?.canForgetActor(pkg.id) == false { continue }
      let scale = preferences.size.sittingHeight / pkg.body.sittingHeight
      var masks: [String: [AlphaMask]] = [:]
      for mask in pkg.masks {
        masks[mask.clip] = try MaskFile.decode(
          Data(contentsOf: dir.appendingPathComponent(mask.file)))
      }
      let inset = CharacterFootBounds.visibleInsets(character: pkg, masks: masks, scale: scale)
      let visible = old == nil ? stage.available : (availableForActor(pkg.id) ?? stage.available)
      let bounds = WorldRect(
        minX: visible.minX + inset.left, minY: visible.minY + inset.bottom,
        maxX: visible.maxX - inset.right, maxY: visible.maxY - inset.top)
      // New imports must not all spawn at the same point. Existing actors keep
      // their position; choose a well-separated available point for a new one.
      let existing = cats.filter { preferences.visible[$0.package.id] != false }.map {
        $0.mover.foot
      }
      let candidates = [0.2, 0.5, 0.8].flatMap { x in
        [0.25, 0.5, 0.75].map { y in
          WorldPoint(
            x: bounds.minX + (bounds.maxX - bounds.minX) * x,
            y: bounds.minY + (bounds.maxY - bounds.minY) * y)
        }
      }
      let fresh: WorldPoint
      if existing.isEmpty {
        fresh = WorldPoint(
          x: (bounds.minX + bounds.maxX) / 2, y: bounds.minY + (bounds.maxY - bounds.minY) * 0.25)
      } else {
        fresh =
          candidates.max { a, b in
            func nearest(_ p: WorldPoint) -> Double {
              existing.map {
                let x = $0.x - p.x
                let y = $0.y - p.y
                return x * x + y * y
              }.min() ?? 0
            }
            return nearest(a) < nearest(b)
          } ?? WorldPoint(x: (bounds.minX + bounds.maxX) / 2, y: (bounds.minY + bounds.maxY) / 2)
      }
      let previous = old?.mover.foot ?? fresh
      let origin = WorldPoint(
        x: min(bounds.maxX, max(bounds.minX, previous.x)),
        y: min(bounds.maxY, max(bounds.minY, previous.y)))
      let replacement = try CharacterPresentationAdapter(
        package: pkg, root: dir, masks: masks, bounds: bounds, origin: origin, destination: origin,
        demo: false, sittingHeight: preferences.size.sittingHeight)
      if let index, let old {
        _ = engine?.forgetActor(pkg.id)
        old.provider.close()
        cats[index] = replacement
        actionQueue.removeAll { $0.command.actor == pkg.id }
        lastSprites.removeValue(forKey: pkg.id)
        publishedRefs.removeValue(forKey: pkg.id)
        toys?.hideCat(pkg.id)
      } else {
        cats.append(replacement)
        if let id = displayGeometry?.id { displayMembership.assign(pkg.id, to: id) }
      }
      if preferences.visible[pkg.id] == false { replacement.provider.setPaused(true) }
      pendingPackageReloads.remove(dir)
      requestRedraw("package_reload")
      log("M8 character enabled id=\(pkg.id)")
      rebuildStatusMenu()
    }
    for dir in pendingPackageReloads.sorted(by: { $0.path < $1.path })
    where dir.pathExtension == "pair" {
      guard joint == nil else { continue }
      let p = try PackCodec.readPair(Data(contentsOf: dir.appendingPathComponent("pair.json")))
        .value
      guard Set(p.characters).isSubset(of: Set(cats.map { $0.package.id })) else { continue }
      let replacement = try PairPlayer(package: p, root: dir)
      pairPlayer?.provider.close()
      pairPlayer = replacement
      pendingPackageReloads.remove(dir)
    }
    let foodChanges = pendingPackageReloads.filter { $0.lastPathComponent == "food_treat.toy" }
    if !foodChanges.isEmpty, food?.store.treats.isEmpty ?? true {
      for dir in foodChanges {
        do {
          food = try FoodRuntime(packageRoot: dir)
          pendingPackageReloads.remove(dir)
          rebuildStatusMenu()
          log("N4 food package enabled")
        } catch { log("N4 food package activation failed: \(error)") }
      }
    }
    let toyChanges = pendingPackageReloads.filter {
      $0.pathExtension == "toy" && $0.lastPathComponent != "food_treat.toy"
    }
    if !toyChanges.isEmpty, toys == nil || (toys?.ballOut == false && toys?.wandOut == false),
      let configURL
    {
      do {
        toys = try ToyRuntime(
          root: appDirectories.toys, bounds: stage.available, configURL: configURL,
          log: { [weak self] in self?.log($0) })
        pendingPackageReloads.subtract(toyChanges)
      } catch {
        // Keep the existing runtime and require another import to retry.
        pendingPackageReloads.subtract(toyChanges)
        log("M8 toy package activation failed: \(error)")
      }
    }
  }
}
