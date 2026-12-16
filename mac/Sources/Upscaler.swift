import Metal
import MetalFX

// One instance per render/display size pair. The renderer submits on one
// tracked queue, so the same private surfaces can be reused across frames.
final class Upscaler {
    let input: MTLTexture
    private let scaler: MTLFXSpatialScaler
    private let scaled: MTLTexture
    var outputWidth: Int { scaled.width }
    var outputHeight: Int { scaled.height }
    var estimatedBytes: Int { input.width*input.height*4 + scaled.width*scaled.height*4 }

    static func supported(_ device: MTLDevice) -> Bool {
        MTLFXSpatialScalerDescriptor.supportsDevice(device)
    }

    init(_ gpu: MTLDevice, inputWidth: Int, inputHeight: Int, outputWidth: Int, outputHeight: Int) throws {
        guard Self.supported(gpu) else { throw Failure("MetalFX spatial scaling unavailable") }
        guard inputWidth > 0, inputHeight > 0, outputWidth >= inputWidth, outputHeight >= inputHeight else {
            throw Failure("Invalid MetalFX dimensions")
        }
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
        input = try texture(gpu, inputWidth, inputHeight, .bgra8Unorm, "MetalFX sensor",
                            usage: effect.colorTextureUsage.union(.shaderWrite))
        scaled = try texture(gpu, outputWidth, outputHeight, .bgra8Unorm, "MetalFX display",
                             usage: effect.outputTextureUsage)
    }

    private func validate(_ device: MTLDevice, _ output: MTLTexture) throws {
        guard output.width == outputWidth, output.height == outputHeight,
              output.textureType == .type2D, output.pixelFormat == scaled.pixelFormat,
              !output.isFramebufferOnly, output.device === input.device, device === input.device else {
            throw Failure("Incompatible MetalFX display texture")
        }
    }

    // The spatial filter and the final level-zero copy are separate calls so
    // the stage diagnostic can time MetalFX and the display copy independently.
    func magnify(_ cmd: MTLCommandBuffer, to output: MTLTexture) throws {
        try validate(cmd.device, output)
        scaler.colorTexture = input
        scaler.inputContentWidth = input.width
        scaler.inputContentHeight = input.height
        scaler.outputTexture = scaled
        scaler.encode(commandBuffer: cmd)
    }

    func copy(_ cmd: MTLCommandBuffer, to output: MTLTexture) throws {
        try validate(cmd.device, output)
        // MetalFX requires private output storage. A drawable or a shared
        // capture texture only needs to accept the final level-zero copy.
        let blit = try checked(cmd.makeBlitCommandEncoder(), "MetalFX display copy")
        blit.label = "MetalFX display copy"
        blit.copy(from: scaled, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(),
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
