import Foundation
import Metal
import Testing

@testable import Stage

@Test func productionMetalBlendPreservesOpaqueAlphaAndPremultipliesCorrectly() throws {
  let device = try #require(MTLCreateSystemDefaultDevice())
  let queue = try #require(device.makeCommandQueue())
  let library = try device.makeLibrary(source: StageShaders.source, options: nil)
  let pipeline = try StageShaders.make(device: device, library: library, fragment: "cat")
  func texture(_ bytes: [UInt8]) throws -> MTLTexture {
    let d = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false)
    d.storageMode = .shared
    d.usage = [.shaderRead, .renderTarget]
    let t = try #require(device.makeTexture(descriptor: d))
    bytes.withUnsafeBytes { p in
      t.replace(
        region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: p.baseAddress!,
        bytesPerRow: 4)
    }
    return t
  }
  func draw(old: [UInt8], new: [UInt8], amount: Float, straight: Bool = false) throws -> [UInt8] {
    let a = try texture(old)
    let b = try texture(new)
    let output = try texture([0, 0, 0, 0])
    let command = try #require(queue.makeCommandBuffer())
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = output
    pass.colorAttachments[0].loadAction = .clear
    pass.colorAttachments[0].storeAction = .store
    pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
    let enc = try #require(command.makeRenderCommandEncoder(descriptor: pass))
    enc.setRenderPipelineState(pipeline)
    var rect = SIMD4<Float>(0, 0, 1, 1)
    var alpha = amount
    var current = SIMD4<Float>(0, 0, 1, 1)
    var previous = current
    var flags = SIMD4<Float>(0, 0, straight ? 1 : 0, straight ? 1 : 0)
    enc.setVertexBytes(&rect, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
    enc.setFragmentTexture(b, index: 0)
    enc.setFragmentTexture(a, index: 1)
    enc.setFragmentBytes(&alpha, length: MemoryLayout<Float>.stride, index: 0)
    enc.setFragmentBytes(&current, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
    enc.setFragmentBytes(&previous, length: MemoryLayout<SIMD4<Float>>.stride, index: 2)
    enc.setFragmentBytes(&flags, length: MemoryLayout<SIMD4<Float>>.stride, index: 3)
    enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    enc.endEncoding()
    command.commit()
    command.waitUntilCompleted()
    #expect(command.status == .completed)
    var bytes = [UInt8](repeating: 0, count: 4)
    bytes.withUnsafeMutableBytes { p in
      output.getBytes(
        p.baseAddress!, bytesPerRow: 4, from: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0)
    }
    return bytes
  }
  for t: Float in [0.25, 0.5, 0.75, 1] {
    let result = try draw(old: [255, 0, 0, 255], new: [0, 0, 255, 255], amount: t)
    #expect(result[3] == 255)
    #expect(abs(Int(result[0]) - Int((255 * (1 - t)).rounded())) <= 1)
    #expect(abs(Int(result[2]) - Int((255 * t).rounded())) <= 1)
    print("GPU-BLEND opaque t=\(t) BGRA=\(result)")
  }
  let edge = try draw(old: [0, 0, 128, 128], new: [0, 128, 0, 128], amount: 0.5)
  #expect(abs(Int(edge[3]) - 128) <= 1)
  #expect(abs(Int(edge[1]) - 64) <= 1)
  #expect(abs(Int(edge[2]) - 64) <= 1)
  print("GPU-BLEND premultiplied t=0.5 BGRA=\(edge)")
  let straight = try draw(
    old: [0, 0, 255, 128], new: [0, 255, 0, 128], amount: 0.5, straight: true)
  #expect(abs(Int(straight[3]) - 128) <= 1)
  #expect(abs(Int(straight[1]) - 64) <= 1)
  #expect(abs(Int(straight[2]) - 64) <= 1)
  print("GPU-BLEND straight-input t=0.5 BGRA=\(straight)")
}

@Test func pairTransitionCompositesTwoSinglesBeforeMixing() throws {
  let device = try #require(MTLCreateSystemDefaultDevice())
  let queue = try #require(device.makeCommandQueue())
  let library = try device.makeLibrary(source: StageShaders.source, options: nil)
  let pipeline = try StageShaders.make(
    device: device, library: library, fragment: "pair_transition")
  func texture(_ bytes: [UInt8]) throws -> MTLTexture {
    let d = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false)
    d.storageMode = .shared
    d.usage = [.shaderRead, .renderTarget]
    let t = try #require(device.makeTexture(descriptor: d))
    bytes.withUnsafeBytes { p in
      t.replace(
        region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: p.baseAddress!,
        bytesPerRow: 4)
    }
    return t
  }
  func draw(_ a: [UInt8], _ b: [UInt8], _ pair: [UInt8], _ value: Float) throws -> [UInt8] {
    let first = try texture(a)
    let second = try texture(b)
    let joined = try texture(pair)
    let out = try texture([0, 0, 0, 0])
    let command = try #require(queue.makeCommandBuffer())
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = out
    pass.colorAttachments[0].loadAction = .clear
    pass.colorAttachments[0].storeAction = .store
    pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
    let enc = try #require(command.makeRenderCommandEncoder(descriptor: pass))
    enc.setRenderPipelineState(pipeline)
    var rect = SIMD4<Float>(0, 0, 1, 1)
    var t = value
    var map = SIMD4<Float>(0, 0, 1, 1)
    var flags = SIMD4<Float>(0, 0, 0, 0)
    enc.setVertexBytes(&rect, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
    enc.setFragmentTexture(first, index: 0)
    enc.setFragmentTexture(second, index: 1)
    enc.setFragmentTexture(joined, index: 2)
    enc.setFragmentBytes(&t, length: MemoryLayout<Float>.stride, index: 0)
    for i in 1...3 {
      enc.setFragmentBytes(&map, length: MemoryLayout<SIMD4<Float>>.stride, index: i)
    }
    for i in 4...5 {
      enc.setFragmentBytes(&flags, length: MemoryLayout<SIMD4<Float>>.stride, index: i)
    }
    enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    enc.endEncoding()
    command.commit()
    command.waitUntilCompleted()
    #expect(command.status == .completed)
    var result = [UInt8](repeating: 0, count: 4)
    result.withUnsafeMutableBytes {
      out.getBytes(
        $0.baseAddress!, bytesPerRow: 4, from: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0)
    }
    return result
  }
  // Two opaque inputs on both sides must remain opaque at every crossfade point.
  for t: Float in [0, 0.25, 0.5, 0.75, 1] {
    let output = try draw([0, 0, 255, 255], [0, 0, 0, 0], [255, 0, 0, 255], t)
    #expect(output[3] == 255)
    #expect(abs(Int(output[0]) - Int((255 * t).rounded())) <= 1)
    #expect(abs(Int(output[2]) - Int((255 * (1 - t)).rounded())) <= 1)
  }
  // Two half-alpha single-cat edges are composited before interpolation.
  let output = try draw([0, 0, 128, 128], [0, 128, 0, 128], [0, 0, 0, 0], 0)
  #expect(abs(Int(output[3]) - 192) <= 1)
  #expect(abs(Int(output[1]) - 128) <= 1)
  #expect(abs(Int(output[2]) - 64) <= 1)
}
