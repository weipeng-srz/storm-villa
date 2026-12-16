import Foundation
import Metal
import simd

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

    // The ripple atlas is one periodic 9 m tile. Only tile cells that map
    // onto a visible water or paving receiver need fresh values; a ring can
    // reach a receiver from within `ringReach` metres, so the receiver
    // footprint is grown by that radius (plus a guard for bilinear/mip
    // footprints) before the visible ring seeds are selected. Every frame
    // still clears the full atlas and regenerates mips, so a surface that
    // leaves and returns is rebuilt from the current world time instead of
    // replaying stale rings.
    private static let tileN=64
    private static let tileWords=(tileN*tileN+63)/64
    private static let tileSpan=9.0
    private static let ringReach:Float=0.40
    private static let ringGuard:Float=0.15
    private static let receiverCellSize:Float=2

    private struct ReceiverCell {
        var lo,hi:Vec3
        var tiles:[UInt64]
    }
    private struct Frustum {
        let planes:[Vec4]
        init(_ m:Mat4) {
            let rows=m.transpose
            let x=rows.columns.0,y=rows.columns.1,z=rows.columns.2,w=rows.columns.3
            planes=[w,w+x,w-x,w+y,w-y,z]
        }
        @inline(__always) func sees(_ lo:Vec3,_ hi:Vec3)->Bool {
            let c=(lo+hi)*0.5,e=(hi-lo)*0.5
            for p in planes {
                let v=Vec3(p.x,p.y,p.z)
                if dot(c,v)+dot(e,simd_abs(v))+p.w<0 {return false}
            }
            return true
        }
    }

    private let receiverCells:[ReceiverCell]
    private let contactScratch, eaveScratch, tipScratch, seedScratch:[MTLBuffer]
    private var ringCounts=[Int](repeating:0,count:3)
    private var ringCover=[Float](repeating:1,count:3)
    private let statsEnabled:Bool
    private let ringCullEnabled:Bool
    private let rainCullEnabled:Bool
    private var lastStats:Float = -Float.infinity

    struct Statistics: Sendable {
        let traces, sheets, ringInstances, drawCalls: Int
        let culledContacts, culledTotal: Int
        var particles:Int { traces+sheets }
        // Submitted triangle strips, including the degenerate stitch ends.
        var triangles:Int { 2*(traces+ringInstances)+398*sheets }
        init(traces:Int=0,sheets:Int=0,ringInstances:Int=0,drawCalls:Int=0,
             culledContacts:Int=0,culledTotal:Int=0) {
            self.traces=traces;self.sheets=sheets
            self.ringInstances=ringInstances;self.drawCalls=drawCalls
            self.culledContacts=culledContacts;self.culledTotal=culledTotal
        }
    }

    // Use the same three offsets as the frame uniforms. Read only after
    // completion and before the renderer returns the slot to its producer.
    // Particle counts are the GPU-compacted instances before depth testing.
    func statistics(offset:Int) -> Statistics {
        let words=indirect.contents().advanced(by:offset).assumingMemoryBound(to:UInt32.self)
        return Statistics(traces:Int(words[1]),sheets:Int(words[5]),
                          ringInstances:Int(words[8]),drawCalls:Int(words[9]),
                          culledContacts:Int(words[10]),culledTotal:Int(words[11]))
    }

    // Pick actual tips once from the packed 48-byte MeshVertex stream.
    // Only the middle of the last cross-section of each broad blade can
    // shed its terminal bead. One outlet per 16 cm cell bounds local spray.
    static func leafTips(_ vertices:UnsafeRawPointer,_ config:Manifest)->[UInt32] {
        guard config.stride==48 else {return []}
        var occupied=Set<SIMD3<Int32>>(),result=[UInt32]()
        var start=0
        let nv=config.nv
        for group in config.groups {
            // Defense in depth for callers that reach leafTips without
            // AssetCatalog.validateScene: never index lo/hi or the vertex
            // stream outside a batch that the manifest can address.
            guard config.stride==48,nv>0,group.base>0,start>=0,start<nv,group.base<=nv-start else {break}
            defer {start+=group.base}
            guard group.family==4,group.rig==World.vegetation,
                  group.lo.count>=3,group.hi.count>=3,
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
        let env=ProcessInfo.processInfo.environment
        statsEnabled=env["CAPE_OCC_STATS"] == "1" || env["CAPE_RAIN_STATS"] == "1"
        ringCullEnabled=env["CAPE_NO_RING_CULL"] != "1"
        rainCullEnabled=env["CAPE_NO_RAIN_OCCLUSION"] != "1"
        receiverCells=Self.receivers(world)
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
        // rainEmit runs each volume thread for 1..4 strata (Rain.metal:667),
        // and each stratum can emit one streak trace. A contact emits an
        // incident line and up to five beads; a gutter emits a runnel and up
        // to three beads (six slots kept); each broad tip emits at most two
        // droplets. The shader clips at `limits.y`, so this bound keeps the
        // worst-case multi-layer volume and every contact/spray slot.
        let maxLayers=4
        let maxTraces=Self.volumes.max()!*maxLayers+6*contacts+6*outlets+2*tipCount+12*Self.kicks
        traces=try buffer(maxTraces*64,"Shutter intervals")
        sheets=try buffer((2*contacts+outlets+24)*64,"Impact sheets and jets")
        func scratch(_ bytes:Int,_ name:String)throws->[MTLBuffer] {
            var buffers=[MTLBuffer]()
            for _ in 0..<3 {
                let data=try checked(gpu.makeBuffer(length:max(bytes,1),options:.storageModeShared),name)
                data.label=name
                buffers.append(data)
            }
            return buffers
        }
        contactScratch=try scratch(contacts*28,"Visible impact sites")
        eaveScratch=try scratch(outlets*32,"Visible eave outlets")
        tipScratch=try scratch(max(tipCount,1)*4,"Visible blade outlets")
        seedScratch=try scratch(seeds*20,"Visible ripple seeds")
    }

    // Classify every water and paving triangle once. Receivers are grouped
    // into 2 m world cells; each cell stores the periodic atlas tile cells
    // within the ring reach of its receivers. A frame only has to test the
    // small set of cells against the view frustum, which is conservative:
    // hidden receivers still mark tiles, and a cell's whole AABB must be out
    // of view before its tiles are skipped.
    private static func receivers(_ world:World)->[ReceiverCell] {
        let config=world.config
        guard config.stride==48,config.nv>0,config.ni>0 else{return []}
        let verts=world.vertices.contents()
        let ix=world.indices.contents().assumingMemoryBound(to:UInt32.self)
        let nv=config.nv,ni=config.ni
        let N=tileN
        let cellSize=Double(receiverCellSize)
        let tileSize=tileSpan/Double(N)
        let reach=Double(ringReach+ringGuard)
        var cells=[ReceiverCell]()
        var slots=[Int:Int]()
        func tileRanges(_ lo:Double,_ hi:Double)->[Range<Int>] {
            if hi-lo>=tileSpan-1e-9 {return [0..<N]}
            var out=[Range<Int>]()
            let first=Int(floor(lo/tileSpan)),last=Int(floor(hi/tileSpan))
            if first>last {return out}
            for k in first...last {
                let base=Double(k)*tileSpan
                let a=max(lo,base),b=min(hi,base+tileSpan)
                if b<=a+1e-9 {continue}
                let from=max(0,min(N-1,Int(floor((a-base)/tileSize))))
                let to=max(0,min(N-1,Int(ceil((b-base)/tileSize))-1))
                if from<=to {out.append(from..<(to+1))}
            }
            return out
        }
        for g in config.groups where g.family==0 || g.family==8 {
            guard g.first>=0,g.count>=3,g.first<=ni-g.count,g.count%3==0 else{continue}
            for i in stride(from:g.first,to:g.first+g.count,by:3) {
                let a=Int(ix[i]),b=Int(ix[i+1]),c=Int(ix[i+2])
                guard a<nv,b<nv,c<nv else{continue}
                var lo=Vec3(repeating:Float.infinity),hi = -lo
                for v in [a,b,c] {
                    let p=verts.advanced(by:v*48).load(as:Vec4.self)
                    lo=simd_min(lo,Vec3(p.x,p.y,p.z));hi=simd_max(hi,Vec3(p.x,p.y,p.z))
                }
                let xr=tileRanges(Double(lo.x)-reach,Double(hi.x)+reach)
                let zr=tileRanges(Double(lo.z)-reach,Double(hi.z)+reach)
                if xr.isEmpty || zr.isEmpty {continue}
                let cx0=Int(floor(Double(lo.x)/cellSize)),cx1=Int(floor(Double(hi.x)/cellSize))
                let cz0=Int(floor(Double(lo.z)/cellSize)),cz1=Int(floor(Double(hi.z)/cellSize))
                for cx in cx0...cx1 {
                    for cz in cz0...cz1 {
                        let key=((cx+4096)<<16)|(cz+4096)
                        let slot:Int
                        if let existing=slots[key] {slot=existing}
                        else {
                            slot=cells.count;slots[key]=slot
                            cells.append(ReceiverCell(lo:lo,hi:hi,
                                                      tiles:[UInt64](repeating:0,count:tileWords)))
                        }
                        cells[slot].lo=simd_min(cells[slot].lo,lo)
                        cells[slot].hi=simd_max(cells[slot].hi,hi)
                        for zr0 in zr {
                            for xr0 in xr {
                                for y in zr0 {
                                    let row=y*N
                                    for x in xr0 {
                                        let bit=row+x
                                        cells[slot].tiles[bit>>6] |= UInt64(1) << UInt64(bit&63)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        return cells
    }

    // Tile cells needed by this frame's visible receivers, plus a fallback
    // when no receiver is in view. Coverage is reported for diagnostics.
    private func ringCoverage(_ frame:FrameData)->(tiles:[UInt64],coverage:Float,box:(Int,Int,Int,Int)?) {
        let N=Self.tileN,W=Self.tileWords
        var tiles=[UInt64](repeating:0,count:W)
        guard !receiverCells.isEmpty else{return (tiles,1,nil)}
        let frustum=Frustum(frame.viewProj)
        // A ring can reach `ringReach+ringGuard` beyond its receiver, so a
        // cell just outside the frustum may still paint rings into view.
        // Test the receiver AABB grown by that reach; a cell that is truly
        // off-screen only costs its few tile words, never a missing arc.
        let reach=Vec3(repeating:Float(Self.ringReach+Self.ringGuard))
        for cell in receiverCells where frustum.sees(cell.lo-reach,cell.hi+reach) {
            for i in 0..<W {tiles[i] |= cell.tiles[i]}
        }
        let marked=tiles.reduce(0){$0+$1.nonzeroBitCount}
        if marked==0 {return (tiles,1,nil)}
        var x0=N,y0=N,x1 = -1,y1 = -1
        for y in 0..<N {
            let row=y*N
            for x in 0..<N {
                let bit=row+x
                if tiles[bit>>6] & (UInt64(1) << UInt64(bit&63)) != 0 {
                    if x<x0 {x0=x}
                    if x>x1 {x1=x}
                    if y<y0 {y0=y}
                    if y>y1 {y1=y}
                }
            }
        }
        return (tiles,Float(marked)/Float(N*N),(x0,y0,x1,y1))
    }

    private func quality(_ frame:FrameData) -> Int {
        return min(3,max(0,Int(frame.lens.y)))
    }

    /// Nine metres, tiled in both directions. The baker includes neighbours
    /// outside the tile for packets that straddle a boundary.
    func rings(_ cmd:MTLCommandBuffer,frames:MTLBuffer,offset:Int,needsRings:Bool=true) throws -> MTLTexture {
        let slot=((offset/1024)%3+3)%3
        ringCounts[slot]=0;ringCover[slot]=0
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
        // Select only seeds whose periodic tile cell can touch a visible
        // receiver. A ring reaches at most 0.40 m from its seed (packet
        // radius, jet/return-wave travel and wander), so receiver tiles are
        // grown by that reach plus a bilinear/mip guard.
        let (tiles,coverage,box)=ringCullEnabled ? ringCoverage(frame)
            : ([UInt64](repeating:0,count:Self.tileWords),1,nil)
        var seedBuffer=world.rainSeeds
        var instances=seeds
        var scissor:MTLScissorRect?
        if coverage<1,let b=box {
            let src=world.rainSeeds.contents().assumingMemoryBound(to:Float.self)
            let dst=seedScratch[slot].contents().assumingMemoryBound(to:Float.self)
            let N=Self.tileN
            var kept=0
            for i in 0..<seeds {
                let u=src[i*5],v=src[i*5+1]
                let bx=((Int(floor(u*Float(N)))%N)+N)%N
                let by=((Int(floor(v*Float(N)))%N)+N)%N
                let bit=by*N+bx
                if tiles[bit>>6] & (UInt64(1) << UInt64(bit&63)) != 0 {
                    dst[kept*5]=u;dst[kept*5+1]=v
                    dst[kept*5+2]=src[i*5+2];dst[kept*5+3]=src[i*5+3];dst[kept*5+4]=src[i*5+4]
                    kept+=1
                }
            }
            if kept>0 && kept<seeds {
                instances=kept;seedBuffer=seedScratch[slot]
                if coverage<0.995 {
                    let x0=max(0,b.0*width/N),x1=min(width,(b.2+1)*width/N)
                    let y0=max(0,b.1*width/N),y1=min(width,(b.3+1)*width/N)
                    if x1>x0 && y1>y0 {
                        scissor=MTLScissorRect(x:x0,y:y0,width:x1-x0,height:y1-y0)
                    }
                }
            }else if kept==0 {
                // Safety: never blank a frame that still needs the atlas.
                instances=seeds
            }
        }
        ringCounts[slot]=instances;ringCover[slot]=coverage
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
        r.setVertexBuffer(seedBuffer,offset:0,index:1)
        r.setFragmentBuffer(frames,offset:offset,index:0)
        if let scissor {r.setScissorRect(scissor)}
        r.drawPrimitives(type:.triangleStrip,vertexStart:0,vertexCount:4,instanceCount:instances)
        r.endEncoding()
        let mip=try checked(cmd.makeBlitCommandEncoder(),"Rain filtering")
        mip.label="Filter capillary wave field"
        mip.generateMipmaps(for:texture)
        mip.endEncoding()
        return texture
    }

    // Remove contacts whose complete visible footprint is hidden behind a
    // single static opaque panel. The box includes the incident streak (up
    // to ~3.4 m above the impact point, with wind drift), the splash sheets
    // and the spray beads, so a half streak or splash at a wall or glass
    // edge is retained. Glass panes and doors are not part of ForestPanels,
    // and `deadline` keeps the CPU cost bounded; leftovers are kept.
    private func filterContacts(_ sites:MTLBuffer,_ count:Int,_ slot:Int,
                                _ eye:Vec3,_ deadline:UInt64)->(MTLBuffer,Int) {
        guard count>0 else{return (sites,0)}
        let src=sites.contents(),dst=contactScratch[slot].contents()
        var kept=0
        for i in 0..<count {
            if DispatchTime.now().uptimeNanoseconds>=deadline {
                let rest=count-i
                dst.advanced(by:kept*28).copyMemory(from:src.advanced(by:i*28),byteCount:rest*28)
                kept+=rest
                break
            }
            let p=src.advanced(by:i*28)
            let x=p.load(as:Float.self),y=p.load(fromByteOffset:4,as:Float.self),z=p.load(fromByteOffset:8,as:Float.self)
            // Pool drops ride the basin height (+-0.79 m) and their incoming
            // line starts above it; the strongest valid wind also drifts a
            // line up to ~1.8 m sideways. Keep the whole swept box.
            let pool=p.load(fromByteOffset:24,as:Float.self)>0.5
            let center=Vec3(x,y+(pool ? 1.6:1.75),z)-eye
            let extent=Vec3(1.9,pool ? 2.6:1.75,1.9)
            if !world.forest.cameraBlocked(center,extent) {
                dst.advanced(by:kept*28).copyMemory(from:p,byteCount:28)
                kept+=1
            }
        }
        return kept==count ? (sites,count):(contactScratch[slot],kept)
    }

    private func filterEaves(_ slot:Int,_ eye:Vec3,_ deadline:UInt64)->(MTLBuffer,Int) {
        guard outlets>0 else{return (world.eaves,0)}
        let src=world.eaves.contents(),dst=eaveScratch[slot].contents()
        var kept=0
        for i in 0..<outlets {
            if DispatchTime.now().uptimeNanoseconds>=deadline {
                let rest=outlets-i
                dst.advanced(by:kept*32).copyMemory(from:src.advanced(by:i*32),byteCount:rest*32)
                kept+=rest
                break
            }
            let p=src.advanced(by:i*32)
            let x=p.load(as:Float.self),y=p.load(fromByteOffset:4,as:Float.self)
            let z=p.load(fromByteOffset:8,as:Float.self),level=p.load(fromByteOffset:16,as:Float.self)
            let top=max(y,level)+0.3,bottom=min(y,level)-0.3
            let center=Vec3(x,(top+bottom)*0.5,z)-eye
            let extent=Vec3(1.5,(top-bottom)*0.5,1.5)
            if !world.forest.cameraBlocked(center,extent) {
                dst.advanced(by:kept*32).copyMemory(from:p,byteCount:32)
                kept+=1
            }
        }
        return kept==outlets ? (world.eaves,outlets):(eaveScratch[slot],kept)
    }

    private func filterTips(_ slot:Int,_ eye:Vec3,_ deadline:UInt64)->(MTLBuffer,Int) {
        guard tipCount>0 else{return (tips,0)}
        let src=tips.contents().assumingMemoryBound(to:UInt32.self)
        let dst=tipScratch[slot].contents().assumingMemoryBound(to:UInt32.self)
        let verts=world.vertices.contents()
        var kept=0
        for i in 0..<tipCount {
            if DispatchTime.now().uptimeNanoseconds>=deadline {
                let rest=tipCount-i
                UnsafeMutableRawPointer(dst.advanced(by:kept)).copyMemory(
                    from: UnsafeRawPointer(src.advanced(by:i)),byteCount:rest*4)
                kept+=rest
                break
            }
            let index=Int(src[i])
            let v=verts.advanced(by:index*48)
            let family=v.load(fromByteOffset:12,as:UInt16.self)
            let x=v.load(as:Float.self),y=v.load(fromByteOffset:4,as:Float.self),z=v.load(fromByteOffset:8,as:Float.self)
            let b=abs(Float(v.load(fromByteOffset:42,as:Float16.self)))
            let tip=abs(Float(v.load(fromByteOffset:44,as:Float16.self)))
            // Same all-weather envelope as Forest/ForestStill, plus the
            // wind travel (up to ~2.0*tip) and the full gravity fall of the
            // released droplets. Rain.metal now keeps a leaf drop until it
            // passes rainFloor, so the tallest palm drops can fall ~9.9 m and
            // drift ~2.1 m; the box must span that column or a panel would
            // wrongly cull a drop that is still visible below it.
            let xz=1.89*b+0.39*tip+2.4
            let top=y+0.35*b+0.5*tip+0.1
            let bottom=min(0.0,y-0.35*b-0.5*tip-0.2)
            let center=Vec3(x,(top+bottom)*0.5,z)-eye
            let extent=Vec3(xz,(top-bottom)*0.5,xz)
            if family != 4 || !world.forest.cameraBlocked(center,extent) {
                dst[kept]=src[i]
                kept+=1
            }
        }
        return kept==tipCount ? (tips,tipCount):(tipScratch[slot],kept)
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
                // Wake records use the independent wake clock, which keeps
                // advancing while the visual world clock is paused.
                let age=frame.optics.x-wakes[$0].z
                return wakes[$0].w>0 && age>0 && age<=0.63
            }) else {return}
        }
        let ringsDrawn=raining && needsRings
        let slot=((offset/1024)%3+3)%3
        let sites=contactsInView ?? world.splashes
        let visible=contactCount ?? (contactsInView == nil ? contacts:sites.length/28)
        guard visible>=0,visible<=contacts,visible<=sites.length/28 else {
            throw Failure("Invalid rain contact subset")
        }
        let eye=Vec3(frame.eye.x,frame.eye.y,frame.eye.z)
        var siteRows=sites,contactRows=visible
        var eaveRows=world.eaves,eaveCount=outlets
        var tipRows=tips,tipDrawn=tipCount
        if raining && rainCullEnabled {
            let deadline=DispatchTime.now().uptimeNanoseconds+1_500_000
            (siteRows,contactRows)=filterContacts(sites,visible,slot,eye,deadline)
            (eaveRows,eaveCount)=filterEaves(slot,eye,deadline)
            (tipRows,tipDrawn)=filterTips(slot,eye,deadline)
        }
        let culledContacts=raining ? visible-contactRows:0
        let culledTotal=culledContacts+(raining ? (outlets-eaveCount)+(tipCount-tipDrawn):0)
        let rings=ringsDrawn ? ringCounts[slot]:0
        args[2]=SIMD4(UInt32(rings),ringsDrawn ? 3:2,UInt32(culledContacts),UInt32(culledTotal))
        let e=try checked(cmd.makeComputeCommandEncoder(),"Rain simulation")
        e.label="Wind, ballistic contacts and spray culling"
        e.setComputePipelineState(emit)
        e.setBuffer(frames,offset:offset,index:0)
        e.setBuffer(siteRows,offset:0,index:1)
        e.setBuffer(eaveRows,offset:0,index:2)
        e.setBuffer(world.lights,offset:0,index:3)
        e.setBuffer(world.lightGrid,offset:0,index:4)
        e.setBuffer(indirect,offset:offset,index:5)
        e.setBuffer(traces,offset:0,index:6)
        e.setBuffer(sheets,offset:0,index:7)
        var ranges=SIMD4<UInt32>(raining ? UInt32(Self.volumes[quality(frame)]):0,
                                 raining ? UInt32(contactRows):0,raining ? UInt32(eaveCount):0,UInt32(Self.kicks))
        e.setBytes(&ranges,length:16,index:8)
        e.setBuffer(tipRows,offset:0,index:9)
        e.setBuffer(world.vertices,offset:0,index:10)
        // Compaction never shrinks the trace budget or renumbers a seed.
        var limits=SIMD2<UInt32>(raining ? UInt32(tipDrawn):0,UInt32(traces.length/64))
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
        if statsEnabled {
            let t=frame.eye.w
            if t-lastStats>=1.0 || lastStats == -Float.infinity {
                lastStats=t
                let line=String(format:"[rain] t=%.2f rings=%d/%d cover=%.3f contacts=%d/%d eaves=%d/%d tips=%d/%d culled=%d\n",
                                t,rings,seeds,ringCover[slot],contactRows,visible,eaveCount,outlets,
                                tipDrawn,tipCount,culledTotal)
                FileHandle.standardError.write(Data(line.utf8))
            }
        }
    }
}
