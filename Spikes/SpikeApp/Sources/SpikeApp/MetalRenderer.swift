import AppKit
import CoreVideo
import Foundation
import Metal
import QuartzCore

final class MetalRenderer {
  let layer:CAMetalLayer
  let device:MTLDevice
  let queue:MTLCommandQueue
  let pipeline:MTLRenderPipelineState
  let cache:CVMetalTextureCache
  let size:CGSize

  init(size:CGSize,scale:CGFloat) throws {
    self.size=size
    guard let device=MTLCreateSystemDefaultDevice(),let queue=device.makeCommandQueue() else { throw NSError(domain:"MetalDevice",code:1) }
    self.device=device;self.queue=queue
    var cache:CVMetalTextureCache?
    guard CVMetalTextureCacheCreate(kCFAllocatorDefault,nil,device,nil,&cache)==kCVReturnSuccess,let cache else { throw NSError(domain:"MetalTextureCache",code:1) }
    self.cache=cache
    let layer=CAMetalLayer();layer.device=device;layer.pixelFormat = .bgra8Unorm;layer.isOpaque=false
    layer.frame=CGRect(origin:.zero,size:size);layer.contentsScale=scale;layer.drawableSize=CGSize(width:size.width*scale,height:size.height*scale)
    layer.framebufferOnly=true;layer.displaySyncEnabled=true;self.layer=layer
    let shader="""
    #include <metal_stdlib>
    using namespace metal;
    struct Out { float4 position [[position]]; float2 uv; };
    vertex Out vertex_main(uint id [[vertex_id]], constant float4 &rect [[buffer(0)]]) {
      const float2 points[4] = {float2(-1,-1),float2(1,-1),float2(-1,1),float2(1,1)};
      float2 p=points[id]; Out o;
      o.position=float4(rect.xy + p * rect.zw,0,1);
      o.uv=float2((p.x+1)*0.5,1-(p.y+1)*0.5); return o;
    }
    fragment float4 fragment_main(Out in [[stage_in]], texture2d<float> texture [[texture(0)]], constant float &highlight [[buffer(0)]]) {
      constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear);
      float4 color=texture.sample(s,in.uv);
      color.rgb=mix(color.rgb,float3(1.0,1.0,0.0)*color.a,highlight);
      return color;
    }
    """
    let library=try device.makeLibrary(source:shader,options:nil)
    let desc=MTLRenderPipelineDescriptor();desc.vertexFunction=library.makeFunction(name:"vertex_main");desc.fragmentFunction=library.makeFunction(name:"fragment_main")
    guard let color=desc.colorAttachments[0] else { throw NSError(domain:"MetalPipeline",code:1) }
    color.pixelFormat = .bgra8Unorm;color.isBlendingEnabled=true
    color.rgbBlendOperation = .add;color.alphaBlendOperation = .add
    color.sourceRGBBlendFactor = .one;color.destinationRGBBlendFactor = .oneMinusSourceAlpha
    color.sourceAlphaBlendFactor = .one;color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
    pipeline=try device.makeRenderPipelineState(descriptor:desc)
  }

  func render(buffers:[CVPixelBuffer],positions:[CGFloat],mirror:Bool,highlighted:Int?) throws -> Bool {
    guard buffers.count==2,positions.count==2,let drawable=layer.nextDrawable(),let command=queue.makeCommandBuffer() else { return false }
    let pass=MTLRenderPassDescriptor();pass.colorAttachments[0].texture=drawable.texture
    pass.colorAttachments[0].loadAction = .clear;pass.colorAttachments[0].storeAction = .store
    pass.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,0)
    guard let encoder=command.makeRenderCommandEncoder(descriptor:pass) else { throw NSError(domain:"MetalEncoder",code:1) }
    encoder.setRenderPipelineState(pipeline)
    var held:[CVMetalTexture]=[]
    for i in 0..<2 {
      var image:CVMetalTexture?
      let status=CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault,cache,buffers[i],nil,.bgra8Unorm,CVPixelBufferGetWidth(buffers[i]),CVPixelBufferGetHeight(buffers[i]),0,&image)
      guard status==kCVReturnSuccess,let image,let texture=CVMetalTextureGetTexture(image) else { encoder.endEncoding();throw NSError(domain:"CVMetalTexture",code:Int(status)) }
      held.append(image)
      let halfWidth:Float=Float(280/size.width)*(i==0 && mirror ? -1 : 1)
      var rect=SIMD4<Float>(Float(positions[i]/size.width*2-1),Float(155/size.height*2-1),halfWidth,Float(280/size.height))
      encoder.setVertexBytes(&rect,length:MemoryLayout<SIMD4<Float>>.stride,index:0)
      encoder.setFragmentTexture(texture,index:0)
      var tint:Float = highlighted == i ? 0.2 : 0
      encoder.setFragmentBytes(&tint,length:MemoryLayout<Float>.size,index:0)
      encoder.drawPrimitives(type:.triangleStrip,vertexStart:0,vertexCount:4)
    }
    encoder.endEncoding();command.present(drawable)
    command.addCompletedHandler { _ in _ = held.count }
    command.commit();return true
  }
  /// E9: render exactly one cat into its own canvas-sized CAMetalLayer.
  func renderOne(buffer: CVPixelBuffer, mirror: Bool, highlighted: Bool) throws -> Bool {
    guard let drawable=layer.nextDrawable(),let command=queue.makeCommandBuffer() else { return false }
    let pass=MTLRenderPassDescriptor();pass.colorAttachments[0].texture=drawable.texture
    pass.colorAttachments[0].loadAction = .clear;pass.colorAttachments[0].storeAction = .store
    pass.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,0)
    guard let encoder=command.makeRenderCommandEncoder(descriptor:pass) else { throw NSError(domain:"MetalEncoder",code:1) }
    encoder.setRenderPipelineState(pipeline)
    var image:CVMetalTexture?
    let status=CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault,cache,buffer,nil,.bgra8Unorm,CVPixelBufferGetWidth(buffer),CVPixelBufferGetHeight(buffer),0,&image)
    guard status==kCVReturnSuccess,let image,let texture=CVMetalTextureGetTexture(image) else { encoder.endEncoding();throw NSError(domain:"CVMetalTexture",code:Int(status)) }
    var rect=SIMD4<Float>(0,0,mirror ? -1 : 1,1)
    encoder.setVertexBytes(&rect,length:MemoryLayout<SIMD4<Float>>.stride,index:0)
    encoder.setFragmentTexture(texture,index:0)
    var tint:Float=highlighted ? 0.2 : 0
    encoder.setFragmentBytes(&tint,length:MemoryLayout<Float>.size,index:0)
    encoder.drawPrimitives(type:.triangleStrip,vertexStart:0,vertexCount:4)
    encoder.endEncoding();command.present(drawable)
    command.addCompletedHandler { _ in _ = image }
    command.commit();return true
  }

}
