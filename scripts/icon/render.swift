// Path-traces a Metal shader's scene into a file of w × w RGBA floats (linear light, premultiplied alpha).
//   render <shader.metal> <out.raw> <w> <frames>      each frame adds four samples to every pixel
import Foundation
import Metal

struct Uniforms { var width, height, frame: UInt32 }

let arguments = CommandLine.arguments
let width = Int(arguments[3])!, frames = Int(arguments[4])!
let device = MTLCreateSystemDefaultDevice()!, queue = device.makeCommandQueue()!
let library = try device.makeLibrary(source: String(contentsOfFile: arguments[1], encoding: .utf8), options: nil)
let pipeline = try device.makeComputePipelineState(function: library.makeFunction(name: "render")!)
let bytes = width * width * 16
let sum = device.makeBuffer(length: bytes, options: .storageModeShared)!
for frame in 0..<frames {
    var uniforms = Uniforms(width: UInt32(width), height: UInt32(width), frame: UInt32(frame))
    let commands = queue.makeCommandBuffer()!, encoder = commands.makeComputeCommandEncoder()!
    encoder.setComputePipelineState(pipeline)
    encoder.setBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
    encoder.setBuffer(sum, offset: 0, index: 1)
    encoder.dispatchThreads(
        MTLSize(width: width, height: width, depth: 1),
        threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
    encoder.endEncoding()
    commands.commit()
    commands.waitUntilCompleted()
    if let error = commands.error { fatalError("\(error)") }
}
let pixels = sum.contents().assumingMemoryBound(to: Float.self)
for index in 0..<(width * width * 4) { pixels[index] /= Float(frames) }
try Data(bytes: sum.contents(), count: bytes).write(to: URL(fileURLWithPath: arguments[2]))
