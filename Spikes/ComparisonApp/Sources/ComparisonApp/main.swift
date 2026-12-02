import AppKit
@preconcurrency import AVFoundation
import CoreGraphics
import CoreImage
import CoreVideo
import Foundation
import IOSurface
import QuartzCore
import SpriteKit

let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Projects/my-cats-assets/spike")
func log(_ message: String) {
  let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
  let path = dir.appendingPathComponent("comparison.log")
  if !FileManager.default.fileExists(atPath: path.path) { FileManager.default.createFile(atPath: path.path, contents: nil) }
  if let file = try? FileHandle(forWritingTo: path) { defer { try? file.close() }; try? file.seekToEnd(); try? file.write(contentsOf: Data(line.utf8)) }
  print(message)
}

final class Decoder {
  let name: String
  let url: URL
  let metalCompatible: Bool
  var buffer: CVPixelBuffer?
  var frameCount = 0
  var surfaceIDs = Set<UInt32>()
  var readerCount = 0
  private var reader: AVAssetReader?
  private var output: AVAssetReaderTrackOutput?
  init(_ name: String, metalCompatible: Bool = false) throws { self.name = name; self.metalCompatible = metalCompatible; self.url = dir.appendingPathComponent(name + ".mov"); try reset() }
  func reset() throws {
    readerCount += 1
    let asset = AVURLAsset(url: url)
    guard let track = asset.tracks(withMediaType: .video).first else { throw NSError(domain: "Comparison", code: 1) }
    let r = try AVAssetReader(asset: asset)
    var settings: [String: Any] = [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
      kCVPixelBufferIOSurfacePropertiesKey as String: [:]
    ]
    if metalCompatible { settings[kCVPixelBufferMetalCompatibilityKey as String] = true }
    let o = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
    guard r.canAdd(o) else { throw NSError(domain: "Comparison", code: 2) }
    r.add(o); guard r.startReading() else { throw r.error ?? NSError(domain: "Comparison", code: 3) }
    reader = r; output = o
  }
  func advance() throws -> CVPixelBuffer {
    var sample = output?.copyNextSampleBuffer()
    if sample == nil { try reset(); sample = output?.copyNextSampleBuffer() }
    guard let sample, let b = CMSampleBufferGetImageBuffer(sample) else { throw NSError(domain: "Comparison", code: 4) }
    if let surface = CVPixelBufferGetIOSurface(b)?.takeUnretainedValue() { surfaceIDs.insert(IOSurfaceGetID(surface)) }
    buffer = b; frameCount += 1; return b
  }
  func hit(x: CGFloat, y: CGFloat, mirrored: Bool) -> Bool {
    guard x >= 0, x <= 1, y >= 0, y <= 1, let b = buffer else { return false }
    let width=CVPixelBufferGetWidth(b), height=CVPixelBufferGetHeight(b)
    let px=min(width-1,max(0,Int((mirrored ? 1-x : x)*CGFloat(width))))
    let py=min(height-1,max(0,Int((1-y)*CGFloat(height))))
    CVPixelBufferLockBaseAddress(b, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
    guard let base=CVPixelBufferGetBaseAddress(b) else { return false }
    return base.assumingMemoryBound(to: UInt8.self)[py*CVPixelBufferGetBytesPerRow(b)+px*4+3] > 76
  }
}

final class Panel: NSPanel {
  var onClick: (() -> Void)?
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
  override func mouseDown(with event: NSEvent) { onClick?() }
}

final class SpriteScene: SKScene {
  var decoders:[Decoder]=[]
  var sprites:[SKSpriteNode]=[]
  weak var panel: Panel?
  var last:TimeInterval=0, nextFrame:TimeInterval=0
  var direction:CGFloat=1
  let context=CIContext()
  var hovered:Int?
  override func update(_ time: TimeInterval) {
    let delta=last == 0 ? 0 : min(time-last,0.1); last=time
    if nextFrame == 0 { nextFrame=time }
    if time >= nextFrame {
      for (index,d) in decoders.enumerated() {
        do { let b=try d.advance(); let ci=CIImage(cvPixelBuffer:b); if let cg=context.createCGImage(ci,from:ci.extent) { sprites[index].texture=SKTexture(cgImage:cg) } }
        catch { log("decode failure \(error)"); NSApp.terminate(nil); return }
      }
      nextFrame += 1.0/24; if time-nextFrame > 1.0/24 { nextFrame=time+1.0/24 }
    }
    if sprites.count == 3 {
      let moving=sprites[1]; moving.position.x += direction*80*delta
      if moving.position.x > size.width-150 { moving.position.x=size.width-150; direction = -1 }
      if moving.position.x < 150 { moving.position.x=150; direction = 1 }
      moving.xScale=direction < 0 ? -1 : 1
    }
    let mouse=NSEvent.mouseLocation, frame=panel?.frame ?? .zero
    let local=CGPoint(x:mouse.x-frame.minX,y:mouse.y-frame.minY)
    hovered=nil
    for index in sprites.indices.reversed() {
      let sprite=sprites[index], f=sprite.frame
      if f.contains(local) && decoders[index].hit(x:(local.x-f.minX)/f.width,y:(local.y-f.minY)/f.height,mirrored:sprite.xScale<0) { hovered=index; break }
    }
    panel?.ignoresMouseEvents = hovered == nil
  }
}

final class Delegate:NSObject,NSApplicationDelegate {
  var panels:[Panel]=[], decoders:[Decoder]=[], layers:[CALayer]=[]
  var scene:SpriteScene?, timer:Timer?, reportTimer:Timer?, status:NSStatusItem?
  var advanced:AdvancedRenderer?
  var variant="E1", nextFrame:TimeInterval=0, last:TimeInterval=0
  var movingX:CGFloat=0, direction:CGFloat=1
  var screenRect:CGRect = .zero
  var hovered:Int?
  func newPanel(_ frame:CGRect) -> Panel {
    let p=Panel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
    p.isOpaque=false; p.backgroundColor = .clear; p.hasShadow=false; p.level = .statusBar
    p.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.stationary]; p.ignoresMouseEvents=true
    p.onClick={ [weak self] in log("click cat \(self?.hovered.map(String.init) ?? "unknown")") }
    return p
  }
  func applicationDidFinishLaunching(_ note:Notification) {
    let args=CommandLine.arguments
    if let i=args.firstIndex(of:"--variant"), i+1<args.count { variant=args[i+1] }
    guard ["E1","E2","E3","E4","E5","E6","E7","E8","R1"].contains(variant), let screen=NSScreen.main else { log("invalid variant or missing screen"); NSApp.terminate(nil); return }
    let duration:Double = 120
    DispatchQueue.main.asyncAfter(deadline:.now()+duration-0.1) { NSApp.terminate(nil) }
    DispatchQueue.global().asyncAfter(deadline:.now()+duration) { _exit(0) }
    screenRect=screen.frame; movingX=screenRect.width/2
    let item=NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
    item.button?.image=NSImage(systemSymbolName:"pawprint.fill",accessibilityDescription:"MyCats Comparison")
    let menu=NSMenu(); menu.addItem(withTitle:"退出",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q"); item.menu=menu;status=item
    do {
      if ["E6","E7","E8","R1"].contains(variant) {
        advanced = try AdvancedRenderer(variant:variant, screen:screen, makePanel:newPanel)
        return
      }
      if ["E3","E4","E5"].contains(variant) { decoders=try ["xiashu-idle","xiashu-walk","xiaodongxi-idle"].map { try Decoder($0) } }
      if ["E1","E2","E3"].contains(variant) {
        let panel=newPanel(screenRect)
        let view=SKView(frame:CGRect(origin:.zero,size:screenRect.size)); view.allowsTransparency=true
        if variant != "E1" { view.preferredFramesPerSecond=30 }
        let scene=SpriteScene(size:screenRect.size);scene.backgroundColor = .clear;scene.scaleMode = .resizeFill; scene.panel=panel;scene.decoders=decoders
        for i in decoders.indices {
          let sprite=SKSpriteNode(color:.clear,size:CGSize(width:280,height:280))
          sprite.position=CGPoint(x:screenRect.width*CGFloat(i+1)/4,y:155)
          scene.addChild(sprite);scene.sprites.append(sprite)
        }
        panel.contentView=view;view.presentScene(scene);panel.orderFrontRegardless();panels=[panel];self.scene=scene
        log("started \(variant) SKView fps=\(view.preferredFramesPerSecond)")
      } else {
        let full=variant == "E4"
        if full {
          let panel=newPanel(screenRect), view=NSView(frame:CGRect(origin:.zero,size:screenRect.size)); view.wantsLayer=true
          view.layer?.backgroundColor=NSColor.clear.cgColor;panel.contentView=view;panel.orderFrontRegardless();panels=[panel]
          for i in 0..<3 {
            let layer=CALayer();layer.bounds=CGRect(x:0,y:0,width:280,height:280)
            layer.position=CGPoint(x:screenRect.width*CGFloat(i+1)/4,y:155);view.layer?.addSublayer(layer);layers.append(layer)
          }
        } else {
          for i in 0..<3 {
            let center=CGPoint(x:screenRect.minX+screenRect.width*CGFloat(i+1)/4,y:screenRect.minY+155)
            let frame=CGRect(x:center.x-140,y:center.y-140,width:280,height:280)
            let panel=newPanel(frame),view=NSView(frame:CGRect(origin:.zero,size:frame.size));view.wantsLayer=true
            view.layer?.backgroundColor=NSColor.clear.cgColor;panel.contentView=view
            let layer=CALayer();layer.frame=view.bounds;view.layer?.addSublayer(layer); layers.append(layer)
            panel.orderFrontRegardless();panels.append(panel)
          }
        }
        // Fail instead of silently falling back to CPU copy if IOSurface output is unavailable.
        try advanceLayers()
        timer=Timer.scheduledTimer(withTimeInterval:1.0/60.0,repeats:true) { [weak self] _ in self?.tickLayers() }
        log("started \(variant) 3 CALayers IOSurface")
      }
      if !decoders.isEmpty {
        reportTimer=Timer.scheduledTimer(withTimeInterval:10,repeats:true) { [weak self] _ in
          guard let self else { return }
          let counts=self.decoders.map { "\($0.name)=frames:\($0.frameCount),surfaceIDs:\($0.surfaceIDs.count),readers:\($0.readerCount)" }.joined(separator:";")
          let x=self.scene?.sprites.dropFirst().first?.position.x ?? self.movingX
          let unique=self.decoders.reduce(into:Set<UInt32>()) { $0.formUnion($1.surfaceIDs) }.count
          log("\(self.variant) framecounts \(counts) unionSurfaceIDs=\(unique) walkX=\(String(format: "%.1f",x))")
        }
      }
    } catch { log("startup error \(error)");NSApp.terminate(nil) }
  }
  func advanceLayers() throws {
    CATransaction.begin();CATransaction.setDisableActions(true); defer { CATransaction.commit() }
    for i in 0..<3 {
      let buffer=try decoders[i].advance()
      guard let surface=CVPixelBufferGetIOSurface(buffer)?.takeUnretainedValue() else { throw NSError(domain:"MissingIOSurface",code:i) }
      layers[i].contents=surface
    }
  }
  func tickLayers() {
    let now=ProcessInfo.processInfo.systemUptime
    let delta=last == 0 ? 0 : min(now-last,0.1);last=now
    if nextFrame == 0 { nextFrame=now }
    if now >= nextFrame {
      do { try advanceLayers() } catch { log("decode error \(error)");NSApp.terminate(nil);return }
      nextFrame += 1.0/24; if now-nextFrame>1.0/24 { nextFrame=now+1.0/24 }
    }
    movingX += direction*80*delta
    if movingX > screenRect.width-150 { movingX=screenRect.width-150;direction = -1 }
    if movingX < 150 { movingX=150;direction = 1 }
    CATransaction.begin();CATransaction.setDisableActions(true)
    if variant == "E4" { layers[1].position.x=movingX } else { panels[1].setFrameOrigin(CGPoint(x:screenRect.minX+movingX-140,y:screenRect.minY+15)) }
    layers[1].transform=CATransform3DMakeScale(direction < 0 ? -1 : 1,1,1)
    CATransaction.commit()
    let mouse=NSEvent.mouseLocation
    hovered=nil
    for i in (0..<3).reversed() {
      let rect:CGRect = variant == "E4" ? layers[i].frame.offsetBy(dx:screenRect.minX,dy:screenRect.minY) : panels[i].frame
      if rect.contains(mouse) && decoders[i].hit(x:(mouse.x-rect.minX)/rect.width,y:(mouse.y-rect.minY)/rect.height,mirrored:i == 1 && direction < 0) { hovered=i;break }
    }
    if variant == "E4" { panels[0].ignoresMouseEvents = hovered == nil }
    else { for i in 0..<3 { panels[i].ignoresMouseEvents = hovered != i } }
  }
}
let app=NSApplication.shared;app.setActivationPolicy(.accessory)
let delegate=Delegate();app.delegate=delegate;app.run()
