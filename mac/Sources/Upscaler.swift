import Metal
import MetalFX

// One instance per render/display size pair and upscale mode.
//
// Spatial: `develop` has already tone mapped and encoded the display image;
// MetalFX spatial scales a bgra8Unorm input into `scaled` and `copy` blits it
// to the drawable. This is the default path and keeps the original behaviour.
//
// Temporal (032): `film` writes linear HDR into `t.exposed`; the renderer skips
// the custom history pass and calls `prepare` + `magnify` so MetalFX temporal
// reconstructs the image from colour, depth, unjittered motion vectors and the
// subpixel jitter. The output is linear rgba16Float at the output resolution;
// `luminous`/`develop` then run at output resolution into `display`, and `copy`
// blits `display` to the drawable. The two paths never accumulate history twice.
final class Upscaler {
    enum Mode { case spatial, temporal }

    let mode: Mode
    let inputWidth, inputHeight: Int
    let outputWidth, outputHeight: Int
    // Spatial: display-referred MetalFX sensor (written by Film.develop).
    // Temporal: unused 1x1 placeholder so existing callers that inspect
    // `input.width/height` stay source-compatible while Renderer migrates to
    // `inputWidth/inputHeight` for cache matching.
    let input: MTLTexture
    // Spatial: bgra8 display-referred MetalFX output.
    // Temporal: rgba16Float linear HDR MetalFX output at display resolution.
    let scaled: MTLTexture
    // Temporal only: display-referred output of develop at display resolution.
    let display: MTLTexture?
    // Temporal only: half-display-resolution highlight stack (mipmapped).
    let halation: MTLTexture?

    private let scaler: MTLFXSpatialScaler?
    private let temporalScaler: MTLFXTemporalScaler?
    // Per-frame temporal inputs, set by Renderer through prepare().
    private var colorInput: MTLTexture?
    private var depthInput: MTLTexture?
    private var motionInput: MTLTexture?
    private var jitterX: Float = 0
    private var jitterY: Float = 0
    private var resetHistory = true
    private let device: MTLDevice

    static func supported(_ device: MTLDevice) -> Bool {
        supported(device, .spatial)
    }
    static func supported(_ device: MTLDevice, _ mode: Mode) -> Bool {
        switch mode {
        case .spatial: return MTLFXSpatialScalerDescriptor.supportsDevice(device)
        case .temporal: return MTLFXTemporalScalerDescriptor.supportsDevice(device)
        }
    }

    var estimatedBytes: Int {
        let inPx = inputWidth * inputHeight
        let outPx = outputWidth * outputHeight
        switch mode {
        case .spatial:
            return inPx * 4 + outPx * 4
        case .temporal:
            // rgba16F MetalFX output + bgra8 display + half-resolution mipmapped
            // halation stack. MetalFX's internal history is not exposed by the
            // API and is not counted here (same convention as Capture.swift).
            return outPx * 8 + outPx * 4 + Int(Double(outPx) * 0.5 * 8 * 1.33)
        }
    }

    init(_ gpu: MTLDevice, inputWidth: Int, inputHeight: Int, outputWidth: Int, outputHeight: Int,
         mode: Mode = .spatial) throws {
        guard inputWidth > 0, inputHeight > 0, outputWidth >= inputWidth, outputHeight >= inputHeight else {
            throw Failure("Invalid MetalFX dimensions")
        }
        self.mode = mode
        self.inputWidth = inputWidth
        self.inputHeight = inputHeight
        self.outputWidth = outputWidth
        self.outputHeight = outputHeight
        self.device = gpu
        switch mode {
        case .spatial:
            guard Self.supported(gpu, .spatial) else { throw Failure("MetalFX spatial scaling unavailable") }
            let desc = MTLFXSpatialScalerDescriptor()
            desc.inputWidth = inputWidth
            desc.inputHeight = inputHeight
            desc.outputWidth = outputWidth
            desc.outputHeight = outputHeight
            desc.colorTextureFormat = .bgra8Unorm
            desc.outputTextureFormat = .bgra8Unorm
            // Film.develop has already tone mapped and encoded the display image.
            desc.colorProcessingMode = .perceptual
            let effect = try checked(desc.makeSpatialScaler(device: gpu), "MetalFX spatial scaler")
            scaler = effect
            temporalScaler = nil
            input = try texture(gpu, inputWidth, inputHeight, .bgra8Unorm, "MetalFX sensor",
                                usage: effect.colorTextureUsage.union(.shaderWrite))
            scaled = try texture(gpu, outputWidth, outputHeight, .bgra8Unorm, "MetalFX display",
                                 usage: effect.outputTextureUsage)
            display = nil
            halation = nil
        case .temporal:
            guard Self.supported(gpu, .temporal) else { throw Failure("MetalFX temporal scaling unavailable") }
            let desc = MTLFXTemporalScalerDescriptor()
            desc.inputWidth = inputWidth
            desc.inputHeight = inputHeight
            desc.outputWidth = outputWidth
            desc.outputHeight = outputHeight
            // Film writes linear HDR with the depth in alpha; MetalFX ignores
            // colour alpha (verified on M4: alpha 1/0/-1/0.5 give equal output).
            desc.colorTextureFormat = .rgba16Float
            desc.depthTextureFormat = .depth32Float
            desc.motionTextureFormat = .rg16Float
            desc.outputTextureFormat = .rgba16Float
            // Compile in the background after creation; the renderer warms the
            // first frames so a late switch does not stall an interactive frame.
            desc.requiresSynchronousInitialization = false
            guard let effect = desc.makeTemporalScaler(device: gpu) else {
                throw Failure("MetalFX temporal scaler unavailable")
            }
            temporalScaler = effect
            scaler = nil
            input = try texture(gpu, 1, 1, .bgra8Unorm, "MetalFX temporal placeholder", usage: [.shaderRead])
            scaled = try texture(gpu, outputWidth, outputHeight, .rgba16Float, "MetalFX temporal output",
                                 usage: effect.outputTextureUsage)
            display = try texture(gpu, outputWidth, outputHeight, .bgra8Unorm, "MetalFX temporal display",
                                  usage: [.shaderRead, .shaderWrite])
            let half = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float,
                                                                width: (outputWidth + 1) / 2,
                                                                height: (outputHeight + 1) / 2,
                                                                mipmapped: true)
            half.usage = [.shaderRead, .shaderWrite]
            half.storageMode = .private
            half.hazardTrackingMode = .tracked
            guard let highlight = gpu.makeTexture(descriptor: half) else {
                throw Failure("MetalFX temporal halation allocation failed")
            }
            highlight.label = "Temporal highlight stack"
            halation = highlight
        }
    }

    // Per-frame temporal inputs. `motion` is the resolved unjittered motion
    // texture at input resolution; `jitter` is the screen-space sample offset
    // (-jit.x, +jit.y) in render pixels; `reset` invalidates MetalFX history on
    // the same frames that the custom history pass would reset (first frame,
    // cut, projection cut, resize).
    func prepare(color: MTLTexture, depth: MTLTexture, motion: MTLTexture,
                 jitter: SIMD2<Float>, reset: Bool) throws {
        guard mode == .temporal, let temporalScaler else { return }
        guard color.width == inputWidth, color.height == inputHeight, color.pixelFormat == .rgba16Float,
              depth.width == inputWidth, depth.height == inputHeight, depth.pixelFormat == .depth32Float,
              motion.width == inputWidth, motion.height == inputHeight, motion.pixelFormat == .rg16Float,
              color.device === device, depth.device === device, motion.device === device else {
            throw Failure("Incompatible MetalFX temporal inputs")
        }
        colorInput = color
        depthInput = depth
        motionInput = motion
        jitterX = jitter.x.isFinite ? jitter.x : 0
        jitterY = jitter.y.isFinite ? jitter.y : 0
        resetHistory = reset
        temporalScaler.isDepthReversed = true
        temporalScaler.preExposure = 1
    }

    func validate(_ device: MTLDevice, _ output: MTLTexture, format: MTLPixelFormat?) throws {
        guard output.width == outputWidth, output.height == outputHeight,
              output.textureType == .type2D, !output.isFramebufferOnly,
              output.device === self.device, device === self.device,
              format == nil || output.pixelFormat == format else {
            throw Failure("Incompatible MetalFX display texture")
        }
    }

    // The MetalFX filter and the final level-zero copy are separate calls so
    // the stage diagnostic can time MetalFX and the display copy independently.
    func magnify(_ cmd: MTLCommandBuffer, to output: MTLTexture) throws {
        switch mode {
        case .spatial:
            guard let scaler else { throw Failure("MetalFX spatial scaler missing") }
            try validate(cmd.device, output, format: scaled.pixelFormat)
            scaler.colorTexture = input
            scaler.inputContentWidth = input.width
            scaler.inputContentHeight = input.height
            scaler.outputTexture = scaled
            scaler.encode(commandBuffer: cmd)
        case .temporal:
            guard let temporalScaler, let color = colorInput, let depth = depthInput,
                  let motion = motionInput else {
                throw Failure("MetalFX temporal inputs were not prepared")
            }
            try validate(cmd.device, output, format: nil)
            temporalScaler.colorTexture = color
            temporalScaler.depthTexture = depth
            temporalScaler.motionTexture = motion
            temporalScaler.outputTexture = scaled
            temporalScaler.inputContentWidth = inputWidth
            temporalScaler.inputContentHeight = inputHeight
            // Motion is stored directly in render pixels (x right, y down).
            temporalScaler.motionVectorScaleX = 1
            temporalScaler.motionVectorScaleY = 1
            temporalScaler.jitterOffsetX = jitterX
            temporalScaler.jitterOffsetY = jitterY
            temporalScaler.reset = resetHistory
            temporalScaler.encode(commandBuffer: cmd)
        }
    }

    func copy(_ cmd: MTLCommandBuffer, to output: MTLTexture) throws {
        let source: MTLTexture
        switch mode {
        case .spatial:
            source = scaled
        case .temporal:
            guard let display else { throw Failure("MetalFX temporal display missing") }
            source = display
        }
        try validate(cmd.device, output, format: source.pixelFormat)
        // MetalFX and the temporal display target use private storage. A
        // drawable or a shared capture texture only needs the level-zero copy.
        let blit = try checked(cmd.makeBlitCommandEncoder(), "MetalFX display copy")
        blit.label = "MetalFX display copy"
        blit.copy(from: source, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(),
                  sourceSize: MTLSize(width: outputWidth, height: outputHeight, depth: 1),
                  to: output, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin())
        blit.endEncoding()
    }

    func encode(_ cmd: MTLCommandBuffer, to output: MTLTexture) throws {
        try magnify(cmd, to: output)
        try copy(cmd, to: output)
    }
}

// Driven by completed GPU intervals, never by AppKit vsync or CPU input time.
// A slow camera cut must not keep reallocating the history and render targets.
// The target frame rate is explicit and separate from the quality tier: the
// tier chooses only the initial scale and the floor. Before lowering pixels,
// the controller compares measured GPU cost at two scales to estimate the
// fixed (geometry/update) share; when a lower scale would buy almost nothing
// it stops reducing resolution instead of oscillating, leaving the remaining
// cost to whatever non-pixel work the caller can defer. Each accepted change
// moves one step, and an up-step needs a longer, clearly cheap window.
final class AdaptiveScale: @unchecked Sendable {
    private let lock=NSLock()
    private var epoch=0
    private var scale:Float=1
    private var average=0.0, samples=0, slow=0, fast=0
    private var targetFPS=60.0
    private var key:SIMD3<Int>?
    private var previousScale:Float?
    private var previousAverage:Double?
    private var geometryBound=false
    private var geometryBaseline=0.0
    private let steps:[Float]=[0.5,0.5625,0.625,0.6875,0.75,0.8125,0.875,0.9375,1]
    func reset(){
        lock.lock();defer{lock.unlock()}
        epoch+=1;key=nil;average=0;samples=0;slow=0;fast=0
        previousScale=nil;previousAverage=nil;geometryBound=false;geometryBaseline=0
    }
    // `targetFPS` is independent of `quality`; quality only picks the initial
    // scale and the floor. Callers that omit it keep the older tier defaults.
    func request(width:Int,height:Int,quality:Int,targetFPS:Double?=nil)->(Float,Int) {
        lock.lock();defer{lock.unlock()}
        let next=SIMD3(width,height,quality)
        self.targetFPS=max(1,targetFPS ?? (quality>1 ? 30:60))
        if key != next {
            epoch+=1;key=next
            scale=quality==0 ? 0.8125:1
            samples=0;slow=0;fast=0;average=0
            previousScale=nil;previousAverage=nil;geometryBound=false;geometryBaseline=0
        }
        return (scale,epoch)
    }
    var isGeometryBound:Bool {
        lock.lock();defer{lock.unlock()}
        return geometryBound
    }
    func record(_ ms:Double,for token:Int){
        guard ms>0,ms.isFinite else{return}
        lock.lock();defer{lock.unlock()}
        guard token==epoch,let key else{return}
        samples+=1
        if samples<7 {return}
        let observed=min(ms,200)
        average=average==0 ? observed:average*0.93+observed*0.07
        let budget=1000.0/max(1.0,targetFPS)
        let floor:Float=[0.5,0.625,0.75,0.875][key.z]
        slow=average>budget*1.035 ? slow+1:0
        fast=average<budget*0.72 ? fast+1:0
        var next=scale
        if slow>=26,scale>floor,let candidate=steps.last(where:{$0<scale && $0>=floor}) {
            var allow=true
            if geometryBound {
                // Once a down-step failed to buy measurable time, keep the
                // resolution until the GPU cost changes materially or the
                // scene becomes clearly cheap. This is what stops repetitive
                // resolution drops when geometry/updates dominate.
                if average < geometryBaseline*1.25 {
                    slow=0
                    allow=false
                }else{
                    geometryBound=false
                }
            }
            if allow,let ps=previousScale,let pa=previousAverage,ps != scale,pa>0,average>0 {
                // GPU(s) ~= fixed + pixel * s^2. Two measured scales give the
                // fixed share; if the next step would not measurably reduce
                // GPU time, the frame is geometry-bound: keep the resolution.
                let s0=Double(ps*ps),s1=Double(scale*scale),s2=Double(candidate*candidate)
                let denom=s1-s0
                let pixel=denom != 0 ? (average-pa)/denom : 0
                let fixed=max(0,average-pixel*s1)
                let predicted=fixed+pixel*s2
                let gain=average-predicted
                if pixel<=0 || gain<max(1.0,average*0.06) {
                    geometryBound=true
                    geometryBaseline=average
                    slow=0
                    allow=false
                }
            }
            if allow {
                geometryBound=false
                next=candidate
            }
        }else if fast>=105,let higher=steps.first(where:{$0>scale}){
            geometryBound=false
            geometryBaseline=0
            next=higher
        }
        guard scale != next else{return}
        previousScale=scale
        previousAverage=average
        geometryBound=false;geometryBaseline=0
        scale=next;epoch+=1;average=0;samples=0;slow=0;fast=0
    }
}
