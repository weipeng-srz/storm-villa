import Foundation
import Metal

/// All simulation time, wind displacement and illumination come from the
/// render frame. The only persistent GPU state is reusable scratch space.
final class Rain {
    private let world: World
    private let ringsPSO, tracesPSO, sheetsPSO: MTLRenderPipelineState
    private let emit: MTLComputePipelineState
    private let z: MTLDepthStencilState
    private let indirect, traces, sheets, tips: MTLBuffer
    private let seeds, contacts, outlets, tipCount: Int
    private let dryField: MTLTexture
    private var atlas: MTLTexture?

    private static let volumes = [34_816, 55_296, 81_920, 110_592]
    private static let widths = [896, 1280, 1792, 2560]
    private static let kicks = 96

    struct Statistics: Sendable {
        let traces, sheets, ringInstances, drawCalls: Int
        var particles:Int { traces+sheets }
        // Submitted triangle strips, including the degenerate stitch ends.
        var triangles:Int { 2*(traces+ringInstances)+398*sheets }
        init(traces:Int=0,sheets:Int=0,ringInstances:Int=0,drawCalls:Int=0) {
            self.traces=traces;self.sheets=sheets
            self.ringInstances=ringInstances;self.drawCalls=drawCalls
        }
    }

    // Use the same three offsets as the frame uniforms. Read only after
    // completion and before the renderer returns the slot to its producer.
    // Particle counts are the GPU-compacted instances before depth testing.
    func statistics(offset:Int) -> Statistics {
        let words=indirect.contents().advanced(by:offset).assumingMemoryBound(to:UInt32.self)
        return Statistics(traces:Int(words[1]),sheets:Int(words[5]),
                          ringInstances:Int(words[8]),drawCalls:Int(words[9]))
    }

    // Pick actual tips once from the packed 48-byte MeshVertex stream.
    // Only the middle of the last cross-section of each broad blade can
    // shed its terminal bead. One outlet per 16 cm cell bounds local spray.
    static func leafTips(_ vertices:UnsafeRawPointer,_ config:Manifest)->[UInt32] {
        guard config.stride==48 else {return []}
        var occupied=Set<SIMD3<Int32>>(),result=[UInt32]()
        var start=0
        for group in config.groups {
            defer {start+=group.base}
            guard group.family==4,group.rig==World.vegetation,
                  group.hi[0] > -1.5,group.lo[0]<15.7,group.hi[1]>0.3,
                  group.hi[2] > -10.1,group.lo[2]<26 else {continue}
            for i in start..<(start+group.base) {
                let v=vertices.advanced(by:i*48)
                // The exporter rounds UVs to unsigned 16-bit grid points.
                let uv=v.load(fromByteOffset:24,as:SIMD2<Float>.self)
                guard uv.y>0.9999,abs(uv.x-0.5)<0.0001,
                      v.load(fromByteOffset:14,as:UInt16.self)>=72,
                      v.load(fromByteOffset:32,as:UInt8.self)<=5,
                      v.load(fromByteOffset:39,as:UInt8.self)<=1,
                      v.load(fromByteOffset:18,as:Float16.self)>0.05,
                      v.load(fromByteOffset:22,as:Float16.self)>0.18 else {continue}
                let x=v.load(as:Float.self),y=v.load(fromByteOffset:4,as:Float.self)
                let z=v.load(fromByteOffset:8,as:Float.self)
                guard x > -1.5,x<15.5,y>0.3,y<8.5,z > -10.06,z<26 else {continue}
                let cell=SIMD3<Int32>(Int32(floor(x*6.25)),Int32(floor(y*6.25)),Int32(floor(z*6.25)))
                if occupied.insert(cell).inserted {result.append(UInt32(i))}
            }
        }
        return result
    }

    init(world: World, library: MTLLibrary) throws {
        self.world=world
        let gpu=world.device
        // Binding the same zero texel on dry frames avoids clearing and
        // downsampling the full slope atlas while keeping wakes independent.
        let neutral=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba16Float,width:1,height:1,mipmapped:false)
        neutral.usage = .shaderRead
        neutral.storageMode = .shared
        dryField=try checked(gpu.makeTexture(descriptor:neutral),"Dry wave field")
        var zero=UInt64(0)
        dryField.replace(region:MTLRegionMake2D(0,0,1,1),mipmapLevel:0,withBytes:&zero,bytesPerRow:8)
        func function(_ name: String) throws -> MTLFunction {
            try checked(library.makeFunction(name:name),name)
        }
        func pipeline(_ name:String, additive:Bool=false) throws -> MTLRenderPipelineState {
            let p=MTLRenderPipelineDescriptor()
            p.label=name
            p.vertexFunction=try function(name+"Vertex")
            p.fragmentFunction=try function(name+"Fragment")
            let target=p.colorAttachments[0]!
            target.pixelFormat = .rgba16Float
            target.isBlendingEnabled=true
            target.sourceRGBBlendFactor = .one
            target.sourceAlphaBlendFactor = .one
            target.destinationRGBBlendFactor=additive ? .one:.oneMinusSourceAlpha
            target.destinationAlphaBlendFactor=additive ? .one:.oneMinusSourceAlpha
            if !additive {
                p.depthAttachmentPixelFormat = .depth32Float
                // Lighting starts alpha at 1. Multiply by each fragment's
                // transmittance so temporal integration can spot moving rain.
                target.sourceAlphaBlendFactor = .zero
            }
            return try gpu.makeRenderPipelineState(descriptor:p)
        }
        ringsPSO=try pipeline("rainRing",additive:true)
        tracesPSO=try pipeline("rainTrace")
        sheetsPSO=try pipeline("rainSheet")
        emit=try gpu.makeComputePipelineState(function:function("rainEmit"))
        let depth=MTLDepthStencilDescriptor()
        depth.depthCompareFunction = .greaterEqual
        depth.isDepthWriteEnabled=false
        z=try checked(gpu.makeDepthStencilState(descriptor:depth),"Precipitation depth test")

        func elements(_ data:MTLBuffer,_ floats:Int) throws -> Int {
            let bytes=floats*MemoryLayout<Float>.stride
            guard data.length>0, data.length%bytes==0 else {
                throw Failure("Unexpected particle layout in "+(data.label ?? "scene"))
            }
            return data.length/bytes
        }
        seeds=try elements(world.rainSeeds,5)
        contacts=try elements(world.splashes,7)
        outlets=try elements(world.eaves,8)
        var leaves=Self.leafTips(world.vertices.contents(),world.config)
        tipCount=leaves.count
        if leaves.isEmpty {leaves.append(0)}
        tips=try checked(gpu.makeBuffer(bytes:leaves,length:4*leaves.count,options:.storageModeShared),"Blade outlets")
        func buffer(_ bytes:Int,_ name:String) throws -> MTLBuffer {
            let data=try checked(gpu.makeBuffer(length:bytes,options:.storageModePrivate),name)
            data.label=name
            return data
        }
        indirect=try checked(gpu.makeBuffer(length:3*1024,options:.storageModeShared),"Rain draw counts")
        // A contact can emit an incident line and five beads. A gutter
        // adds a thread and a drip, each broad tip at most two droplets.
        let maxTraces=Self.volumes.max()!+6*contacts+6*outlets+2*tipCount+12*Self.kicks
        traces=try buffer(maxTraces*64,"Shutter intervals")
        sheets=try buffer((2*contacts+outlets+24)*64,"Impact sheets and jets")
    }

    private func quality(_ frame:FrameData) -> Int {
        return min(3,max(0,Int(frame.lens.y)))
    }

    /// Nine metres, tiled in both directions. The baker includes neighbours
    /// outside the tile for packets that straddle a boundary.
    func rings(_ cmd:MTLCommandBuffer,frames:MTLBuffer,offset:Int,needsRings:Bool=true) throws -> MTLTexture {
        let frame=frames.contents().advanced(by:offset).load(as:FrameData.self)
        guard needsRings,frame.climate.x>0.0001 else {return dryField}
        let width=Self.widths[quality(frame)]
        if atlas?.width != width {
            let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba16Float,
                                                         width:width,height:width,mipmapped:true)
            d.usage=[.shaderRead,.renderTarget]
            d.storageMode = .private
            atlas=try checked(world.device.makeTexture(descriptor:d),"Rain slope atlas")
            atlas?.label="Rain: signed slopes and variance"
        }
        let texture=try checked(atlas,"Rain slope target")
        let pass=MTLRenderPassDescriptor()
        let color=pass.colorAttachments[0]!
        color.texture=texture
        color.loadAction = .clear
        color.storeAction = .store
        color.clearColor=MTLClearColor(red:0,green:0,blue:0,alpha:0)
        let r=try checked(cmd.makeRenderCommandEncoder(descriptor:pass),"Rain wave encoder")
        r.label="Impact cavities, rings and return waves"
        r.setRenderPipelineState(ringsPSO)
        r.setVertexBuffer(frames,offset:offset,index:0)
        r.setVertexBuffer(world.rainSeeds,offset:0,index:1)
        r.setFragmentBuffer(frames,offset:offset,index:0)
        r.drawPrimitives(type:.triangleStrip,vertexStart:0,vertexCount:4,instanceCount:seeds)
        r.endEncoding()
        let mip=try checked(cmd.makeBlitCommandEncoder(),"Rain filtering")
        mip.label="Filter capillary wave field"
        mip.generateMipmaps(for:texture)
        mip.endEncoding()
        return texture
    }

    func draw(_ cmd:MTLCommandBuffer,frames:MTLBuffer,offset:Int,depth:MTLTexture,hdr:MTLTexture,
              needsRings:Bool=true,contactsInView:MTLBuffer?=nil,contactCount:Int?=nil) throws {
        let base=frames.contents().advanced(by:offset)
        let frame=base.load(as:FrameData.self)
        let raining=frame.climate.x>0.0001
        let args=indirect.contents().advanced(by:offset).assumingMemoryBound(to:SIMD4<UInt32>.self)
        // Two MTLDrawPrimitivesIndirectArguments followed by CPU submission
        // metadata. A dry, undisturbed frame must never reuse old counts.
        args[0]=SIMD4(4,0,0,0)
        args[1]=SIMD4(400,0,0,0)
        args[2] = .zero
        if !raining {
            let wakes=base.advanced(by:MemoryLayout<FrameData>.stride).assumingMemoryBound(to:Vec4.self)
            guard (0..<12).contains(where: {
                let age=frame.eye.w-wakes[$0].z
                return wakes[$0].w>0 && age>0 && age<=0.63
            }) else {return}
        }
        let ringsDrawn=raining && needsRings
        args[2]=SIMD4(ringsDrawn ? UInt32(seeds):0,ringsDrawn ? 3:2,0,0)
        let sites=contactsInView ?? world.splashes
        let visible=contactCount ?? (contactsInView == nil ? contacts:sites.length/28)
        guard visible>=0,visible<=contacts,visible<=sites.length/28 else {
            throw Failure("Invalid rain contact subset")
        }
        let e=try checked(cmd.makeComputeCommandEncoder(),"Rain simulation")
        e.label="Wind, ballistic contacts and spray culling"
        e.setComputePipelineState(emit)
        e.setBuffer(frames,offset:offset,index:0)
        e.setBuffer(sites,offset:0,index:1)
        e.setBuffer(world.eaves,offset:0,index:2)
        e.setBuffer(world.lights,offset:0,index:3)
        e.setBuffer(world.lightGrid,offset:0,index:4)
        e.setBuffer(indirect,offset:offset,index:5)
        e.setBuffer(traces,offset:0,index:6)
        e.setBuffer(sheets,offset:0,index:7)
        var ranges=SIMD4<UInt32>(raining ? UInt32(Self.volumes[quality(frame)]):0,
                                 raining ? UInt32(visible):0,raining ? UInt32(outlets):0,UInt32(Self.kicks))
        e.setBytes(&ranges,length:16,index:8)
        e.setBuffer(tips,offset:0,index:9)
        e.setBuffer(world.vertices,offset:0,index:10)
        // Compaction never shrinks the trace budget or renumbers a seed.
        var limits=SIMD2<UInt32>(raining ? UInt32(tipCount):0,UInt32(traces.length/64))
        e.setBytes(&limits,length:8,index:11)
        let count=Int(ranges.x+ranges.y+ranges.z+limits.x)+12*Self.kicks
        e.dispatchThreads(MTLSize(width:count,height:1,depth:1),
                          threadsPerThreadgroup:MTLSize(width:emit.threadExecutionWidth*2,height:1,depth:1))
        e.endEncoding()

        let pass=MTLRenderPassDescriptor()
        let color=pass.colorAttachments[0]!
        color.texture=hdr
        color.loadAction = .load
        color.storeAction = .store
        pass.depthAttachment.texture=depth
        pass.depthAttachment.loadAction = .load
        pass.depthAttachment.storeAction = .store
        let r=try checked(cmd.makeRenderCommandEncoder(descriptor:pass),"Rain exposure")
        r.label="Backlit rain and crown spray"
        r.setDepthStencilState(z)
        r.setCullMode(.none)
        r.setVertexBuffer(frames,offset:offset,index:0)
        r.setRenderPipelineState(sheetsPSO)
        r.setVertexBuffer(sheets,offset:0,index:1)
        r.drawPrimitives(type:.triangleStrip,indirectBuffer:indirect,indirectBufferOffset:offset+16)
        r.setRenderPipelineState(tracesPSO)
        r.setVertexBuffer(traces,offset:0,index:1)
        r.drawPrimitives(type:.triangleStrip,indirectBuffer:indirect,indirectBufferOffset:offset)
        r.endEncoding()
    }
}
