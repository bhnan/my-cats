import Accelerate
import AppKit
@preconcurrency import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation
import IOSurface
import Metal
import QuartzCore

final class AdvancedRenderer {
  let variant:String
  let screen:NSScreen
  var window:NSWindow!
  var layers:[CALayer]=[]
  var players:[AVQueuePlayer]=[]
  var loopers:[AVPlayerLooper]=[]
  var decoders:[Decoder]=[]
  var ring:[[CVPixelBuffer]]=[]
  var ringIndex=[Int](repeating:0,count:3)
  var timer:Timer?, reportTimer:Timer?
  var last:TimeInterval=0,nextFrame:TimeInterval=0
  var x:CGFloat,direction:CGFloat=1
  var metal:MetalRenderer?
  var presentedFrames=0

  init(variant:String,screen:NSScreen,makePanel:(CGRect)->Panel) throws {
    self.variant=variant;self.screen=screen;self.x=screen.frame.width/2
    if variant == "R1" {
      let w=NSWindow(contentRect:CGRect(x:150,y:150,width:300,height:300),styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false)
      w.isOpaque=true;w.backgroundColor = .black;w.level = .normal
      let view=NSView(frame:CGRect(x:0,y:0,width:300,height:300));view.wantsLayer=true;view.layer?.backgroundColor=NSColor.black.cgColor
      let url=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Projects/my-cats-assets/素材/xiashu/idle.mp4")
      let player=AVQueuePlayer(), looper=AVPlayerLooper(player:player,templateItem:AVPlayerItem(url:url))
      let layer=AVPlayerLayer(player:player);layer.frame=view.bounds;layer.videoGravity = .resizeAspect;view.layer?.addSublayer(layer)
      w.contentView=view;w.orderFrontRegardless();window=w;players=[player];loopers=[looper];layers=[layer];player.isMuted=true;player.play()
      reportTimer=Timer.scheduledTimer(withTimeInterval:10,repeats:true) { [weak self] _ in self?.report() }
      log("started R1 opaque 300x300 AVQueuePlayer/AVPlayerLooper")
      return
    }
    let panel=makePanel(screen.frame)
    let view=NSView(frame:CGRect(origin:.zero,size:screen.frame.size));view.wantsLayer=true
    view.layer?.backgroundColor=NSColor.clear.cgColor;panel.contentView=view;panel.orderFrontRegardless();window=panel
    if variant == "E6" {
      for i in 0..<3 {
        let name=["xiashu-idle","xiashu-walk","xiaodongxi-idle"][i]
        let player=AVQueuePlayer(), looper=AVPlayerLooper(player:player,templateItem:AVPlayerItem(url:dir.appendingPathComponent(name+".mov")))
        let layer=AVPlayerLayer(player:player);layer.isOpaque=false;layer.backgroundColor=NSColor.clear.cgColor
        layer.bounds=CGRect(x:0,y:0,width:280,height:280);layer.position=CGPoint(x:screen.frame.width*CGFloat(i+1)/4,y:155);layer.videoGravity = .resizeAspect
        view.layer?.addSublayer(layer);layers.append(layer);players.append(player);loopers.append(looper);player.isMuted=true;player.play()
      }
      log("started E6 three AVPlayerLayer + AVQueuePlayer/Looper; no hit testing")
    } else if variant == "E7" {
      decoders=try ["xiashu-idle","xiashu-walk","xiaodongxi-idle"].map { try Decoder($0) }
      for i in 0..<3 {
        let layer=CALayer();layer.bounds=CGRect(x:0,y:0,width:280,height:280);layer.position=CGPoint(x:screen.frame.width*CGFloat(i+1)/4,y:155)
        view.layer?.addSublayer(layer);layers.append(layer)
        var buffers:[CVPixelBuffer]=[]
        for _ in 0..<3 {
          var maybe:CVPixelBuffer?
          let attrs=[kCVPixelBufferIOSurfacePropertiesKey as String:[:]] as CFDictionary
          guard CVPixelBufferCreate(kCFAllocatorDefault,640,640,kCVPixelFormatType_32BGRA,attrs,&maybe)==kCVReturnSuccess,let b=maybe,
                CVPixelBufferGetIOSurface(b) != nil else { throw NSError(domain:"RingAllocation",code:i) }
          buffers.append(b)
        }
        ring.append(buffers)
      }
      let ids=ring.flatMap { $0 }.compactMap { CVPixelBufferGetIOSurface($0)?.takeUnretainedValue() }.map { IOSurfaceGetID($0) }
      guard Set(ids).count==9 else { throw NSError(domain:"RingMustContainNineUniqueSurfaces",code:ids.count) }
      log("started E7 fixed output IOSurface IDs=\(ids)")
    } else if variant == "E8" {
      decoders=try ["xiashu-idle","xiashu-walk","xiaodongxi-idle"].map { try Decoder($0,metalCompatible:true) }
      let renderer=try MetalRenderer(size:screen.frame.size,scale:screen.backingScaleFactor)
      view.layer?.addSublayer(renderer.layer);metal=renderer
      log("started E8 CAMetalLayer + CVMetalTextureCache")
    } else { throw NSError(domain:"UnknownVariant",code:1) }
    timer=Timer.scheduledTimer(withTimeInterval:1.0/60,repeats:true) { [weak self] _ in self?.tick() }
    reportTimer=Timer.scheduledTimer(withTimeInterval:10,repeats:true) { [weak self] _ in self?.report() }
  }
  func report() {
    if !players.isEmpty {
      let values=players.enumerated().map { "\($0.offset):rate=\($0.element.rate),time=\(String(format:"%.2f",$0.element.currentTime().seconds))" }.joined(separator:";")
      log("\(variant) players \(values)")
    } else {
      let c=decoders.map { "\($0.name)=frames:\($0.frameCount),surfaceIDs:\($0.surfaceIDs.count),readers:\($0.readerCount)" }.joined(separator:";")
      let ids=decoders.reduce(into:Set<UInt32>()) { $0.formUnion($1.surfaceIDs) }
      log("\(variant) frames \(c) unionSourceSurfaceIDs=\(ids.count) rendered=\(presentedFrames) walkX=\(String(format:"%.1f",x))")
    }
  }
  func advanceRing() throws {
    CATransaction.begin();CATransaction.setDisableActions(true);defer { CATransaction.commit() }
    for i in 0..<3 {
      let source=try decoders[i].advance(),dest=ring[i][ringIndex[i]]
      ringIndex[i]=(ringIndex[i]+1)%3
      CVPixelBufferLockBaseAddress(source,.readOnly); CVPixelBufferLockBaseAddress(dest,[])
      guard let src=CVPixelBufferGetBaseAddress(source),let dst=CVPixelBufferGetBaseAddress(dest) else {
        CVPixelBufferUnlockBaseAddress(dest,[]);CVPixelBufferUnlockBaseAddress(source,.readOnly);throw NSError(domain:"PixelAddress",code:i)
      }
      var sb=vImage_Buffer(data:src,height:vImagePixelCount(640),width:vImagePixelCount(640),rowBytes:CVPixelBufferGetBytesPerRow(source))
      var db=vImage_Buffer(data:dst,height:vImagePixelCount(640),width:vImagePixelCount(640),rowBytes:CVPixelBufferGetBytesPerRow(dest))
      let error=vImageCopyBuffer(&sb,&db,4,vImage_Flags(kvImageNoFlags))
      CVPixelBufferUnlockBaseAddress(dest,[]);CVPixelBufferUnlockBaseAddress(source,.readOnly)
      guard error==kvImageNoError,let surface=CVPixelBufferGetIOSurface(dest)?.takeUnretainedValue() else { throw NSError(domain:"vImageCopy",code:Int(error)) }
      layers[i].contents=surface
    }
    presentedFrames += 1
  }
  func tick() {
    let now=ProcessInfo.processInfo.systemUptime
    let delta=last==0 ? 0 : min(now-last,0.1);last=now
    x += direction*80*delta
    if x>screen.frame.width-150 { x=screen.frame.width-150;direction = -1 }
    if x<150 { x=150;direction = 1 }
    if variant == "E6" || variant == "E7" {
      CATransaction.begin();CATransaction.setDisableActions(true)
      layers[1].position.x=x;layers[1].transform=CATransform3DMakeScale(direction < 0 ? -1 : 1,1,1)
      CATransaction.commit()
    }
    if variant == "E7" || variant == "E8" {
      if nextFrame==0 { nextFrame=now }
      if now>=nextFrame {
        do {
          if variant == "E7" { try advanceRing() }
          else {
            let buffers=try decoders.map { try $0.advance() }
            if try metal?.render(buffers:buffers,positions:[screen.frame.width/4,x,screen.frame.width*3/4],mirror:direction<0)==true { presentedFrames += 1 }
          }
        } catch { log("\(variant) frame error \(error)");NSApp.terminate(nil);return }
        nextFrame += 1.0/24; if now-nextFrame>1.0/24 { nextFrame=now+1.0/24 }
      }
      let mouse=NSEvent.mouseLocation
      let local=CGPoint(x:mouse.x-screen.frame.minX,y:mouse.y-screen.frame.minY)
      let positions:[CGFloat]=[screen.frame.width/4,x,screen.frame.width*3/4]
      var hit=false
      for i in (0..<3).reversed() {
        let rect=CGRect(x:positions[i]-140,y:15,width:280,height:280)
        if rect.contains(local) && decoders[i].hit(x:(local.x-rect.minX)/rect.width,y:(local.y-rect.minY)/rect.height,mirrored:i==1 && direction<0) { hit=true;break }
      }
      window.ignoresMouseEvents = !hit
    }
  }
}
