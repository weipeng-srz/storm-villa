import Foundation
import MetalKit
import QuartzCore
import simd

// One frame of interactive timing, delivered through `Renderer.onFrame`.
// `submitted` is sent on the main thread before commit; `completed` comes from
// Metal's completion handler and `presented` from the drawable's presentation
// handler, so observers must be thread-safe and must not retain the drawable.
struct FrameEvent {
    enum Phase { case submitted, completed, presented }
    let phase: Phase
    let token: Int
    var submitTime: Double = 0
    var pendingWaitMs: Double = 0
    var encodeMs: Double = 0
    var gpuStart: Double = 0
    var gpuEnd: Double = 0
    var presentedTime: Double = 0
    var deliveredTime: Double = 0
    var failed: Bool = false
}

enum RenderFormat {
    static let wide:MTLPixelFormat = .rgba16Float
    static let flat:MTLPixelFormat = .rgba8Unorm
    static let z:MTLPixelFormat = .depth32Float
    static let screen:MTLPixelFormat = .bgra8Unorm
}
func texture(_ device:MTLDevice,_ w:Int,_ h:Int,_ pixel:MTLPixelFormat,_ name:String,
             usage:MTLTextureUsage=[.renderTarget,.shaderRead],shared:Bool=false) throws -> MTLTexture {
    let desc=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:pixel,width:w,height:h,mipmapped:false)
    desc.storageMode=shared ? .shared:.private;desc.usage=usage
    let img=try checked(device.makeTexture(descriptor:desc),name)
    img.label=name
    return img
}
final class Targets {
    let width,height:Int
    var estimatedBytes:Int {width*height*88}
    let depth:MTLTexture
    let opaque,glass:[MTLTexture]
    let hdr,exposed,halation,diffuse:MTLTexture
    let history:[MTLTexture]
    init(_ gpu:MTLDevice,_ w:Int,_ h:Int) throws{
        width=w;height=h
        depth=try texture(gpu,w,h,.depth32Float,"eye depth")
        opaque=try [texture(gpu,w,h,.rgba16Float,"color"),texture(gpu,w,h,.rgba16Float,"normal"),
            texture(gpu,w,h,.rgba16Float,"emission"),texture(gpu,w,h,.rgba8Unorm,"class")]
        glass=try [texture(gpu,w,h,.rgba16Float,"glass normal"),texture(gpu,w,h,.rgba16Float,"glass drops")]
        let rw:MTLTextureUsage=[.shaderRead,.shaderWrite]
        diffuse=try texture(gpu,w,h,.rgba16Float,"Indirect radiance",usage:rw)
        exposed=try texture(gpu,w,h,.rgba16Float,"Camera negative",usage:rw)
        history=try ["A","B"].map{try texture(gpu,w,h,.rgba16Float,"History "+$0,usage:rw)}
        let g=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba16Float,width:(w+1)/2,height:(h+1)/2,mipmapped:true)
        g.usage=rw;g.storageMode = .private
        halation=try checked(gpu.makeTexture(descriptor:g),"Highlight stack")
        hdr=try texture(gpu,w,h,.rgba16Float,"light",usage:[.shaderRead,.shaderWrite,.renderTarget])
    }
}
// Cache only the static portions of fully enclosed light paths. The same
// target is never shared across worlds. Metal tracks the private buffers on
// the world's single command queue, including across in-flight frames.
private final class RoomLighting {
    private struct State {
        let inverse:Mat4
        let eye:Vec3
        let size,doors:SIMD2<Float>
        let quality,lights:Float
        init(_ f:FrameData) {
            inverse=f.invViewProj
            eye=Vec3(f.eye.x,f.eye.y,f.eye.z)
            size=SIMD2(f.viewport.x,f.viewport.y)
            doors=SIMD2(f.door.x,f.door.y)
            quality=f.lens.y;lights=f.climate.w
        }
        func matches(_ other:State)->Bool {
            inverse==other.inverse && eye==other.eye && size==other.size &&
                doors==other.doors && quality==other.quality && lights==other.lights
        }
    }
    private let device:MTLDevice
    private let empty:MTLBuffer
    private var state:State?
    private var elapsed:Float=0
    private var reuse=false
    private let diffuse,lamps:Bool
    private var indirectStore,directStore:MTLBuffer?
    var indirect:MTLBuffer {indirectStore ?? empty}
    var direct:MTLBuffer {directStore ?? empty}
    init(_ world:World) throws {
        device=world.device
        let env=ProcessInfo.processInfo.environment
        // The exporter issues this certificate only after validating all
        // animated bounds and the matching shader constants. Uncertified
        // scene variants use the complete tracer even when the eye is still.
        let certificate=world.path.appendingPathComponent("room-bounds.json")
        let enabled=env["CAPE_NO_ROOM_CACHE"] != "1" && FileManager.default.fileExists(atPath:certificate.path)
        diffuse=enabled && env["CAPE_NO_BOUNCE_CACHE"] != "1"
        lamps=enabled && env["CAPE_NO_LAMP_CACHE"] != "1"
        empty=try checked(world.device.makeBuffer(length:256,options:.storageModePrivate),"Inactive light cache")
    }
    func reset() {
        reuse=false;elapsed=0;state=nil
    }
    func prepare(_ f:inout FrameData) {
        f.air.w = -1
        f.optics.z = -1
        let current=State(f)
        let p=current.eye
        // An exterior facade contains few eligible paths. Restrict memory
        // traffic to the rooms and their approaches, never to large exports.
        let near=(p.x>13 || p.z < -9 || p.z>16) && p.y>0
        let pixels=Int(current.size.x)*Int(current.size.y)
        guard (diffuse || lamps), near, (current.quality==1 || current.quality==2),
              pixels<=8_500_000, f.optics.w==0 else {
            reset()
            directStore=nil;indirectStore=nil
            return
        }
        guard f.lens.z>0, state?.matches(current)==true else {
            reset();state=current
            return
        }
        elapsed+=min(max(0,f.gaze.w),0.10)
        guard elapsed>=StillView.settleTime else {return}
        if !reuse {
            let cost=pixels*(current.quality==2 ? 80:48)
            if diffuse && indirectStore?.length != cost {
                indirectStore=device.makeBuffer(length:cost,options:.storageModePrivate)
                indirectStore?.label="Static diffuse hit information"
            }
            if lamps && directStore?.length != pixels*64 {
                directStore=device.makeBuffer(length:pixels*64,options:.storageModePrivate)
                directStore?.label="Enclosed direct light paths"
            }
        }
        // Allocation failure leaves the full ray path enabled.
        if indirectStore != nil {f.air.w=reuse ? 1:0}
        if directStore != nil {f.optics.z=reuse ? 1:0}
        reuse=true
    }
}

final class Renderer {
    private let rooms:RoomLighting
    let world: World
    let rain:Rain
    private let visibility:Visibility
    private let still:StillView
    private var upscaler:Upscaler?
    // Keep the adjacent upscale pair (and, inside a bounded budget, the
    // previous render targets) so crossing an automatic-scale threshold does
    // not allocate on every switch. CAPE_NO_SCALE_CACHE=1 restores the old
    // allocate-per-change behaviour for A/B tests.
    private let scaleCacheEnabled:Bool
    private let scaleCacheBudget:Int
    private var idleUpscalers=[Upscaler]()
    private var idleTargets=[Targets]()
    let supportsMetalFX:Bool
    let adaptive=AdaptiveScale()
    private var scaling=false
    let device: MTLDevice
    let paint,glass: MTLRenderPipelineState
    let sway,gather,filter,illumination,film,filmNoGlass,temporal,lights,develop: MTLComputePipelineState
    let depth: MTLDepthStencilState
    // Submission counters belong to the last *completed* diagnostic frame.
    // The interactive path never waits on a buffer or maps GPU-written words.
    private(set) var lastDrawCalls=0, lastTriangles=0
    private(set) var lastRainParticles=0, lastRefitTriangles=0
    var frame=0
    var previous=I4
    var attachments:Targets? {
        didSet {
            // Photo capture and explicit releases drop idle render targets too.
            if attachments == nil {idleTargets.removeAll()}
        }
    }
    // Optional interactive probe. Nil in capture, benchmark and pass tools, so
    // they keep their original timing path and pay only a nil check per frame.
    var onFrame: ((FrameEvent) -> Void)?
    let frames:MTLBuffer
    let pending=DispatchSemaphore(value:3)
    init(_ world:World, source:String) throws {
        self.world=world
        rooms=try RoomLighting(world)
        visibility=Visibility(world.config)
        still=StillView(world)
        supportsMetalFX=Upscaler.supported(world.device)
        let gpu=world.device
        let env=ProcessInfo.processInfo.environment
        scaleCacheEnabled=env["CAPE_NO_SCALE_CACHE"] != "1"
        let recommended=Int(min(gpu.recommendedMaxWorkingSetSize,UInt64(Int.max)))
        scaleCacheBudget=min(384<<20,max(64<<20,recommended/10))
        device=gpu
        let library=try gpu.makeLibrary(source:source,options:nil)
        rain=try Rain(world:world,library:library)
        func fn(_ name:String) throws ->MTLFunction{ try checked(library.makeFunction(name:name),name) }
        func pipeline(_ name:String,_ formats:[MTLPixelFormat])throws->MTLRenderPipelineState{
            let p=MTLRenderPipelineDescriptor()
            p.vertexFunction=try fn("geometry");p.fragmentFunction=try fn(name)
            p.depthAttachmentPixelFormat = .depth32Float
            for (i,fmt) in formats.enumerated(){p.colorAttachments[i].pixelFormat=fmt}
            return try gpu.makeRenderPipelineState(descriptor:p)
        }
        paint=try pipeline("paint",[.rgba16Float,.rgba16Float,.rgba16Float,.rgba8Unorm])
        glass=try pipeline("glazing",[.rgba16Float,.rgba16Float])
        sway=try gpu.makeComputePipelineState(function:fn("bendLeaves"))
        gather=try gpu.makeComputePipelineState(function:fn("gatherLight"))
        filter=try gpu.makeComputePipelineState(function:fn("diffuseFilter"))
        illumination=try gpu.makeComputePipelineState(function:fn("illuminate"))
        film=try gpu.makeComputePipelineState(function:fn("film"))
        filmNoGlass=try gpu.makeComputePipelineState(function:fn("filmNoGlass"))
        temporal=try gpu.makeComputePipelineState(function:fn("temporal"))
        lights=try gpu.makeComputePipelineState(function:fn("luminous"))
        develop=try gpu.makeComputePipelineState(function:fn("develop"))
        let z=MTLDepthStencilDescriptor()
        z.depthCompareFunction = .greaterEqual
        z.isDepthWriteEnabled=true
        depth=try checked(gpu.makeDepthStencilState(descriptor:z),"Depth")
        frames=try checked(gpu.makeBuffer(length:3*1024,options:.storageModeShared),"Frame constants")
    }
    private func retainUpscaler(_ old:Upscaler) {
        guard scaleCacheEnabled,idleUpscalers.count<2 else{return}
        let bytes=idleUpscalers.reduce(0){$0+$1.estimatedBytes}+old.estimatedBytes
        guard bytes<=scaleCacheBudget else{return}
        idleUpscalers.insert(old,at:0)
    }
    private func retainTargets(_ old:Targets) {
        // Large 4K/8K targets are never cached: a photo or export can need the
        // memory, and adjacent interactive scales are far smaller.
        guard scaleCacheEnabled,old.width*old.height<=6_000_000,
              old.estimatedBytes<=scaleCacheBudget else{return}
        let bytes=idleTargets.reduce(0){$0+$1.estimatedBytes}+old.estimatedBytes
        guard bytes<=scaleCacheBudget else{return}
        idleTargets.insert(old,at:0)
        while idleTargets.count>2 {idleTargets.removeLast()}
    }
    func draw(_ player:Player,_ dt:Float,to dst:MTLTexture,present:CAMetalDrawable?=nil,sync:Bool=false) throws ->Double {
        let probe=onFrame
        let probeEntry=probe == nil ? 0:CACurrentMediaTime()
        let auto=supportsMetalFX && player.settings.dynamicScale && present != nil
        if !auto && scaling {adaptive.reset()}
        scaling=auto
        let plan=auto ? adaptive.request(width:dst.width,height:dst.height,quality:player.settings.quality,targetFPS:60):nil
        let scale=plan?.0 ?? (supportsMetalFX ? min(1,max(0.5,player.settings.renderScale)) : 1)
        let w=max(1,Int((Float(dst.width)*scale).rounded()))
        let h=max(1,Int((Float(dst.height)*scale).rounded()))
        if w != dst.width || h != dst.height {
            let reusable=upscaler.map{$0.input.width==w && $0.input.height==h
                && $0.outputWidth==dst.width && $0.outputHeight==dst.height} ?? false
            if !reusable {
                let replacement:Upscaler
                if let index=idleUpscalers.firstIndex(where:{$0.input.width==w && $0.input.height==h
                    && $0.outputWidth==dst.width && $0.outputHeight==dst.height}) {
                    replacement=idleUpscalers.remove(at:index)
                }else{
                    replacement=try Upscaler(device,inputWidth:w,inputHeight:h,outputWidth:dst.width,outputHeight:dst.height)
                }
                if let old=upscaler {retainUpscaler(old)}
                upscaler=replacement
            }
        }else if let old=upscaler {
            retainUpscaler(old)
            upscaler=nil
        }
        if attachments?.width != w || attachments?.height != h {
            let huge=w*h>6_000_000
            if huge {idleTargets.removeAll()}
            let replacement:Targets
            if w*h<=6_000_000,
               let index=idleTargets.firstIndex(where:{$0.width==w && $0.height==h}) {
                replacement=idleTargets.remove(at:index)
            }else{
                replacement=try Targets(device,w,h)
            }
            if let old=attachments,!huge {retainTargets(old)}
            attachments=replacement
            player.changed=true
        }
        guard let t=attachments else{throw Failure("Render target")}
        let waitStart=probe == nil ? 0:CACurrentMediaTime()
        pending.wait()
        let encodeStart=probe == nil ? 0:CACurrentMediaTime()
        let pendingWaitMs=probe == nil ? 0:(encodeStart-waitStart)*1000
        var submitted=false
        defer{if !submitted{rooms.reset();pending.signal()}}
        let cmd=try checked(world.queue.makeCommandBuffer(),"Frame")
        var f=player.frame(width:w,height:h,count:frame,previous:previous,history:frame>0,dt:dt,lightCount:world.config.lights.count,tripod:present==nil && sync && dt==0)
        rooms.prepare(&f)
        let offset=(frame%3)*1024
        let memory=frames.contents().advanced(by:offset)
        let size=MemoryLayout<FrameData>.stride
        memory.copyMemory(from:&f,byteCount:size)
        player.wakes.withUnsafeBytes{mem in memory.advanced(by:size).copyMemory(from:mem.baseAddress!,byteCount:mem.count)}
        let radius:Float=(f.lens.y>=1.5 || f.optics.w>0.5) ? 0:5
        world.forest.prepare(f,radius)
        let rigs=world.rigs(f.door)
        visibility.update(f,rigs)
        still.prepare(f,rigs,wakes:player.wakes)
        try world.bendLeaves(cmd,sway,frames:frames,offset:offset)
        try world.refitTrees(cmd)
        try world.updateTrees(cmd,rigs,frame)
        let rings=try rain.rings(cmd,frames:frames,offset:offset,needsRings:still.needsRings)
        var calls=0,triangles=0
        func raster(_ clear:Bool) throws {
            let buffers=clear ? t.glass:t.opaque
            let pass=MTLRenderPassDescriptor()
            for (i,s) in buffers.enumerated(){
                let a=pass.colorAttachments[i]!
                a.texture=s;a.loadAction = .clear;a.storeAction = .store
                a.clearColor=MTLClearColor(red:0,green:0,blue:0,alpha:0)
            }
            pass.depthAttachment.texture=t.depth
            pass.depthAttachment.loadAction=clear ? .load:.clear
            pass.depthAttachment.storeAction = .store
            pass.depthAttachment.clearDepth=0
            let e=try checked(cmd.makeRenderCommandEncoder(descriptor:pass),"Geometry")
            e.label=clear ? "Laminated glass":"Surfaces"
            e.setRenderPipelineState(clear ? glass:paint);e.setDepthStencilState(depth)
            e.setCullMode(.none)
            e.setVertexBuffer(frames,offset:offset,index:0)
            e.setFragmentBuffer(frames,offset:offset,index:0)
            e.setVertexBuffer(world.vertices,offset:0,index:1)
            e.setVertexBuffer(world.wind,offset:0,index:3)
            let names=["finishes","slate","botany","shore","sea","seaDetail"]
            for (index,name) in names.enumerated(){e.setFragmentTexture(world.maps[name],index:index)}
            if !clear {
                e.setFragmentTexture(rings,index:6)
                e.setFragmentTexture(world.maps["Gallery"],index:7)
            }
            var rig = -1
            for (index,item) in world.config.groups.enumerated() where item.clear==clear && item.rig != World.vegetation && visibility.visible(index) {
                if rig != item.rig {
                    rig=item.rig
                    var entry=rigs[rig]
                    e.setVertexBytes(&entry,length:MemoryLayout<Rig>.stride,index:2)
                }
                if still.drawWater(e,group:index,indices:world.indices) {
                    if sync {
                        let count=still.indexCount(for:index) ?? 0
                        calls+=still.drawCount(for:index)
                        triangles+=count/3
                    }
                    continue
                }
                if sync {calls+=1;triangles+=item.count/3}
                e.drawIndexedPrimitives(type:.triangle,indexCount:item.count,indexType:.uint32,indexBuffer:world.indices,indexBufferOffset:item.first*4)
            }
            if !clear {world.forest.draw(e,world.indices)}
            e.endEncoding()
        }
        func compute(_ state:MTLComputePipelineState,_ images:[MTLTexture]) throws {
            let e=try checked(cmd.makeComputeCommandEncoder(),"Light")
            e.setComputePipelineState(state)
            e.setBuffer(frames,offset:offset,index:0)
            rigs.withUnsafeBytes{e.setBytes($0.baseAddress!,length:$0.count,index:1)}
            e.setBuffer(world.vertices,offset:0,index:2)
            e.setBuffer(world.indices,offset:0,index:3)
            e.setBuffer(world.lights,offset:0,index:4)
            e.setAccelerationStructure(world.acceleration,bufferIndex:5)
            for g in world.geometries {e.useResource(g,usage:.read)}
            e.setBuffer(world.lightGrid,offset:0,index:6)
            e.setBuffer(world.wind,offset:0,index:7)
            if state===gather {e.setBuffer(rooms.indirect,offset:0,index:8)}
            if state===illumination {e.setBuffer(rooms.direct,offset:0,index:9)}
            for (i,img) in images.enumerated(){e.setTexture(img,index:i)}
            if state===illumination {e.setTexture(t.diffuse,index:12)}
            for (j,name) in ["pano","shore","sea"].enumerated(){
                e.setTexture(world.maps[name],index:6+j)
            }
            if state===illumination || state===film || state===gather {
                e.setTexture(world.maps["humidity"],index:11)
                for (j,name) in ["finishes","slate","botany","Gallery"].enumerated(){
                    e.setTexture(world.maps[name],index:13+j)
                }
            }
            e.dispatchThreads(.init(width:w,height:h,depth:1),threadsPerThreadgroup:.init(width:8,height:8,depth:1))
            e.endEncoding()
        }
        try raster(false)
        if player.settings.quality>0 {
            try compute(gather,t.opaque+[t.depth,t.diffuse])
            for step:Int32 in [1,3] {
                let e=try checked(cmd.makeComputeCommandEncoder(),"Indirect filtering")
                e.label="Radiance reconstruction"
                e.setComputePipelineState(filter)
                var spacing=step
                e.setBuffer(frames,offset:offset,index:0)
                e.setBytes(&spacing,length:4,index:1)
                e.setTexture(step==1 ? t.diffuse:t.exposed,index:0)
                e.setTexture(t.opaque[1],index:1)
                e.setTexture(t.depth,index:2)
                e.setTexture(step==1 ? t.exposed:t.diffuse,index:3)
                e.dispatchThreads(.init(width:w,height:h,depth:1),threadsPerThreadgroup:.init(width:16,height:8,depth:1))
                e.endEncoding()
            }
        }
        try compute(illumination,t.opaque+[t.depth,t.hdr])
        try rain.draw(cmd,frames:frames,offset:offset,depth:t.depth,hdr:t.hdr,
                      needsRings:still.needsRings,contactsInView:still.contactsInView,contactCount:still.contactCount)
        func optical(_ state:MTLComputePipelineState,_ name:String,_ images:[MTLTexture])throws{
            let e=try checked(cmd.makeComputeCommandEncoder(),name)
            e.label=name;e.setComputePipelineState(state)
            e.setBuffer(frames,offset:offset,index:0)
            for (j,tex) in images.enumerated(){e.setTexture(tex,index:j)}
            let dest=images.last!
            e.dispatchThreads(.init(width:dest.width,height:dest.height,depth:1),threadsPerThreadgroup:.init(width:16,height:8,depth:1))
            e.endEncoding()
        }
        if still.hasGlass {
            try raster(true)
            try compute(film,[t.hdr]+t.glass+[t.depth,t.exposed])
        }else{
            try optical(filmNoGlass,"Camera without panes",[t.hdr,t.exposed])
        }
        let current=t.history[frame%2]
        try optical(temporal,"Exposure integration",[t.exposed,t.history[(frame+1)%2],t.depth,t.opaque[3],current])
        try optical(lights,"Highlight extraction",[current,t.halation])
        let mip=try checked(cmd.makeBlitCommandEncoder(),"Optics")
        mip.generateMipmaps(for:t.halation)
        mip.endEncoding()
        try optical(develop,"Sensor response",[current,t.halation,upscaler?.input ?? dst])
        if let upscaler {
            try upscaler.magnify(cmd,to:dst)
            try upscaler.copy(cmd,to:dst)
        }
        if let present {cmd.present(present)}
        let token=frame
        let observer=probe
        let submitTime=CACurrentMediaTime()
        let encodeMs=observer == nil ? 0:max(0,(submitTime-probeEntry)*1000-pendingWaitMs)
        if let observer {
            // Attach before commit; a never-presented drawable simply never calls
            // this block. Only values are captured, never the drawable itself.
            if let present {
                present.addPresentedHandler { item in
                    let shown=item.presentedTime
                    let delivered=CACurrentMediaTime()
                    observer(FrameEvent(phase:.presented,token:token,presentedTime:shown,deliveredTime:delivered))
                }
            }
            observer(FrameEvent(phase:.submitted,token:token,submitTime:submitTime,
                                pendingWaitMs:pendingWaitMs,encodeMs:encodeMs))
        }
        let finished=pending
        let controller=adaptive
        cmd.addCompletedHandler { b in
            if let plan {controller.record((b.gpuEndTime-b.gpuStartTime)*1000,for:plan.1)}
            let failure=b.error
            if let failure {NSLog("Metal error %@",String(describing:failure))}
            if let observer {
                observer(FrameEvent(phase:.completed,token:token,gpuStart:b.gpuStartTime,
                                    gpuEnd:b.gpuEndTime,failed:failure != nil))
            }
            finished.signal()
        }
        cmd.commit()
        submitted=true
        previous=f.viewProj
        frame+=1
        if sync {
            cmd.waitUntilCompleted()
            if let error=cmd.error {throw error}
            let stats=rain.statistics(offset:offset)
            lastRainParticles=stats.particles
            lastDrawCalls=calls+world.forest.draws+stats.drawCalls
            lastTriangles=triangles+world.forest.submitted+stats.triangles
            lastRefitTriangles=world.forest.work
            return (cmd.gpuEndTime-cmd.gpuStartTime)*1000
        }
        return 0
    }
}
