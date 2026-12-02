import Foundation
import Metal

/// Shared by live rendering and offscreen pixel-level regression tests.
enum StageShaders {
  static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Out { float4 position [[position]]; float2 uv; };
    vertex Out vertex_main(uint id [[vertex_id]], constant float4 &rect [[buffer(0)]]) {
      const float2 points[4]={float2(-1,-1),float2(1,-1),float2(-1,1),float2(1,1)};
      float2 p=points[id]; Out o; o.position=float4(rect.xy+p*rect.zw,0,1);o.uv=float2((p.x+1)*0.5,1-(p.y+1)*0.5);return o;
    }
    vertex Out vertex_rotated(uint id [[vertex_id]], constant float4 &rect [[buffer(0)]], constant float4 &rotation [[buffer(1)]]) {
      const float2 points[4]={float2(-1,-1),float2(1,-1),float2(-1,1),float2(1,1)};
      float2 p=points[id],pivot=rotation.zw,d=(p-pivot)*rect.zw;float c=cos(rotation.x),s=sin(rotation.x),aspect=rotation.y;
      Out o;o.position=float4(rect.xy+pivot*rect.zw+float2(c*d.x-s*d.y/aspect,s*d.x*aspect+c*d.y),0,1);
      o.uv=float2((p.x+1)*0.5,1-(p.y+1)*0.5);return o;
    }
    float4 sample_frame(texture2d<float> tex, sampler s, float2 p, float4 map, float flip, float straight) {
      float2 uv=(p-map.xy)/map.zw;
      if (any(uv < 0.0) || any(uv > 1.0)) return float4(0.0);
      if (flip > 0.5) uv.x=1.0-uv.x;
      float4 color=tex.sample(s,uv);
      if (straight > 0.5) color.rgb *= color.a;
      return color;
    }
    fragment float4 cat(Out in [[stage_in]],texture2d<float> current [[texture(0)]],texture2d<float> old [[texture(1)]],constant float &amount [[buffer(0)]],constant float4 &currentMap [[buffer(1)]],constant float4 &oldMap [[buffer(2)]],constant float4 &flags [[buffer(3)]]) {
      constexpr sampler s(coord::normalized,address::clamp_to_edge,filter::linear);
      return mix(sample_frame(old,s,in.uv,oldMap,flags.y,flags.w),sample_frame(current,s,in.uv,currentMap,flags.x,flags.z),amount);
    }
    // Composite both single cats in premultiplied space before interpolating
    // with the pair image; blending three independently faded quads is wrong.
    fragment float4 pair_transition(Out in [[stage_in]],texture2d<float> a [[texture(0)]],texture2d<float> b [[texture(1)]],texture2d<float> pair [[texture(2)]],constant float &amount [[buffer(0)]],constant float4 &mapA [[buffer(1)]],constant float4 &mapB [[buffer(2)]],constant float4 &mapPair [[buffer(3)]],constant float4 &flips [[buffer(4)]],constant float4 &straight [[buffer(5)]]) {
      constexpr sampler s(coord::normalized,address::clamp_to_edge,filter::linear);
      float4 first=sample_frame(a,s,in.uv,mapA,flips.x,straight.x);
      float4 second=sample_frame(b,s,in.uv,mapB,flips.y,straight.y);
      float4 single=second+first*(1.0-second.a);
      float4 together=sample_frame(pair,s,in.uv,mapPair,flips.z,straight.z);
      return mix(single,together,amount);
    }
    fragment float4 shadow(Out in [[stage_in]], constant float &opacity [[buffer(0)]]) {
      float2 q=(in.uv-float2(0.5))*2.0;float alpha=0.22*opacity*(1.0-smoothstep(0.45,1.0,length(q)));return float4(0,0,0,alpha);
    }
    """
  static func make(
    device: MTLDevice, library: MTLLibrary, fragment: String, vertex: String = "vertex_main"
  ) throws -> MTLRenderPipelineState {
    let desc = MTLRenderPipelineDescriptor()
    desc.vertexFunction = library.makeFunction(name: vertex)
    desc.fragmentFunction = library.makeFunction(name: fragment)
    guard let color = desc.colorAttachments[0] else {
      throw StageDecodeError.message("Metal color attachment unavailable")
    }
    color.pixelFormat = .bgra8Unorm
    color.isBlendingEnabled = true
    color.rgbBlendOperation = .add
    color.alphaBlendOperation = .add
    color.sourceRGBBlendFactor = .one
    color.destinationRGBBlendFactor = .oneMinusSourceAlpha
    color.sourceAlphaBlendFactor = .one
    color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
    return try device.makeRenderPipelineState(descriptor: desc)
  }
}
