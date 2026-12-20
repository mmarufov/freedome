import MetalKit
import Foundation

struct Frame {
    var resolution = V.zero
    var width: Float = 1600
    var time: Float = 0
    var lean = V.zero
    var night: Float = 0
    var eclipse: Float = 0
    var flash: Float = 0
    var energy: Float = 0
}

struct StudioError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

final class Renderer {
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let sky, brush, water, blur, finish: MTLRenderPipelineState
    private let grain: MTLTexture
    private var backdrop, scene, horizontal, vertical: MTLTexture!
    private var land: MTLBuffer?
    private var landWidth: Float = 0
    private var landCount = 0
    private var rings = [MTLBuffer?](repeating:nil, count:3)
    private let slots = DispatchSemaphore(value:3)
    private var slot = 0

    init(device: MTLDevice, shaderURL: URL) throws {
        self.device = device
        guard let queue = device.makeCommandQueue() else { throw StudioError("Cannot create the Metal command queue.") }
        self.queue = queue
        let code = try String(contentsOf:shaderURL, encoding:.utf8)
        let library = try device.makeLibrary(source:code, options:nil)
        func pipeline(_ name: String, blending: Bool = false, final: Bool = false) throws -> MTLRenderPipelineState {
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = library.makeFunction(name:blending ? "brush":"plane")
            desc.fragmentFunction = library.makeFunction(name:name)
            let c = desc.colorAttachments[0]!
            c.pixelFormat = final ? .bgra8Unorm : .rgba16Float
            c.isBlendingEnabled = blending
            c.sourceRGBBlendFactor = .sourceAlpha
            c.destinationRGBBlendFactor = .oneMinusSourceAlpha
            c.sourceAlphaBlendFactor = .one
            c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return try device.makeRenderPipelineState(descriptor:desc)
        }
        sky = try pipeline("firmament")
        brush = try pipeline("pigment",blending:true)
        water = try pipeline("lake")
        blur = try pipeline("diffusion")
        finish = try pipeline("printwork",final:true)
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.r8Unorm,width:256,height:256,mipmapped:false)
        desc.storageMode = .shared
        desc.usage = .shaderRead
        guard let grain = device.makeTexture(descriptor:desc) else { throw StudioError("Cannot allocate grain texture.") }
        self.grain = grain
        var seed: UInt32 = 271828
        let noise = (0..<65536).map { _ -> UInt8 in
            seed = seed &* 1664525 &+ 1013904223
            return UInt8(seed >> 24)
        }
        noise.withUnsafeBytes { grain.replace(region:MTLRegionMake2D(0,0,256,256),mipmapLevel:0,withBytes:$0.baseAddress!,bytesPerRow:256) }
    }
    func target(_ w: Int, _ h: Int) throws -> MTLTexture {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:w,height:h,mipmapped:false)
        desc.storageMode = .shared
        desc.usage = [.renderTarget,.shaderRead]
        guard let tex = device.makeTexture(descriptor:desc) else { throw StudioError("Cannot allocate print target.") }
        return tex
    }

    // Every frame on the same command queue. Dynamic vertices are triple-buffered.
    @discardableResult
    func draw(_ frame: Frame, mesh: Mesh, to output: MTLTexture, present drawable: CAMetalDrawable? = nil) throws -> MTLCommandBuffer {
        let w = output.width, h = output.height
        var uniforms = frame
        uniforms.resolution = V(Float(w), Float(h))
        if backdrop?.width != w || backdrop?.height != h {
            func target(_ scale: Int) throws -> MTLTexture {
                let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba16Float,width:max(1,w/scale),height:max(1,h/scale),mipmapped:false)
                d.storageMode = .private
                d.usage = [.renderTarget,.shaderRead]
                guard let t = device.makeTexture(descriptor:d) else { throw StudioError("Metal could not allocate the scene.") }
                return t
            }
            (backdrop,scene,horizontal,vertical) = try (target(1),target(1),target(4),target(4))
        }
        let stride = MemoryLayout<Vertex>.stride
        if abs(landWidth-frame.width) > 0.05 || land == nil {
            let picture = makeLand(width:frame.width)
            landCount = picture.vertices.count
            land = picture.vertices.withUnsafeBytes { ptr in
                guard let base = ptr.baseAddress, ptr.count > 0 else { return nil }
                return device.makeBuffer(bytes:base,length:ptr.count,options:.storageModeShared)
            }
            guard land != nil else { throw StudioError("Cannot allocate the shore.") }
            landWidth = frame.width
        }
        guard let command = queue.makeCommandBuffer() else { throw StudioError("Cannot begin drawing.") }
        slots.wait()
        var submitted = false
        defer { if !submitted { slots.signal() } }
        slot = (slot+1)%rings.count
        let bytes = mesh.vertices.count*stride
        if (rings[slot]?.length ?? 0) < bytes {
            rings[slot] = device.makeBuffer(length:bytes + 65536,options:.storageModeShared)
        }
        if bytes > 0 {
            guard let buf = rings[slot] else { throw StudioError("Out of mesh memory.") }
            mesh.vertices.withUnsafeBytes { ptr in buf.contents().copyMemory(from:ptr.baseAddress!,byteCount:bytes) }
        }

        func pass(_ target: MTLTexture,_ pipeline: MTLRenderPipelineState,_ textures: [MTLTexture],
                  _ geometry: MTLBuffer? = nil,_ count: Int = 0, terrain: UInt32 = 0, direction: V = .zero) throws {
            let d = MTLRenderPassDescriptor()
            d.colorAttachments[0].texture = target
            d.colorAttachments[0].loadAction = .dontCare
            d.colorAttachments[0].storeAction = .store
            guard let e = command.makeRenderCommandEncoder(descriptor:d) else { throw StudioError("Invalid render pass.") }
            e.setRenderPipelineState(pipeline)
            e.setFragmentBytes(&uniforms,length:MemoryLayout<Frame>.stride,index:0)
            for (i,t) in textures.enumerated() { e.setFragmentTexture(t,index:i) }
            var axis = direction
            e.setFragmentBytes(&axis,length:8,index:1)
            e.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3)
            if let geometry, count > 0 {
                var isLand = terrain
                e.setRenderPipelineState(brush)
                e.setVertexBuffer(geometry,offset:0,index:0)
                e.setVertexBytes(&uniforms,length:MemoryLayout<Frame>.stride,index:1)
                e.setVertexBytes(&isLand,length:4,index:2)
                e.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:count)
            }
            e.endEncoding()
        }
        try pass(backdrop,sky,[grain],land,landCount,terrain:1)
        try pass(scene,water,[backdrop,grain],rings[slot],mesh.vertices.count)
        try pass(horizontal,blur,[scene],direction:V(4/Float(w),0))
        try pass(vertical,blur,[horizontal],direction:V(0,4/Float(h)))
        try pass(output,finish,[scene,vertical])
        command.addCompletedHandler { [slots] _ in slots.signal() }
        if let drawable { command.present(drawable) }
        command.commit()
        submitted = true
        return command
    }

    static func write(_ texture: MTLTexture, to file: URL) throws {
        let w = texture.width, h = texture.height
        var data = Data(count:w*h*4)
        data.withUnsafeMutableBytes { bytes in
            texture.getBytes(bytes.baseAddress!,bytesPerRow:w*4,from:MTLRegionMake2D(0,0,w,h),mipmapLevel:0)
        }
        let info = CGBitmapInfo.byteOrder32Little.union(CGBitmapInfo(rawValue:CGImageAlphaInfo.premultipliedFirst.rawValue))
        guard let provider = CGDataProvider(data:data as CFData),
              let cg = CGImage(width:w,height:h,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:w*4,
                               space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:info,provider:provider,
                               decode:nil,shouldInterpolate:true,intent:.defaultIntent),
              let png = NSBitmapImageRep(cgImage:cg).representation(using:.png,properties:[:]) else {
            throw StudioError("Cannot encode print.")
        }
        try png.write(to:file,options:.atomic)
    }
}
