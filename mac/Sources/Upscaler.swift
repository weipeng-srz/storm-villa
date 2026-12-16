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

    func encode(_ cmd: MTLCommandBuffer, to output: MTLTexture) throws {
        guard output.width == outputWidth, output.height == outputHeight,
              output.textureType == .type2D, output.pixelFormat == scaled.pixelFormat,
              !output.isFramebufferOnly, output.device === input.device, cmd.device === input.device else {
            throw Failure("Incompatible MetalFX display texture")
        }
        scaler.colorTexture = input
        scaler.inputContentWidth = input.width
        scaler.inputContentHeight = input.height
        scaler.outputTexture = scaled
        scaler.encode(commandBuffer: cmd)

        // MetalFX requires private output storage. A drawable or a shared
        // capture texture only needs to accept the final level-zero copy.
        let blit = try checked(cmd.makeBlitCommandEncoder(), "MetalFX display copy")
        blit.label = "MetalFX display copy"
        blit.copy(from: scaled, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(),
                  sourceSize: MTLSize(width: outputWidth, height: outputHeight, depth: 1),
                  to: output, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin())
        blit.endEncoding()
    }
}

// Driven by completed GPU intervals, never by AppKit vsync or CPU input time.
// A slow camera cut must not keep reallocating the history and render targets.
final class AdaptiveScale: @unchecked Sendable {
    private let lock=NSLock()
    private var epoch=0
    private var scale:Float=1
    private var average=0.0, samples=0, slow=0, fast=0
    private var key:SIMD3<Int>?
    private let steps:[Float]=[0.5,0.5625,0.625,0.6875,0.75,0.8125,0.875,0.9375,1]
    func reset(){
        lock.lock();defer{lock.unlock()}
        epoch+=1;key=nil;average=0;samples=0;slow=0;fast=0
    }
    func request(width:Int,height:Int,quality:Int)->(Float,Int) {
        lock.lock();defer{lock.unlock()}
        let next=SIMD3(width,height,quality)
        if key != next {
            epoch+=1;key=next
            scale=quality==0 ? 0.8125:1
            samples=0;slow=0;fast=0;average=0
        }
        return (scale,epoch)
    }
    func record(_ ms:Double,for token:Int){
        guard ms>0,ms.isFinite else{return}
        lock.lock();defer{lock.unlock()}
        guard token==epoch,let key else{return}
        samples+=1
        if samples<7 {return}
        let observed=min(ms,100)
        average=average==0 ? observed:average*0.93+observed*0.07
        let budget=key.z>1 ? 1000.0/30:1000.0/60
        slow=average>budget*1.035 ? slow+1:0
        fast=average<budget*0.72 ? fast+1:0
        let floor:Float=[0.5,0.625,0.75,0.875][key.z]
        var next=scale
        if slow>=26,scale>floor {
            let target=scale*Float(sqrt(budget*0.925/average))
            next=max(floor,steps.last(where:{$0<=target}) ?? floor)
        }else if fast>=105,let higher=steps.first(where:{$0>scale}){
            next=higher
        }
        guard scale != next else{return}
        scale=next;epoch+=1;average=0;samples=0;slow=0;fast=0
    }
}
