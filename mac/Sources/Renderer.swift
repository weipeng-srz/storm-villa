import Foundation
import MetalKit
import QuartzCore
import simd

// MARK: - Runtime failure reporting

// Failures surfaced in the HUD error page/log and in photo/export errors.
// `message` is the concise user-facing Chinese text; `detail` preserves the
// technical cause (Metal error domain/code, encoder stage, allocation size)
// for FailureLog and bug reports. Keep English diagnostic words in `detail`:
// FailureCopy classifies startup failures from it.
enum RenderFailureKind: String, Sendable {
    case memory      // render-target / MetalFX / GPU out-of-memory
    case pipeline    // Metal library, function or pipeline-state creation
    case resource    // command buffer / encoder / MetalFX state
    case gpuFatal    // asynchronous GPU failure that cannot be recovered in place
}

struct RenderFailure: Error, CustomStringConvertible, Sendable {
    let kind: RenderFailureKind
    let message: String
    let detail: String
    let frame: Int?
    init(_ kind: RenderFailureKind, _ message: String, detail: String = "", frame: Int? = nil) {
        self.kind = kind
        self.message = message
        self.detail = detail
        self.frame = frame
    }
    var description: String { detail.isEmpty ? message : "\(message)（\(detail)）" }
}

// One asynchronous command-buffer failure, recorded by the completion handler
// and consumed on the main thread. Recoverable errors (out of memory) release
// transient targets and caches and let the next frame rebuild; fatal errors
// stop rendering and surface through RenderFailure.
struct GPUErrorRecord: Sendable, Equatable {
    enum Severity: String, Sendable { case recoverable, fatal }
    let severity: Severity
    let code: Int
    let codeName: String
    let summary: String
    let detail: String
    let frame: Int
    let token: Int
    let stages: [String]
    var description: String { "\(summary)（\(detail)）" }
}

// Snapshot of allocation/cache/error state. Attached to FrameEvent.submitted
// for FrameStats and readable from Renderer.diagnostics (capture metadata,
// HUD, tests).
struct RenderDiagnostics: Equatable, Sendable {
    struct RoomCache: Equatable, Sendable {
        var requested = false
        var indirect = false        // indirect diffuse cache active this frame
        var direct = false          // direct lamp cache active this frame
        var indirectReuse = false   // true: reused; false with indirect: filling
        var directReuse = false
        var bytes = 0
        var failures = 0
        var attempts = 0
        var degraded = false
        var budgetLimited = false
        var mode: String {
            if !requested { return "off" }
            if budgetLimited { return "budget-limited" }
            switch (indirect, direct) {
            case (true, true): return indirectReuse && directReuse ? "full" : "fill"
            case (true, false): return indirectReuse ? "indirect-only" : "fill-indirect"
            case (false, true): return directReuse ? "direct-only" : "fill-direct"
            default: return degraded ? "degraded" : "settling"
            }
        }
    }
    var roomCache = RoomCache()
    var targetBytes = 0
    var upscalerBytes = 0
    var retiredBytes = 0
    var inFlight = 0
    var gpuErrors = 0
    var gpuRecoveries = 0
    var gpuFailurePending = false
    var lastGPUError: String? = nil
}

// Single source of the memory constants shared with Capture.swift's
// estimateCaptureMemory/captureBudgetError (safe-capture), so the Renderer's
// allocation guard and the capture/photo preflight agree on sizes.
// Renderer.swift is compiled without Capture.swift in some tools, so the
// budget primitives live here; entry points keep the total CPU+GPU check.
enum RenderBudget {
    static let targetsBytesPerPixel = 96      // conservative; actual Targets ≈ 88 B/px
    static let roomCacheQ1BytesPerPixel = 112 // 48 B gather + 64 B lamps
    static let roomCacheQ2BytesPerPixel = 144 // 80 B gather + 64 B lamps
    static let roomCachePixelLimit = 8_500_000
    static let outputBytesPerPixel = 4
    static let metalFXBytesPerPixel = 4
    static let stateSize = 3
    static let physicalFraction = 0.5
    static func gib(_ bytes: Int) -> String { String(format: "%.2f", Double(bytes) / 1_073_741_824) }
    static func gib(_ bytes: UInt64) -> String { gib(Int(min(bytes, UInt64(Int.max)))) }
    static func targetsBytes(width: Int, height: Int) -> Int {
        max(0, width) * max(0, height) * targetsBytesPerPixel
    }
    static func roomCacheBytes(width: Int, height: Int, quality: Int) -> Int {
        let pixels = max(0, width) * max(0, height)
        guard pixels > 0, pixels <= roomCachePixelLimit, quality == 1 || quality == 2 else { return 0 }
        return pixels * (quality == 2 ? roomCacheQ2BytesPerPixel : roomCacheQ1BytesPerPixel)
    }
    static func metalFXBytes(inputWidth: Int, inputHeight: Int, outputWidth: Int, outputHeight: Int) -> Int {
        (max(0, inputWidth) * max(0, inputHeight) + max(0, outputWidth) * max(0, outputHeight)) * metalFXBytesPerPixel
    }
    static func outputBytes(width: Int, height: Int) -> Int {
        max(0, width) * max(0, height) * outputBytesPerPixel
    }
    // GPU working-set limit, with an optional test override so low-memory
    // machines can be simulated on a 16 GB dev machine:
    // CAPE_TEST_GPU_GB=4 behaves as if recommendedMaxWorkingSetSize were 4 GB.
    static func gpuLimit(_ device: MTLDevice) -> Int {
        let env = ProcessInfo.processInfo.environment
        if let raw = env["CAPE_TEST_GPU_GB"], let gb = Double(raw), gb.isFinite, gb > 0 {
            return Int(gb * 1_073_741_824)
        }
        return Int(min(device.recommendedMaxWorkingSetSize, UInt64(Int.max)))
    }
    // Physical-memory cap used by entry preflights; CAPE_TEST_PHYSICAL_GB is
    // the matching override for Capture.captureBudgetError and tests.
    static func physicalMemory() -> Int {
        let env = ProcessInfo.processInfo.environment
        if let raw = env["CAPE_TEST_PHYSICAL_GB"], let gb = Double(raw), gb.isFinite, gb > 0 {
            return Int(gb * 1_073_741_824)
        }
        return Int(min(ProcessInfo.processInfo.physicalMemory, UInt64(Int.max)))
    }
}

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
    // Filled on `.submitted` only; FrameStats records cache/allocation state.
    var diagnostics: RenderDiagnostics? = nil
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
    // Device-allocated resources default to tracked hazard tracking. State it
    // explicitly: history/current and the single-buffered G-buffers rely on
    // Metal ordering reads and writes across in-flight frames on one queue.
    // (Resources created from an MTLHeap default to untracked; this project
    // never allocates render targets from a heap.)
    desc.hazardTrackingMode = .tracked
    guard let img=device.makeTexture(descriptor:desc) else {
        let approx=w*h*RenderBudget.targetsBytesPerPixel
        throw RenderFailure(.memory, "显存不足，无法分配「\(name)」纹理 \(w)×\(h)",
                            detail: "MTLDevice.makeTexture returned nil for \(name) \(w)x\(h); allocation about \(RenderBudget.gib(approx)) GiB; recommendedMaxWorkingSetSize=\(device.recommendedMaxWorkingSetSize) bytes")
    }
    img.label=name
    return img
}
final class Targets {
    let width,height:Int
    // Conservative budget figure shared with Renderer/RenderBudget/capture
    // preflight (96 B/px; actual Targets ≈ 88 B/px).
    var estimatedBytes:Int {RenderBudget.targetsBytes(width:width,height:height)}
    let depth:MTLTexture
    let opaque,glass:[MTLTexture]
    let hdr,exposed,halation,diffuse:MTLTexture
    let history:[MTLTexture]
    init(_ gpu:MTLDevice,_ w:Int,_ h:Int) throws{
        guard w>0,h>0 else { throw RenderFailure(.resource,"无效的渲染目标尺寸 \(w)×\(h)",detail:"Targets requested with non-positive dimensions") }
        if ProcessInfo.processInfo.environment["CAPE_FAULT_TARGET_ALLOC"]=="1" {
            throw RenderFailure(.memory,"显存不足，无法分配渲染目标 \(w)×\(h)",
                                detail:"injected Targets allocation failure (CAPE_FAULT_TARGET_ALLOC=1); needed about \(RenderBudget.gib(RenderBudget.targetsBytes(width:w,height:h))) GiB")
        }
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
        g.hazardTrackingMode = .tracked
        guard let highlight=gpu.makeTexture(descriptor:g) else {
            throw RenderFailure(.memory,"显存不足，无法分配「Highlight stack」纹理 \((w+1)/2)×\((h+1)/2)",
                                detail:"MTLDevice.makeTexture returned nil for Highlight stack \(w)x\(h) halation; allocation failed")
        }
        halation=highlight
        hdr=try texture(gpu,w,h,.rgba16Float,"light",usage:[.shaderRead,.shaderWrite,.renderTarget])
    }
}
// Cache only the static portions of fully enclosed light paths. The same
// target is never shared across worlds. Metal's default tracked hazard
// tracking orders the private buffers across in-flight frames on the world's
// single command queue (device-allocated resources are tracked; MTLHeap
// resources would not be). Allocation failure or an over-budget request falls
// back to the full ray path; failed allocations retry with backoff and the
// state is exposed through Renderer.diagnostics.roomCache.
//
// Cache key coverage (verified against Transport.metal / Light.metal):
//  - indirect bounceCache key: depth + raw G-buffer normal (4 halfs) + valid
//    bits; origin/normal derive from camera/state. Cached payload is only for
//    staticFinish family-2 surfaces on the static BLAS (!window, !again,
//    !deep, no bounce) where estimateDiffuse has no weather/time dependence.
//    Lamp sum depends on lamplight (State.lights) and quality (State.quality);
//    door.x/y affect only roomTransmission, which cached rays exclude. The
//    live irradiance/sky term is recomputed by relightBounce. Dynamic foliage
//    moving across a cached ray path is an accepted approximation of this
//    static cache (same as before this change).
//  - direct lampCache key: depth, raw normal+metal, support, albedo+rough,
//    transmission; zone/group gating keeps it to group-2 room surfaces where
//    coat/ao/emission are not part of the cached direct/specular/nearField
//    values. Quality, lamplight and camera are in State; weather/time are not
//    inputs to the cached lamp integral.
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
    private let diffuse,lamps:Bool
    private var state:State?
    private var elapsed:Float=0
    private var indirectStore,directStore:MTLBuffer?
    private var indirectReady=false,directReady=false
    private var indirectActive=false,directActive=false
    private var indirectReuse=false,directReuse=false
    private var attempts=0
    private var retryAt:Float=0
    private var failures=0
    private var degraded=false
    private var budgetLimited=false
    private var requested=false
    private let maxAttempts=3
    private let retryDelays:[Float]=[0.35,0.8,1.8]
    private let probeDelay:Float=4.0
    // QA-only fault injection: CAPE_FAULT_ROOM_CACHE=N fails the next N cache
    // buffer allocations ("always"/"-1" fails every attempt).
    private var faultRemaining=0
    var indirect:MTLBuffer {indirectStore ?? empty}
    var direct:MTLBuffer {directStore ?? empty}
    var allocatedBytes:Int { (indirectStore?.length ?? 0)+(directStore?.length ?? 0) }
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
        if let raw=env["CAPE_FAULT_ROOM_CACHE"] {
            faultRemaining=(raw=="always" || raw=="-1") ? Int.max : max(0,Int(raw) ?? 0)
        }
        guard let placeholder=world.device.makeBuffer(length:256,options:.storageModePrivate) else {
            throw RenderFailure(.memory,"显存不足，无法分配室内光缓存占位缓冲",
                                detail:"MTLDevice.makeBuffer(Inactive light cache, 256 bytes) returned nil; allocation failed")
        }
        empty=placeholder
    }
    private func makeCacheBuffer(_ bytes:Int,_ name:String)->MTLBuffer? {
        if faultRemaining>0 {
            if faultRemaining != Int.max { faultRemaining-=1 }
            return nil
        }
        let buffer=device.makeBuffer(length:bytes,options:.storageModePrivate)
        buffer?.label=name
        return buffer
    }
    func reset() {
        elapsed=0;state=nil
        indirectReady=false;directReady=false
        indirectActive=false;directActive=false;indirectReuse=false;directReuse=false
        attempts=0;retryAt=0;degraded=false;budgetLimited=false
    }
    // Drops the cache buffers without forgetting the current view: the next
    // settled frame refills them in place. Used when targets grow, a photo or
    // export needs the memory, or a GPU error invalidated the frame.
    func releaseStores() {
        indirectStore=nil;directStore=nil
        indirectReady=false;directReady=false
        indirectActive=false;directActive=false;indirectReuse=false;directReuse=false
        attempts=0;retryAt=0;degraded=false;budgetLimited=false
    }
    // Lets a degraded cache retry immediately after memory is released (photo
    // export end, GPU OOM recovery) without waiting for a camera change.
    func allowRetry() {
        attempts=0;retryAt=0;degraded=false
    }
    var diagnostics:RenderDiagnostics.RoomCache {
        var d=RenderDiagnostics.RoomCache()
        d.requested=requested
        d.indirect=indirectActive;d.direct=directActive
        d.indirectReuse=indirectReuse;d.directReuse=directReuse
        d.bytes=allocatedBytes
        d.failures=failures;d.attempts=attempts
        d.degraded=degraded;d.budgetLimited=budgetLimited
        return d
    }
    // `budgetBytes` is the GPU memory left after the current render targets,
    // upscaler and in-flight/retired allocations. Passing 0 disables the
    // cache without counting an allocation failure.
    func prepare(_ f:inout FrameData, budgetBytes:Int) {
        f.air.w = -1
        f.optics.z = -1
        indirectActive=false;directActive=false;indirectReuse=false;directReuse=false
        requested=false
        let current=State(f)
        let p=current.eye
        // An exterior facade contains few eligible paths. Restrict memory
        // traffic to the rooms and their approaches, never to large exports.
        let near=(p.x>13 || p.z < -9 || p.z>16) && p.y>0
        let px=current.size.x,py=current.size.y
        let pixels=(px.isFinite && py.isFinite && px>0 && py>0) ? Int(px)*Int(py) : 0
        let eligible=(diffuse || lamps) && near && (current.quality==1 || current.quality==2)
            && pixels>0 && pixels<=RenderBudget.roomCachePixelLimit && f.optics.w==0
        guard eligible else {
            reset();releaseStores()
            return
        }
        requested=true
        let q=current.quality==2 ? 80:48
        let indirectCost=diffuse ? pixels*q : 0
        let directCost=lamps ? pixels*64 : 0
        let totalCost=indirectCost+directCost
        // A projection/door/quality/lamplight change starts the settle timer
        // and forces both caches to refill in place. Existing buffers are kept
        // so returning to a view does not reallocate; their stored keys reject
        // stale entries.
        guard f.lens.z>0, state?.matches(current)==true else {
            elapsed=0;state=current
            indirectReady=false;directReady=false
            attempts=0;retryAt=0;degraded=false;budgetLimited=false
            return
        }
        elapsed+=min(max(0,f.gaze.w),0.10)
        guard elapsed>=StillView.settleTime else {return}
        if totalCost>budgetBytes {
            // Render targets and in-flight work need the memory more than the
            // optional light cache: release buffers and use the full tracer.
            if indirectStore != nil || directStore != nil { releaseStores() }
            budgetLimited=true
            return
        }
        budgetLimited=false
        if degraded, elapsed>=retryAt { degraded=false;attempts=0 }
        let canAttempt = !degraded && (attempts==0 || elapsed>=retryAt)
        if canAttempt {
            var failed=false
            if diffuse, indirectStore?.length != indirectCost {
                if let buffer=makeCacheBuffer(indirectCost,"Static diffuse hit information") {
                    indirectStore=buffer;indirectReady=false
                }else{
                    indirectStore=nil;indirectReady=false;failed=true
                }
            }
            if lamps, directStore?.length != pixels*64 {
                if let buffer=makeCacheBuffer(pixels*64,"Enclosed direct light paths") {
                    directStore=buffer;directReady=false
                }else{
                    directStore=nil;directReady=false;failed=true
                }
            }
            if failed {
                failures+=1;attempts+=1
                if attempts>=maxAttempts {
                    degraded=true
                    retryAt=elapsed+probeDelay
                }else{
                    retryAt=elapsed+retryDelays[min(attempts-1,retryDelays.count-1)]
                }
            }else if attempts>0 {
                // All requested stores exist again.
                attempts=0;degraded=false;retryAt=0
            }
        }
        // Per-path readiness: a path whose allocation failed stays off
        // (-1 = full tracing) while the other path can still reuse its cache.
        // A freshly allocated path asks the shader to fill this frame (0);
        // later frames reuse (1). The shaders write a zero header whenever
        // they receive 0, so stale keys cannot survive a state change.
        if diffuse, indirectStore != nil {
            let reuse=indirectReady
            f.air.w=reuse ? 1:0
            indirectReady=true;indirectActive=true;indirectReuse=reuse
        }
        if lamps, directStore != nil {
            let reuse=directReady
            f.optics.z=reuse ? 1:0
            directReady=true;directActive=true;directReuse=reuse
        }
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
    // Single-sided shells may be drawn with back-face culling when the bake
    // P1-022 single-sided cull runs are opt-in: the batch2 audit found closed
    // interior wall/floor/ceiling batches classified single-sided, which hid
    // room surfaces (views 6/9/16 mean -29%, view 2 stone wall -77%) whenever
    // the runs reached the builder. CAPE_CULL=1 enables them for A/B after the
    // winding audit; the default stays on the old all-.none path.
    private let cullEnabled:Bool
    private var idleUpscalers=[Upscaler]()
    private var idleTargets=[Targets]()
    let supportsMetalFX:Bool
    let adaptive=AdaptiveScale()
    private var scaling=false
    let device: MTLDevice
    let paint,glass,paintLeafSafe,paintLeafCut: MTLRenderPipelineState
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
    // Asynchronous GPU error state. The completion handler only records under
    // `gpuLock`; the main thread consumes records through pollGPUError().
    private let gpuLock=NSLock()
    private var _inFlight=0
    private var _retiredBytes=0
    private var _pendingGPUError:GPUErrorRecord?
    private var _lastGPUError:GPUErrorRecord?
    private var _gpuErrors=0
    private var _gpuRecoveries=0
    private var _consecutiveGPUErrors=0
    private let detailedGPUError:Bool
    private let faultGPU:String?
    private let faultFrame:Int
    // GPU working-set limit, sampled once (env override read once).
    private let gpuLimitBytes:Int
    init(_ world:World, source:String) throws {
        self.world=world
        rooms=try RoomLighting(world)
        visibility=Visibility(world.config)
        still=StillView(world)
        supportsMetalFX=Upscaler.supported(world.device)
        let gpu=world.device
        let env=ProcessInfo.processInfo.environment
        scaleCacheEnabled=env["CAPE_NO_SCALE_CACHE"] != "1"
        cullEnabled=env["CAPE_CULL"] == "1"
        let recommended=RenderBudget.gpuLimit(gpu)
        gpuLimitBytes=recommended
        scaleCacheBudget=min(384<<20,max(64<<20,recommended/10))
        // QA fault injection: CAPE_FAULT_GPU=oom|internal|timeout|pageFault|
        // deviceRemoved|invalidResource makes frame CAPE_FAULT_GPU_FRAME
        // (default 0) take the same failure path without corrupting the GPU.
        // CAPE_METAL_ERROR_DETAIL=1 enables encoder execution status for
        // interactive frames too (sync/capture/photo paths always enable it).
        let fault=env["CAPE_FAULT_GPU"]?.lowercased()
        faultGPU=["oom","outofmemory","memoryless","internal","timeout","pagefault","deviceremoved","invalidresource"].contains(fault ?? "") ? fault : nil
        faultFrame=Int(env["CAPE_FAULT_GPU_FRAME"] ?? "") ?? 0
        detailedGPUError=env["CAPE_METAL_ERROR_DETAIL"] == "1"
        device=gpu
        let library:MTLLibrary
        do { library=try gpu.makeLibrary(source:source,options:nil) }
        catch {
            throw RenderFailure(.pipeline,"Metal 着色器编译失败",
                                detail:"MTLDevice.makeLibrary(source:) failed: \(error.localizedDescription) [\(String(describing:error))]")
        }
        rain=try Rain(world:world,library:library)
        func fn(_ name:String) throws ->MTLFunction{
            guard let function=library.makeFunction(name:name) else {
                throw RenderFailure(.pipeline,"缺少着色器函数 \(name)",
                                    detail:"MTLLibrary.makeFunction(\(name)) returned nil; shader library may be incomplete")
            }
            return function
        }
        func pipeline(_ name:String,_ formats:[MTLPixelFormat])throws->MTLRenderPipelineState{
            let p=MTLRenderPipelineDescriptor()
            p.vertexFunction=try fn("geometry");p.fragmentFunction=try fn(name)
            p.depthAttachmentPixelFormat = .depth32Float
            for (i,fmt) in formats.enumerated(){p.colorAttachments[i].pixelFormat=fmt}
            do { return try gpu.makeRenderPipelineState(descriptor:p) }
            catch {
                throw RenderFailure(.pipeline,"渲染管线 \(name) 创建失败",
                                    detail:"MTLDevice.makeRenderPipelineState(\(name)) failed: \(error.localizedDescription) [\(String(describing:error))]")
            }
        }
        // `paint` is compiled twice: with cutouts (the broad surfaces and the
        // risky foliage pass) and without any discard (the provably cut-free
        // foliage pass). The latter is what lets hidden-surface removal work.
        func paintFunction(cutouts:Bool)throws->MTLFunction{
            let values=MTLFunctionConstantValues()
            var flag=cutouts
            values.setConstantValue(&flag,type:.bool,index:0)
            do { return try library.makeFunction(name:"paint",constantValues:values) }
            catch {
                throw RenderFailure(.pipeline,"渲染管线 paint 创建失败",
                                    detail:"MTLLibrary.makeFunction(paint, cutouts=\(cutouts)) failed: \(error.localizedDescription) [\(String(describing:error))]")
            }
        }
        func leafPipeline(_ vertexName:String,_ fragment:MTLFunction)throws->MTLRenderPipelineState{
            let p=MTLRenderPipelineDescriptor()
            p.vertexFunction=try fn(vertexName);p.fragmentFunction=fragment
            p.depthAttachmentPixelFormat = .depth32Float
            for (i,fmt) in [MTLPixelFormat.rgba16Float,.rgba16Float,.rgba16Float,.rgba8Unorm].enumerated(){p.colorAttachments[i].pixelFormat=fmt}
            do { return try gpu.makeRenderPipelineState(descriptor:p) }
            catch {
                throw RenderFailure(.pipeline,"叶片渲染管线 \(vertexName) 创建失败",
                                    detail:"MTLDevice.makeRenderPipelineState(\(vertexName)) failed: \(error.localizedDescription) [\(String(describing:error))]")
            }
        }
        func compute(_ name:String)throws->MTLComputePipelineState{
            let function=try fn(name)
            do { return try gpu.makeComputePipelineState(function:function) }
            catch {
                throw RenderFailure(.pipeline,"计算管线 \(name) 创建失败",
                                    detail:"MTLDevice.makeComputePipelineState(\(name)) failed: \(error.localizedDescription) [\(String(describing:error))]")
            }
        }
        paint=try leafPipeline("geometry",try paintFunction(cutouts:true))
        paintLeafSafe=try leafPipeline("geometryLeafSafe",try paintFunction(cutouts:false))
        paintLeafCut=try leafPipeline("geometryLeafCut",try paintFunction(cutouts:true))
        glass=try pipeline("glazing",[.rgba16Float,.rgba16Float])
        sway=try compute(world.windKernelName)
        gather=try compute("gatherLight")
        filter=try compute("diffuseFilter")
        illumination=try compute("illuminate")
        film=try compute("film")
        filmNoGlass=try compute("filmNoGlass")
        temporal=try compute("temporal")
        lights=try compute("luminous")
        develop=try compute("develop")
        let z=MTLDepthStencilDescriptor()
        z.depthCompareFunction = .greaterEqual
        z.isDepthWriteEnabled=true
        guard let depthState=gpu.makeDepthStencilState(descriptor:z) else {
            throw RenderFailure(.resource,"深度状态创建失败",detail:"MTLDevice.makeDepthStencilState returned nil")
        }
        depth=depthState
        guard let frameBuffer=gpu.makeBuffer(length:3*1024,options:.storageModeShared) else {
            throw RenderFailure(.memory,"帧常量缓冲创建失败",detail:"MTLDevice.makeBuffer(Frame constants, 3x1024 bytes) returned nil")
        }
        frames=frameBuffer
    }
    @discardableResult
    private func retainUpscaler(_ old:Upscaler) -> Bool {
        guard scaleCacheEnabled,idleUpscalers.count<2 else{return false}
        let bytes=idleUpscalers.reduce(0){$0+$1.estimatedBytes}+old.estimatedBytes
        guard bytes<=scaleCacheBudget else{return false}
        idleUpscalers.insert(old,at:0)
        return true
    }
    @discardableResult
    private func retainTargets(_ old:Targets) -> Bool {
        // Large 4K/8K targets are never cached: a photo or export can need the
        // memory, and adjacent interactive scales are far smaller.
        guard scaleCacheEnabled,old.width*old.height<=6_000_000,
              old.estimatedBytes<=scaleCacheBudget else{return false}
        let bytes=idleTargets.reduce(0){$0+$1.estimatedBytes}+old.estimatedBytes
        guard bytes<=scaleCacheBudget else{return false}
        idleTargets.insert(old,at:0)
        while idleTargets.count>2 {idleTargets.removeLast()}
        return true
    }
    // MARK: Runtime diagnostics, memory budget and GPU error recovery

    // Snapshot for HUD/FrameStats/capture metadata. Main thread (GPU counters
    // are lock-protected).
    var diagnostics: RenderDiagnostics {
        var d=RenderDiagnostics()
        d.roomCache=rooms.diagnostics
        d.targetBytes=attachments.map{RenderBudget.targetsBytes(width:$0.width,height:$0.height)} ?? 0
        d.upscalerBytes=upscaler?.estimatedBytes ?? 0
        gpuLock.lock()
        d.retiredBytes=_retiredBytes
        d.inFlight=_inFlight
        d.gpuErrors=_gpuErrors
        d.gpuRecoveries=_gpuRecoveries
        d.gpuFailurePending=_pendingGPUError != nil
        d.lastGPUError=_lastGPUError?.description
        gpuLock.unlock()
        return d
    }
    // MAIN THREAD ONLY. Consumes the first completion-handler failure recorded
    // since the previous poll:
    //  - recoverable out-of-memory: waits for in-flight frames, releases
    //    transient targets/caches, and returns the record. Callers should set
    //    player.changed = true and may show record.summary for a few seconds.
    //  - fatal: releases targets/caches and throws RenderFailure (.memory when
    //    caused by exhausted memory, .gpuFatal otherwise).
    // Renderer.draw calls this itself at entry, so an unpolled async error is
    // still thrown on the next draw. GameView also polls before paused-hold so
    // an error on the last frame is surfaced even while frozen.
    @discardableResult
    func pollGPUError() throws -> GPUErrorRecord? {
        gpuLock.lock()
        let pending=_pendingGPUError
        _pendingGPUError=nil
        gpuLock.unlock()
        guard let pending else { return nil }
        releaseForRecovery(drain: pending.severity == .recoverable)
        if pending.severity == .recoverable {
            gpuLock.lock(); _gpuRecoveries+=1; gpuLock.unlock()
            return pending
        }
        throw RenderFailure(renderKind(for:pending), "渲染中断：\(pending.summary)", detail: pending.detail, frame: pending.frame)
    }
    private func releaseForRecovery(drain:Bool) {
        if drain { drainPending() }
        idleTargets.removeAll(); idleUpscalers.removeAll()
        attachments=nil; upscaler=nil
        rooms.reset(); rooms.releaseStores()
        gpuLock.lock(); _retiredBytes=0; gpuLock.unlock()
    }
    // Call on the capture queue after interactive drawing is suspended
    // (GameView.photographing == true), or on main before an offscreen draw.
    // Waits for in-flight frames, then frees live targets, the MetalFX pair,
    // idle scale caches and indoor light caches so a large photo/export target
    // does not peak on top of them. Must not run concurrently with draw().
    func prepareOffscreenCapture() {
        drainPending()
        idleTargets.removeAll(); idleUpscalers.removeAll()
        attachments=nil; upscaler=nil
        rooms.reset(); rooms.releaseStores()
        gpuLock.lock(); _retiredBytes=0; gpuLock.unlock()
    }
    // Call on the main thread after a capture finishes, is cancelled or throws.
    // Frees the capture targets/caches; the next live draw rebuilds targets
    // (and sets player.changed = true, invalidating history).
    func finishOffscreenCapture() {
        drainPending()
        idleTargets.removeAll(); idleUpscalers.removeAll()
        attachments=nil; upscaler=nil
        rooms.reset(); rooms.releaseStores()
        gpuLock.lock(); _retiredBytes=0; gpuLock.unlock()
    }
    // Waits until every submitted frame has completed. Uses the same 3-slot
    // semaphore as draw(): acquiring all 3 slots means no frame is in flight;
    // releasing them immediately restores the budget.
    private func drainPending() {
        for _ in 0..<RenderBudget.stateSize { pending.wait() }
        for _ in 0..<RenderBudget.stateSize { pending.signal() }
    }
    private func retiredBytesNow() -> Int {
        gpuLock.lock(); let value=_retiredBytes; gpuLock.unlock(); return value
    }
    private func retire(_ bytes:Int) {
        guard bytes>0 else{return}
        gpuLock.lock()
        if _inFlight>0 { _retiredBytes+=bytes }
        gpuLock.unlock()
    }
    // Worst-case GPU bytes for this frame: current active set (or the set being
    // created), idle scale-cache objects, allocations retired but still
    // referenced by in-flight frames, indoor light caches and a caller-owned
    // offscreen output texture.
    private func memoryPeak(replacingTargets:Bool,targetSize:Int,allocateTargets:Bool,
                            replacingUpscaler:Bool,upscalerSize:Int,allocateUpscaler:Bool,
                            outputBytes:Int)->Int {
        let curT=attachments.map{RenderBudget.targetsBytes(width:$0.width,height:$0.height)} ?? 0
        let curU=upscaler?.estimatedBytes ?? 0
        let idleT=idleTargets.reduce(0){$0+RenderBudget.targetsBytes(width:$1.width,height:$1.height)}
        let idleU=idleUpscalers.reduce(0){$0+$1.estimatedBytes}
        let activeT=allocateTargets ? targetSize : (replacingTargets ? targetSize : curT)
        let activeU=allocateUpscaler ? upscalerSize : (replacingUpscaler ? upscalerSize : curU)
        var peak=activeT+activeU+outputBytes+rooms.allocatedBytes+retiredBytesNow()+idleT+idleU
        if replacingTargets { peak+=curT }
        if replacingUpscaler { peak+=curU }
        return peak
    }
    // Refuses or prepares allocations before any large MTLTexture/MTLBuffer is
    // created. Under pressure it first drops idle scale caches, then waits for
    // in-flight frames and releases the replaced targets and the optional room
    // cache. The remaining peak must fit in the GPU working-set limit.
    private func reserveGPUMemory(replacingTargets:Bool,targetSize:Int,allocateTargets:Bool,
                                  replacingUpscaler:Bool,upscalerSize:Int,allocateUpscaler:Bool,
                                  outputBytes:Int,width:Int,height:Int) throws {
        let limit=gpuLimitBytes
        func peak()->Int {
            memoryPeak(replacingTargets:replacingTargets,targetSize:targetSize,allocateTargets:allocateTargets,
                       replacingUpscaler:replacingUpscaler,upscalerSize:upscalerSize,allocateUpscaler:allocateUpscaler,
                       outputBytes:outputBytes)
        }
        var total=peak()
        if total>limit {
            idleTargets.removeAll(); idleUpscalers.removeAll()
            total=peak()
        }
        if total>limit {
            // In-flight frames still retain replaced targets; wait so they free.
            drainPending()
            if replacingTargets { attachments=nil }
            if replacingUpscaler { upscaler=nil }
            total=peak()
        }
        if total>limit {
            // The optional indoor light cache yields before render targets.
            rooms.releaseStores()
            total=peak()
        }
        guard total<=limit else {
            let detail="needs about \(RenderBudget.gib(total)) GiB, GPU working-set limit \(RenderBudget.gib(limit)) GiB (recommendedMaxWorkingSetSize=\(device.recommendedMaxWorkingSetSize) bytes, inFlight=\(_inFlight)); refused before allocating Metal render targets"
            throw RenderFailure(.memory,"显存预算不足，无法分配 \(width)×\(height) 渲染目标",detail:detail,frame:frame)
        }
    }
    // MARK: GPU error classification (completion handler + sync path)

    private static func gpuCodeName(_ code:Int)->String {
        switch MTLCommandBufferError.Code(rawValue: UInt(max(0,code))) {
        case .internal: return "internal"
        case .timeout: return "timeout"
        case .pageFault: return "pageFault"
        case .accessRevoked: return "accessRevoked"
        case .notPermitted: return "notPermitted"
        case .outOfMemory: return "outOfMemory"
        case .invalidResource: return "invalidResource"
        case .memoryless: return "memoryless"
        case .deviceRemoved: return "deviceRemoved"
        case .stackOverflow: return "stackOverflow"
        default: return "code\(code)"
        }
    }
    private static func gpuSummary(_ codeName:String)->String {
        switch codeName {
        case "outOfMemory","memoryless": return "显存不足"
        case "pageFault": return "GPU 显存访问越界"
        case "deviceRemoved": return "GPU 设备已断开"
        case "timeout": return "GPU 执行超时"
        case "accessRevoked": return "GPU 访问被系统回收"
        case "notPermitted": return "GPU 不可用"
        case "invalidResource": return "GPU 资源无效"
        case "stackOverflow": return "GPU 着色器栈溢出"
        case "internal": return "GPU 内部错误"
        default: return "GPU 执行错误"
        }
    }
    private static func gpuEncoderState(_ state:MTLCommandEncoderErrorState)->String {
        switch state {
        case .completed: return "completed"
        case .affected: return "affected"
        case .pending: return "pending"
        case .faulted: return "faulted"
        default: return "unknown"
        }
    }
    private static func gpuCode(_ injected:String)->(Int,String) {
        switch injected {
        case "oom","outofmemory": return (8,"outOfMemory")
        case "memoryless": return (10,"memoryless")
        case "timeout": return (2,"timeout")
        case "pagefault": return (3,"pageFault")
        case "deviceremoved": return (11,"deviceRemoved")
        case "invalidresource": return (9,"invalidResource")
        default: return (1,"internal")
        }
    }
    private func makeGPUErrorRecord(error:Error?,injected:String?,token:Int,frame:Int)->GPUErrorRecord {
        let code:Int
        let name:String
        var detail:String
        var stages:[String]
        var note:String?=nil
        if let injected {
            let mapped=Self.gpuCode(injected)
            code=mapped.0;name=mapped.1
            detail="injected \(injected) failure (CAPE_FAULT_GPU); no Metal command was actually faulted"
            stages=["Injected"]
            note="injected"
        }else{
            let ns=error.map{$0 as NSError}
            code=ns?.code ?? 1
            name=Self.gpuCodeName(code)
            detail=ns?.localizedDescription ?? "unknown Metal command-buffer error"
            if let reason=ns?.localizedFailureReason,!reason.isEmpty { detail+="; \(reason)" }
            stages=[]
            if let ns, let infos=ns.userInfo[MTLCommandBufferEncoderInfoErrorKey] as? [MTLCommandBufferEncoderInfo] {
                let all=infos.map{"\($0.label)[\(Self.gpuEncoderState($0.errorState))]"}
                let bad=infos.filter{$0.errorState == .faulted || $0.errorState == .affected || $0.errorState == .pending}
                    .map{"\($0.label)[\(Self.gpuEncoderState($0.errorState))]"}
                stages=bad.isEmpty ? all : bad
            }
            note=nil
        }
        var parts=["MTLCommandBufferError \(name) (code \(code))",detail]
        if !stages.isEmpty { parts.append("encoders: "+stages.joined(separator:" -> ")) }
        if let note { parts.append(note) }
        parts.append("frame \(frame) token \(token)")
        // Keep the words "out of memory" for FailureCopy/log classifiers.
        if name=="outOfMemory" || name=="memoryless" { parts.append("out of memory: GPU allocation failed") }
        return GPUErrorRecord(severity:.recoverable,code:code,codeName:name,
                              summary:Self.gpuSummary(name),detail:parts.joined(separator:"; "),
                              frame:frame,token:token,stages:stages)
    }
    private func renderKind(for record:GPUErrorRecord)->RenderFailureKind {
        record.codeName=="outOfMemory" || record.codeName=="memoryless" ? .memory : .gpuFatal
    }
    // Called from the command-buffer completion handler (any thread) or the
    // synchronous error path. Logs once with frame/token/encoder stages and
    // counts the failure; async failures are queued for the main thread. Three
    // consecutive out-of-memory failures escalate from recoverable to fatal so
    // a persistent shortage reaches the error page instead of looping.
    private func recordGPUError(error:Error?,injected:String?,token:Int,frame:Int,enqueue:Bool) {
        let base=makeGPUErrorRecord(error:error,injected:injected,token:token,frame:frame)
        let recoverable=base.codeName=="outOfMemory" || base.codeName=="memoryless"
        gpuLock.lock()
        _gpuErrors+=1
        _consecutiveGPUErrors = recoverable ? _consecutiveGPUErrors+1 : 0
        let severity:GPUErrorRecord.Severity = recoverable && _consecutiveGPUErrors<3 ? .recoverable : .fatal
        let record=GPUErrorRecord(severity:severity,code:base.code,codeName:base.codeName,
                                  summary:base.summary,detail:base.detail,frame:base.frame,
                                  token:base.token,stages:base.stages)
        _lastGPUError=record
        if enqueue {
            if let existing=_pendingGPUError {
                if existing.severity == .recoverable, record.severity == .fatal { _pendingGPUError=record }
            }else{
                _pendingGPUError=record
            }
        }
        let count=_gpuErrors
        gpuLock.unlock()
        NSLog("Metal error frame %d token %d [%d/%d]: %@",frame,token,count,severity == .recoverable ? 0:1,record.detail)
    }
    private func recordGPUSuccess() {
        gpuLock.lock(); _consecutiveGPUErrors=0; gpuLock.unlock()
    }
    private func finishSubmittedFrame() {
        gpuLock.lock()
        _inFlight=max(0,_inFlight-1)
        if _inFlight==0 { _retiredBytes=0 }
        gpuLock.unlock()
    }
    // Command-buffer/encoder creation failures with a clear stage name.
    private func resource<T>(_ value:T?,_ message:String,_ detail:String) throws ->T {
        guard let value else { throw RenderFailure(.resource,message,detail:detail,frame:frame) }
        return value
    }
    // One command buffer per frame. Encoder execution status (per-stage error
    // attribution) is enabled on sync/capture/photo paths and on request via
    // CAPE_METAL_ERROR_DETAIL=1; interactive frames keep the default descriptor
    // to avoid any overhead the option may add.
    private func makeFrameCommandBuffer(sync:Bool) throws -> MTLCommandBuffer {
        let buffer:MTLCommandBuffer?
        if sync || detailedGPUError {
            let descriptor=MTLCommandBufferDescriptor()
            descriptor.retainedReferences=true
            descriptor.errorOptions = .encoderExecutionStatus
            buffer=world.queue.makeCommandBuffer(descriptor:descriptor)
        }else{
            buffer=world.queue.makeCommandBuffer()
        }
        guard let buffer else {
            throw RenderFailure(.resource,"无法创建命令缓冲",
                                detail:"MTLCommandQueue.makeCommandBuffer returned nil (sync=\(sync), detailed=\(detailedGPUError))",frame:frame)
        }
        buffer.label="Frame \(frame)"
        return buffer
    }
    func draw(_ player:Player,_ dt:Float,to dst:MTLTexture,present:CAMetalDrawable?=nil,sync:Bool=false) throws ->Double {
        let probe=onFrame
        let probeEntry=probe == nil ? 0:CACurrentMediaTime()
        // Surface a completion-handler failure from an earlier frame before
        // doing new work. A recoverable out-of-memory error frees caches and
        // targets and continues with invalidated history; a fatal error throws
        // RenderFailure here (and is also thrown by GameView.poll before hold).
        if try pollGPUError() != nil { player.changed=true }
        let auto=supportsMetalFX && player.settings.dynamicScale && present != nil
        if !auto && scaling {adaptive.reset()}
        scaling=auto
        let plan=auto ? adaptive.request(width:dst.width,height:dst.height,quality:player.settings.quality,targetFPS:60):nil
        let scale=plan?.0 ?? (supportsMetalFX ? min(1,max(0.5,player.settings.renderScale)) : 1)
        let w=max(1,Int((Float(dst.width)*scale).rounded()))
        let h=max(1,Int((Float(dst.height)*scale).rounded()))
        // Memory preflight before creating Upscaler/Targets. Offscreen draws
        // (capture/photo) own a CPU-readable output texture whose shared storage
        // counts too; an interactive drawable is system-managed.
        let outputBytes = present == nil ? RenderBudget.outputBytes(width:dst.width,height:dst.height) : 0
        let needsUpscaler = w != dst.width || h != dst.height
        let upscalerSize = RenderBudget.metalFXBytes(inputWidth:w,inputHeight:h,outputWidth:dst.width,outputHeight:dst.height)
        let reusableUpscaler = upscaler.map{$0.input.width==w && $0.input.height==h
            && $0.outputWidth==dst.width && $0.outputHeight==dst.height} ?? false
        let replaceUpscaler = needsUpscaler && !reusableUpscaler
        let reuseIdleUpscaler = replaceUpscaler && idleUpscalers.contains{$0.input.width==w && $0.input.height==h
            && $0.outputWidth==dst.width && $0.outputHeight==dst.height}
        let replaceTargets = attachments?.width != w || attachments?.height != h
        let targetSize = RenderBudget.targetsBytes(width:w,height:h)
        let reuseIdleTargets = replaceTargets && w*h<=6_000_000 && idleTargets.contains{$0.width==w && $0.height==h}
        try reserveGPUMemory(replacingTargets:replaceTargets,targetSize:targetSize,
                             allocateTargets:replaceTargets && !reuseIdleTargets,
                             replacingUpscaler:replaceUpscaler,upscalerSize:upscalerSize,
                             allocateUpscaler:replaceUpscaler && !reuseIdleUpscaler,
                             outputBytes:outputBytes,width:w,height:h)
        if replaceUpscaler {
            let replacement:Upscaler
            if let index=idleUpscalers.firstIndex(where:{$0.input.width==w && $0.input.height==h
                && $0.outputWidth==dst.width && $0.outputHeight==dst.height}) {
                replacement=idleUpscalers.remove(at:index)
            }else{
                do { replacement=try Upscaler(device,inputWidth:w,inputHeight:h,outputWidth:dst.width,outputHeight:dst.height) }
                catch let failure as RenderFailure { throw failure }
                catch {
                    throw RenderFailure(.resource,"MetalFX 超分初始化失败（\(w)×\(h) → \(dst.width)×\(dst.height)）",
                                        detail:"Upscaler init failed: \(error.localizedDescription) [\(String(describing:error))]",frame:frame)
                }
            }
            if let old=upscaler, !retainUpscaler(old) { retire(old.estimatedBytes) }
            upscaler=replacement
        }else if !needsUpscaler, let old=upscaler {
            if !retainUpscaler(old) { retire(old.estimatedBytes) }
            upscaler=nil
        }
        if replaceTargets {
            let huge=w*h>6_000_000
            if huge {idleTargets.removeAll()}
            let replacement:Targets
            if w*h<=6_000_000,
               let index=idleTargets.firstIndex(where:{$0.width==w && $0.height==h}) {
                replacement=idleTargets.remove(at:index)
            }else{
                do { replacement=try Targets(device,w,h) }
                catch let failure as RenderFailure { throw failure }
                catch {
                    throw RenderFailure(.memory,"显存不足，无法分配 \(w)×\(h) 渲染目标",
                                        detail:"Targets allocation failed: \(error.localizedDescription) [\(String(describing:error))]",frame:frame)
                }
            }
            if let old=attachments {
                if !huge, retainTargets(old) {} else {
                    retire(RenderBudget.targetsBytes(width:old.width,height:old.height))
                }
            }
            attachments=replacement
            player.changed=true
        }
        guard let t=attachments else{throw RenderFailure(.resource,"缺少渲染目标",detail:"Renderer.attachments is nil after allocation",frame:frame)}
        let waitStart=probe == nil ? 0:CACurrentMediaTime()
        pending.wait()
        let encodeStart=probe == nil ? 0:CACurrentMediaTime()
        let pendingWaitMs=probe == nil ? 0:(encodeStart-waitStart)*1000
        var submitted=false
        defer{if !submitted{rooms.reset();pending.signal();player.changed=true}}
        let cmd = try makeFrameCommandBuffer(sync: sync)
        var f=player.frame(width:w,height:h,count:frame,previous:previous,history:frame>0,dt:dt,lightCount:world.config.lights.count,tripod:present==nil && sync && dt==0)
        // Give the optional room cache only what is left after targets,
        // MetalFX, offscreen output, retired allocations and idle scale caches.
        let idleBytes=idleTargets.reduce(0){$0+RenderBudget.targetsBytes(width:$1.width,height:$1.height)}
            + idleUpscalers.reduce(0){$0+$1.estimatedBytes}
        let roomBudget=max(0,gpuLimitBytes - targetSize - (upscaler?.estimatedBytes ?? 0)
            - outputBytes - retiredBytesNow() - idleBytes)
        rooms.prepare(&f,budgetBytes:roomBudget)
        let offset=(frame%3)*1024
        let memory=frames.contents().advanced(by:offset)
        let size=MemoryLayout<FrameData>.stride
        memory.copyMemory(from:&f,byteCount:size)
        player.wakes.withUnsafeBytes{mem in memory.advanced(by:size).copyMemory(from:mem.baseAddress!,byteCount:mem.count)}
        let radius:Float=(f.lens.y>=1.5 || f.optics.w>0.5) ? 0:5
        // 015: Visibility only needs the camera and non-vegetation rigs (door
        // poses); it does not read Forest's panels, so it can run before
        // forest.prepare. StillView must stay after forest.prepare because its
        // `covered` panel test reads the panels prepared for this camera.
        let gateRigs=world.rigs(f.door)
        visibility.update(f,gateRigs)
        let receivers=visibility.anyVisible || visibility.anyWaterVisible(f)
        let secondary:Forest.SecondaryContribution =
            ProcessInfo.processInfo.environment["CAPE_NO_SECONDARY_CULL"]=="1"
            ? .all
            : .init(main:receivers,glass:receivers,water:receivers,shadows:receivers)
        world.forest.prepare(f,radius,contribution:secondary)
        let rigs=world.rigs(f.door)
        still.prepare(f,rigs,wakes:player.wakes)
        try world.bendLeaves(cmd,sway,frames:frames,offset:offset)
        try world.refitTrees(cmd)
        try world.updateTrees(cmd,rigs,frame)
        let rings=try rain.rings(cmd,frames:frames,offset:offset,needsRings:still.needsRings)
        var calls=0,triangles=0
        // Validated cull runs cover [0,count) contiguously with triangle counts.
        // Any missing or malformed metadata falls back to the old double-sided
        // draw; CAPE_CULL=0 forces the same fallback for A/B testing.
        func cullPlan(_ item:Batch)->[CullRun]? {
            guard cullEnabled,let runs=item.cullRuns,!runs.isEmpty,
                  (1...3).contains(item.family),runs[0].first==0 else{return nil}
            var next=0
            for run in runs {
                guard run.count>0,run.count%3==0,run.first==next else{return nil}
                next+=run.count
            }
            return next==item.count ? runs:nil
        }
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
            let e=try resource(cmd.makeRenderCommandEncoder(descriptor:pass),
                               "无法创建光栅编码器", "makeRenderCommandEncoder(\(clear ? "glass" : "surfaces")) returned nil")
            e.label=clear ? "Laminated glass":"Surfaces"
            e.setRenderPipelineState(clear ? glass:paint);e.setDepthStencilState(depth)
            e.setCullMode(.none)
            e.setVertexBuffer(frames,offset:offset,index:0)
            e.setFragmentBuffer(frames,offset:offset,index:0)
            e.setVertexBuffer(world.vertices,offset:0,index:1)
            e.setVertexBuffer(world.wind,offset:0,index:3)
            e.setVertexBuffer(world.forest.leafRisk,offset:0,index:4)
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
                    e.setCullMode(.none)
                    continue
                }
                if let runs=cullPlan(item) {
                    for run in runs {
                        e.setCullMode(run.back ? .back : .none)
                        if sync {calls+=1;triangles+=run.count/3}
                        e.drawIndexedPrimitives(type:.triangle,indexCount:run.count,indexType:.uint32,
                                                indexBuffer:world.indices,indexBufferOffset:(item.first+run.first)*4)
                    }
                    e.setCullMode(.none)
                }else{
                    e.setCullMode(.none)
                    if sync {calls+=1;triangles+=item.count/3}
                    e.drawIndexedPrimitives(type:.triangle,indexCount:item.count,indexType:.uint32,indexBuffer:world.indices,indexBufferOffset:item.first*4)
                }
            }
            if !clear {
                e.setCullMode(.none)
                world.forest.draw(e,world.indices,safe:paintLeafSafe,cut:paintLeafCut)
            }
            e.endEncoding()
        }
        func compute(_ state:MTLComputePipelineState,_ images:[MTLTexture]) throws {
            let e=try resource(cmd.makeComputeCommandEncoder(),
                               "无法创建计算编码器", "makeComputeCommandEncoder returned nil")
            e.label = state===gather ? "Gather light paths" : state===illumination ? "Illuminate" : "Compute"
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
                let e=try resource(cmd.makeComputeCommandEncoder(),
                                   "无法创建间接光过滤编码器", "makeComputeCommandEncoder returned nil")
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
            let e=try resource(cmd.makeComputeCommandEncoder(),
                               "无法创建计算编码器", "makeComputeCommandEncoder returned nil")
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
        let mip=try resource(cmd.makeBlitCommandEncoder(),
                             "无法创建光学 blit 编码器", "makeBlitCommandEncoder returned nil")
        mip.generateMipmaps(for:t.halation)
        mip.endEncoding()
        try optical(develop,"Sensor response",[current,t.halation,upscaler?.input ?? dst])
        if let upscaler {
            do {
                try upscaler.magnify(cmd,to:dst)
                try upscaler.copy(cmd,to:dst)
            }
            catch let failure as RenderFailure { throw failure }
            catch {
                throw RenderFailure(.resource,"MetalFX 超分编码失败",
                                    detail:"Upscaler encode failed: \(error.localizedDescription) [\(String(describing:error))]",frame:frame)
            }
        }
        if let present {cmd.present(present)}
        let token=frame
        let submittedFrame=frame
        let observer=probe
        let submitTime=CACurrentMediaTime()
        let encodeMs=observer == nil ? 0:max(0,(submitTime-probeEntry)*1000-pendingWaitMs)
        let injectedFault=(faultGPU != nil && submittedFrame==faultFrame) ? faultGPU : nil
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
            var submittedEvent=FrameEvent(phase:.submitted,token:token,submitTime:submitTime,
                                          pendingWaitMs:pendingWaitMs,encodeMs:encodeMs)
            submittedEvent.diagnostics=diagnostics
            observer(submittedEvent)
        }
        let finished=pending
        let controller=adaptive
        let syncFrame=sync
        cmd.addCompletedHandler { [weak self] b in
            if let plan {controller.record((b.gpuEndTime-b.gpuStartTime)*1000,for:plan.1)}
            let failure=b.error
            let faulted=failure != nil || injectedFault != nil
            if let self {
                if faulted {
                    self.recordGPUError(error:failure,injected:injectedFault,token:token,
                                        frame:submittedFrame,enqueue:!syncFrame)
                }else{
                    self.recordGPUSuccess()
                }
                self.finishSubmittedFrame()
            }
            if let observer {
                observer(FrameEvent(phase:.completed,token:token,gpuStart:b.gpuStartTime,
                                    gpuEnd:b.gpuEndTime,failed:faulted))
            }
            finished.signal()
        }
        gpuLock.lock(); _inFlight+=1; gpuLock.unlock()
        cmd.commit()
        submitted=true
        previous=f.viewProj
        frame+=1
        if sync {
            cmd.waitUntilCompleted()
            if let error=cmd.error {
                player.changed=true
                rooms.reset(); rooms.allowRetry()
                let record=makeGPUErrorRecord(error:error,injected:nil,token:token,frame:submittedFrame)
                throw RenderFailure(renderKind(for:record),"渲染失败：\(record.summary)",detail:record.detail,frame:submittedFrame)
            }
            if let injectedFault {
                player.changed=true
                rooms.reset(); rooms.allowRetry()
                let record=makeGPUErrorRecord(error:nil,injected:injectedFault,token:token,frame:submittedFrame)
                throw RenderFailure(renderKind(for:record),"渲染失败：\(record.summary)",detail:record.detail,frame:submittedFrame)
            }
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
