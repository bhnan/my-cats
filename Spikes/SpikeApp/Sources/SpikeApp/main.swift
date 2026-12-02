import AppKit
@preconcurrency import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation
import IOSurface
import QuartzCore

let outputDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Projects/my-cats-assets/spike")
let logURL = outputDir.appendingPathComponent("spike.log")
func log(_ text: String) {
  let line = "\(ISO8601DateFormatter().string(from: Date())) \(text)\n"
  if !FileManager.default.fileExists(atPath: logURL.path) { FileManager.default.createFile(atPath: logURL.path, contents: nil) }
  if let handle = try? FileHandle(forWritingTo: logURL) {
    defer { try? handle.close() }; try? handle.seekToEnd(); try? handle.write(contentsOf: Data(line.utf8))
  }
  print(text)
}

final class CatPlayer {
  let name: String
  let url: URL
  let frameRange: Range<Int>?
  var pixels: CVPixelBuffer?
  var framesInLoop = 0
  var isHealthy = true
  private var reader: AVAssetReader?
  private var output: AVAssetReaderTrackOutput?
  init(name: String, url: URL, frameRange: Range<Int>? = nil) throws {
    self.name = name; self.url = url; self.frameRange = frameRange; try reset()
  }
  private func reset() throws {
    let asset = AVURLAsset(url: url)
    guard let track = asset.tracks(withMediaType: .video).first else { throw NSError(domain: "Spike", code: 1) }
    let reader = try AVAssetReader(asset: asset)
    if let frameRange {
      reader.timeRange = CMTimeRange(start: CMTime(value: Int64(frameRange.lowerBound), timescale: 24), duration: CMTime(value: Int64(frameRange.count), timescale: 24))
    }
    let settings: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
      kCVPixelBufferIOSurfacePropertiesKey as String: [:], kCVPixelBufferMetalCompatibilityKey as String: true]
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
    guard reader.canAdd(output) else { throw NSError(domain: "Spike", code: 2) }
    reader.add(output); guard reader.startReading() else { throw reader.error ?? NSError(domain: "Spike", code: 3) }
    self.reader = reader; self.output = output
  }
  @discardableResult func advance() -> Bool {
    var sample = output?.copyNextSampleBuffer()
    if sample == nil {
      log("\(name) loop frames=\(framesInLoop)"); framesInLoop = 0
      do { try reset(); sample = output?.copyNextSampleBuffer() }
      catch { isHealthy = false; log("decode failure \(name): \(error)"); return false }
    }
    guard let sample, let buffer = CMSampleBufferGetImageBuffer(sample) else { isHealthy = false; return false }
    pixels = buffer; framesInLoop += 1; isHealthy = true; return true
  }
  func containsOpaque(_ point: CGPoint, center: CGPoint, mirrored: Bool) -> Bool {
    let rect = CGRect(x:center.x-140,y:center.y-140,width:280,height:280)
    guard rect.contains(point), let pixels else { return false }
    let x=(point.x-rect.minX)/rect.width, y=(point.y-rect.minY)/rect.height
    let px=min(CVPixelBufferGetWidth(pixels)-1,max(0,Int((mirrored ? 1-x : x)*CGFloat(CVPixelBufferGetWidth(pixels)))))
    let py=min(CVPixelBufferGetHeight(pixels)-1,max(0,Int((1-y)*CGFloat(CVPixelBufferGetHeight(pixels)))))
    CVPixelBufferLockBaseAddress(pixels,.readOnly); defer { CVPixelBufferUnlockBaseAddress(pixels,.readOnly) }
    guard let base=CVPixelBufferGetBaseAddress(pixels) else { return false }
    return base.assumingMemoryBound(to:UInt8.self)[py*CVPixelBufferGetBytesPerRow(pixels)+px*4+3] > 76
  }
}
final class SpikePanel: NSPanel {
  var onClick: (() -> Void)?
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
  override func mouseDown(with event: NSEvent) { onClick?() }
}

var hasLoggedWindowSample = false
func sampleWindowList() {
  guard let front = NSWorkspace.shared.frontmostApplication,
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return }
  let normal = list.filter { ($0[kCGWindowLayer as String] as? Int) == 0 }
  guard let item = normal.first(where: { ($0[kCGWindowOwnerPID as String] as? Int32) == front.processIdentifier }),
        let bounds = item[kCGWindowBounds as String] as? [String: Any] else { return }
  if !hasLoggedWindowSample {
    let nameMissing = item[kCGWindowName as String] == nil
    log("front app=\(front.localizedName ?? "unknown") bounds=\(bounds) kCGWindowName_missing=\(nameMissing)")
    hasLoggedWindowSample = true
  }
}

/// Each Apple Event is sent only by this signed SpikeApp and only with --folders.
func fetchFolders() -> Result<[CGRect], NSError> {
  let steps: [(String, String)] = [
    ("1_names", "tell application \"Finder\" to get name of every item of desktop"),
    ("2_classes", "tell application \"Finder\" to get class of every item of desktop"),
    ("3_folder_positions", "tell application \"Finder\" to get desktop position of every folder of desktop"),
    ("3b_exact_folders", "tell application \"Finder\" to get desktop position of every item of desktop"),
    ("4_desktop_icon_size", "tell application \"Finder\" to get icon size of icon view options of window of desktop")
  ]
  var records: [[String: Any]] = []
  var values: [String: NSAppleEventDescriptor] = [:]
  var errors: [String: NSError] = [:]
  func description(_ item: NSAppleEventDescriptor) -> Any {
    if item.descriptorType == 0x6c697374 {
      if item.numberOfItems == 0 { return [Any]() }
      return (1...item.numberOfItems).compactMap { item.atIndex($0) }.map { description($0) }
    }
    if let value = item.stringValue { return value }
    if [0x6c6f6e67,0x73686f72,0x636f6d70].contains(item.descriptorType) { return item.int32Value }
    return item.description
  }
  func persist() {
    guard let data = try? JSONSerialization.data(withJSONObject: records, options: [.prettyPrinted, .sortedKeys]) else { log("Finder diagnostics serialization failed"); return }
    let file=outputDir.appendingPathComponent("finder-diagnostics-\(Int(Date().timeIntervalSince1970)).json")
    guard FileManager.default.createFile(atPath:file.path,contents:data,attributes:[.posixPermissions:0o600]) else { log("Finder diagnostics write failed"); return }
    try? FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
    log("Finder diagnostics stored privately: \(file.lastPathComponent)")
  }
  func run(_ label: String, _ source: String) {
    var info: NSDictionary?
    let result=NSAppleScript(source:source)?.executeAndReturnError(&info)
    if let info {
      let code=(info[NSAppleScript.errorNumber] as? NSNumber)?.intValue ?? -1
      let message=(info[NSAppleScript.errorMessage] as? String) ?? "AppleScript error"
      let error=NSError(domain:"FinderAppleEvents",code:code,userInfo:[NSLocalizedDescriptionKey:message])
      errors[label]=error;records.append(["step":label,"query":source,"ok":false,"errorCode":code,"errorMessage":message])
      log("Finder step \(label) error=\(code)")
    } else if let result {
      values[label]=result;records.append(["step":label,"query":source,"ok":true,"value":description(result)])
      log("Finder step \(label) success items=\(result.numberOfItems) type=\(result.descriptorType)")
    } else {
      let error=NSError(domain:"FinderAppleEvents",code:-1,userInfo:[NSLocalizedDescriptionKey:"Unable to create or execute script"])
      errors[label]=error;records.append(["step":label,"query":source,"ok":false,"errorCode":-1])
      log("Finder step \(label) error=-1")
    }
  }
  for (label,source) in steps {
    run(label,source)
    if errors[label]?.code == -1743 { persist();return .failure(errors[label]!) }
  }
  if values["4_desktop_icon_size"] == nil {
    let alternatives: [(String,String)] = [
      ("4b_desktop_window", "tell application \"Finder\" to get icon size of icon view options of desktop window"),
      ("4c_default_preferences", "tell application \"Finder\" to get icon size of icon view options of preferences")
    ]
    for (label,source) in alternatives {
      run(label,source)
      if errors[label]?.code == -1743 { persist();return .failure(errors[label]!) }
      if values[label] != nil { break }
    }
  }
  defer { persist() }
  guard let positionList=values["3b_exact_folders"] else {
    return .failure(errors["3b_exact_folders"] ?? NSError(domain:"FinderAppleEvents",code:-1))
  }
  let sizeKeys=["4_desktop_icon_size","4b_desktop_window","4c_default_preferences"]
  guard let sizeKey=sizeKeys.first(where:{values[$0] != nil}), let sizeDesc=values[sizeKey],let screen=NSScreen.main else {
    return .failure(errors["4_desktop_icon_size"] ?? NSError(domain:"FinderAppleEvents",code:-1))
  }
  let side=CGFloat(sizeDesc.int32Value)
  guard side>0 else { return .failure(NSError(domain:"FinderAppleEvents",code:-1,userInfo:[NSLocalizedDescriptionKey:"Invalid icon size"])) }
  if sizeKey == "4c_default_preferences" { log("Finder icon size from default preferences; desktop match not yet verified") }
  guard let classes=values["2_classes"],classes.numberOfItems == positionList.numberOfItems else {
    return .failure(NSError(domain:"FinderAppleEvents",code:-1,userInfo:[NSLocalizedDescriptionKey:"Desktop item and position counts differ"]))
  }
  var result:[CGRect]=[]
  if positionList.numberOfItems>0 {
    for index in 1...positionList.numberOfItems {
      guard let itemClass=classes.atIndex(index) else { return .failure(NSError(domain:"FinderAppleEvents",code:-1)) }
      guard itemClass.typeCodeValue == 0x63666f6c else { continue } // exact Finder folder class, excluding disks
      guard let point=positionList.atIndex(index),point.numberOfItems>=2,let dx=point.atIndex(1),let dy=point.atIndex(2) else {
        return .failure(NSError(domain:"FinderAppleEvents",code:-1,userInfo:[NSLocalizedDescriptionKey:"Unexpected desktop position descriptor"]))
      }
      let x=CGFloat(dx.int32Value),y=CGFloat(dy.int32Value)
      result.append(CGRect(x:screen.frame.minX+x-side/2,y:screen.frame.maxY-y-side/2,width:side,height:side))
    }
  }
  log("Finder parsed folders=\(result.count) iconSize=\(side) source=\(sizeKey)")
  return .success(result)
}

final class Delegate: NSObject, NSApplicationDelegate {
  var window: SpikePanel?
  var statusItem: NSStatusItem?
  var timer: Timer?, windowTimer: Timer?
  var players: [CatPlayer] = []
  var renderer: MetalRenderer?
  var smallRenderers: [MetalRenderer] = []
  var useE9 = false
  var hovered: Int?
  var direction: CGFloat = 1
  var movingX: CGFloat = 0
  var screenFrame: CGRect = .zero
  var lastFrameTime: TimeInterval = 0
  var nextFrameTime: TimeInterval = 0
  var turningUntil: TimeInterval = 0
  var submitted = 0
  func applicationDidFinishLaunching(_ notification: Notification) {
    let args=CommandLine.arguments
    useE9=args.contains("--e9")
    let idx=args.firstIndex(of:"--duration")
    let requested=idx.flatMap { $0+1 < args.count ? Double(args[$0+1]) : nil } ?? 600
    let duration=max(1,min(600,requested.isFinite ? requested : 600))
    DispatchQueue.main.asyncAfter(deadline:.now()+max(0,duration-0.1)) { log("safety timeout"); NSApp.terminate(nil) }
    DispatchQueue.global(qos:.userInitiated).asyncAfter(deadline:.now()+duration) { _exit(0) }
    guard let screen=NSScreen.main else { log("No screen"); NSApp.terminate(nil); return }
    screenFrame=screen.frame; movingX=screenFrame.width/3
    let panel=SpikePanel(contentRect:screenFrame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
    panel.isOpaque=false;panel.backgroundColor = .clear;panel.hasShadow=false;panel.level = .statusBar
    panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.stationary];panel.ignoresMouseEvents=true
    let view=NSView(frame:CGRect(origin:.zero,size:screenFrame.size));view.wantsLayer=true;view.layer?.backgroundColor=NSColor.clear.cgColor
    do {
      if useE9 {
        smallRenderers=try (0..<2).map { _ in try MetalRenderer(size:CGSize(width:280,height:280),scale:screen.backingScaleFactor) }
        CATransaction.begin();CATransaction.setDisableActions(true)
        for (i,small) in smallRenderers.enumerated() {
          small.layer.position=CGPoint(x:i == 0 ? movingX : screenFrame.width*2/3,y:155)
          view.layer?.addSublayer(small.layer)
        }
        CATransaction.commit()
      } else {
        let renderer=try MetalRenderer(size:screenFrame.size,scale:screen.backingScaleFactor)
        view.layer?.addSublayer(renderer.layer);self.renderer=renderer
      }
      players=[try CatPlayer(name:"xiashu-walk",url:outputDir.appendingPathComponent("xiashu-walk.mov"),frameRange:57..<77),
               try CatPlayer(name:"xiaodongxi-idle",url:outputDir.appendingPathComponent("xiaodongxi-idle.mov"))]
      guard players.allSatisfy({ $0.advance() }) else { throw NSError(domain:"InitialFrame",code:1) }
    } catch { log("startup error: \(error)"); NSApp.terminate(nil); return }
    panel.contentView=view;panel.onClick = { [weak self] in
      guard let self else { return }; log("mouse click \(self.hovered.map { self.players[$0].name } ?? "unknown")")
    }
    panel.orderFrontRegardless();window=panel
    let item=NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
    item.button?.image=NSImage(systemSymbolName:"pawprint.fill",accessibilityDescription:"我家的猫技术验证")
    let menu=NSMenu();menu.addItem(withTitle:"退出",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
    item.menu=menu;statusItem=item
    timer=Timer.scheduledTimer(withTimeInterval:1.0/60,repeats:true) { [weak self] _ in self?.tick() }
    windowTimer=Timer.scheduledTimer(withTimeInterval:1,repeats:true) { _ in sampleWindowList() }
    sampleWindowList();log("started Metal \(useE9 ? "E9" : "E8") G1 cats=2 duration=\(duration)")
    if args.contains("--folders") {
      switch fetchFolders() {
      case .success(let rects):
        for rect in rects {
          let local=rect.offsetBy(dx:-screenFrame.minX,dy:-screenFrame.minY)
          let shape=CAShapeLayer();shape.path=CGPath(rect:local,transform:nil);shape.strokeColor=NSColor.red.cgColor
          shape.fillColor=NSColor.clear.cgColor;shape.lineWidth=3;view.layer?.addSublayer(shape)
        }
        log("Finder folder boxes=\(rects.count)")
      case .failure(let error):
        log("Finder error code=\(error.code): \(error.localizedDescription)")
        let label=CATextLayer();label.string=error.code == -1743 ? "未授权" : "文件夹查询失败 \(error.code)"
        label.foregroundColor=NSColor.red.cgColor;label.fontSize=24;label.alignmentMode = .center
        label.frame=CGRect(x:screenFrame.width/2-200,y:screenFrame.height-90,width:400,height:40)
        label.contentsScale=screen.backingScaleFactor;view.layer?.addSublayer(label)
      }
    }
  }
  func tick() {
    guard players.count == 2,let window, (useE9 ? smallRenderers.count == 2 : renderer != nil) else { return }
    let now=ProcessInfo.processInfo.systemUptime
    let positions=[movingX,screenFrame.width*2/3]
    let mouse=NSEvent.mouseLocation
    let local=CGPoint(x:mouse.x-screenFrame.minX,y:mouse.y-screenFrame.minY)
    var hit:Int?
    for i in (0..<2).reversed() {
      if players[i].containsOpaque(local,center:CGPoint(x:positions[i],y:155),mirrored:i==0 && direction<0) { hit=i;break }
    }
    if hovered != hit {
      if let old=hovered { log("mouse exit \(players[old].name)") }
      if let hit { log("mouse enter \(players[hit].name)") }
      hovered=hit
    }
    window.ignoresMouseEvents = hit == nil
    if nextFrameTime == 0 { nextFrameTime=now }
    guard now >= nextFrameTime else { return }
    let delta=lastFrameTime == 0 ? 0 : min(now-lastFrameTime,0.1);lastFrameTime=now
    var justTurned=false
    if turningUntil>0 && now>=turningUntil { turningUntil=0;direction = -direction;justTurned=true;log("walk turn complete; direction=\(direction)") }
    if players[0].isHealthy && turningUntil == 0 && !justTurned {
      movingX += direction*80*delta
      if movingX>screenFrame.width-150 { movingX=screenFrame.width-150;turningUntil=now+0.3;log("walk turn pause") }
      else if movingX<150 { movingX=150;turningUntil=now+0.3;log("walk turn pause") }
    }
    let walkChanged = turningUntil == 0 ? players[0].advance() : false
    let idleChanged = players[1].advance()
    do {
      if useE9 {
        CATransaction.begin();CATransaction.setDisableActions(true)
        smallRenderers[0].layer.position=CGPoint(x:movingX,y:155)
        CATransaction.commit()
        for (i,changed) in [walkChanged,idleChanged].enumerated() where changed {
          if let pixels=players[i].pixels,
             try smallRenderers[i].renderOne(buffer:pixels,mirror:i==0 && direction<0,highlighted:hovered==i) {
            submitted += 1
            if submitted % 48 == 0 { log("Metal E9 submitted layers=\(submitted)") }
          }
        }
      } else if (walkChanged || idleChanged),let renderer,let a=players[0].pixels,let b=players[1].pixels {
        if try renderer.render(buffers:[a,b],positions:[movingX,screenFrame.width*2/3],mirror:direction<0,highlighted:hovered) {
          submitted += 1
          if submitted % 24 == 0 { log("Metal submitted frames=\(submitted)") }
        }
      }
    } catch { log("Metal frame error: \(error)"); NSApp.terminate(nil); return }
    nextFrameTime += 1.0/24
    if now-nextFrameTime>1.0/24 { nextFrameTime=now+1.0/24 }
  }
}
let app=NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate=Delegate();app.delegate=delegate;app.run()
