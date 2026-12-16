import Foundation
import MetalKit
import simd

typealias Vec3 = SIMD3<Float>
typealias Vec4 = SIMD4<Float>
typealias UVec = SIMD4<UInt32>
typealias Mat4 = simd_float4x4
let I4 = matrix_identity_float4x4
let commandArgs = CommandLine.arguments
// Matches Pipeline.metal's 16-byte WindPoint: packed_float3 position, uint normal.
private struct WindPoint {
    var x: Float
    var y: Float
    var z: Float
    var normal: UInt32
}
struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ detail: String) { description = detail }
}
func checked<T>(_ value: T?, _ desc: String) throws -> T {
    guard let v = value else { throw Failure(desc) }
    return v
}
func translated(_ x: Float,_ y: Float,_ z: Float) -> Mat4 {
    var m = I4; m.columns.3 = Vec4(x,y,z,1); return m
}
// P2-022 metadata: a batch's indices may be grouped into draw runs that are
// either single-sided closed solids or double-sided surfaces. `first` and
// `count` are relative to the batch's own index range. Older manifests omit
// the field; an absent run list means the whole batch keeps two-sided drawing.
struct CullRun: Decodable {
    let first, count: Int
    let back: Bool
}
// P2-019 metadata: an optional compact (32-byte) wind-deformation input
// stream over the vegetation leaf span. When absent, the original 48-byte
// vertex stream drives the original bend kernel.
struct WindStream: Decodable {
    let file: String
    let stride, first, count, version: Int
}
struct Batch: Decodable {
    let name: String
    let family, rig: Int
    let clear: Bool
    let first, count, base: Int
    let lo, hi: [Float]
    let cull: Int?
    let cullRuns: [CullRun]?
    // 023: room index into HousePlan.rooms; nil/negative means shared
    // structure (walls, glass, paving, foliage, water) that is always drawn.
    let room: Int?
    var solid: Bool { !clear && family != 8 && family != 9 }
    var minP: Vec3 { Vec3(lo[0],lo[1],lo[2]) }
    var maxP: Vec3 { Vec3(hi[0],hi[1],hi[2]) }
}
struct Place: Decodable { let name: String }
struct Manifest: Decodable {
    let stride,nv,ni: Int
    let groups: [Batch]
    let lights: [[Float]]
    let assets: [String]
    let locations: [Place]
    let wind: WindStream?
    // 023: room/opening table from plan.js housePlan(); absent in older scene
    // files, in which case Visibility draws every batch.
    let house: HousePlan?
}
struct Rig {
    var matrix=I4
    var index=UVec.zero
}
final class World {
    let device: MTLDevice
    let queue: MTLCommandQueue
    let path: URL
    let config: Manifest
    let vertices, indices, lights, lightGrid, rainSeeds, splashes, eaves: MTLBuffer
    var maps: [String:MTLTexture] = [:]
    var geometries: [MTLAccelerationStructure] = []
    var rigOffsets: [UInt32] = []
    let acceleration: MTLAccelerationStructure
    // Keep each planting zone in a refittable tree. The static rooms
    // and the door panels never rebuild when the crown bends in a gust.
    static let vegetation=5
    let wind:MTLBuffer
    let leafSpan:Range<Int>
    // 019 compact deformation stream over leafSpan; nil uses the 48-byte
    // MeshVertex stream. `usesPackedWind` and `windKernelName` follow it.
    private let windInput:MTLBuffer?
    private let windBase:UInt32
    let forest:Forest
    private var canopy=[MTLPrimitiveAccelerationStructureDescriptor]()
    private var refitOffsets=[Int]()
    private let scratch: MTLBuffer
    private let instanceData: MTLBuffer
    private let descriptor=MTLInstanceAccelerationStructureDescriptor()
    private var pose = [Mat4]()
    var revision=0
    // Renderer chooses the bend kernel through this name. The compact stream
    // (P2-019) is enabled from the manifest and memory guard in init; absent
    // manifests or CAPE_WIND_LEGACY=1 keep the original 48-byte kernel.
    private(set) var usesPackedWind=false
    var windKernelName:String { usesPackedWind ? "bendLeavesPacked":"bendLeaves" }

    init(_ gpu:MTLDevice,path:URL) throws {
        device=gpu; self.path=path
        let cmd = try checked(gpu.makeCommandQueue(),"Command queue unavailable")
        queue=cmd
        // Resource content validation runs before any buffer is allocated or
        // addressed: decode failures, overflowing/negative ranges, short lo/hi
        // or light rows and out-of-range indices become reportable errors
        // (HUD / non-zero --smoke/--capture exit) instead of traps or OOB reads.
        let manifest = try AssetCatalog.loadManifest(at:path)
        config=manifest
        func load(_ file:String,_ size:Int?=nil) throws -> MTLBuffer {
            let d = try Data(contentsOf:path.appendingPathComponent(file),options:.mappedIfSafe)
            if let size, size != d.count {throw Failure("Unexpected byte length "+file)}
            let b = try checked(d.withUnsafeBytes { ptr in
                gpu.makeBuffer(bytes:ptr.baseAddress!,length:d.count,options:.storageModeShared)
            },"Could not create "+file)
            b.label=file
            return b
        }
        vertices=try load("vertices.dat",manifest.stride*manifest.nv)
        indices=try load("triangles.dat",4*manifest.ni)
        lightGrid=try load("light-grid.u16",27*10*36*16*2)
        rainSeeds=try load("rainSeeds.f32")
        splashes=try load("splashes.f32")
        eaves=try load("eaves.f32")
        let illumination = manifest.lights.flatMap{$0}
        lights=try checked(gpu.makeBuffer(bytes:illumination,length:illumination.count*4,options:.storageModeShared),"Lights")
        maps=try AssetCatalog.loadTextures(device:gpu,at:path,names:manifest.assets)
        let skyField=MTLTextureDescriptor()
        skyField.textureType = .type3D; skyField.pixelFormat = .r8Unorm
        skyField.width=96; skyField.height=96; skyField.depth=96; skyField.storageMode = .shared
        let field=try checked(gpu.makeTexture(descriptor:skyField),"Volume")
        let humidity=try Data(contentsOf:path.appendingPathComponent("humidity.r8"))
        guard humidity.count==96*96*96 else {throw Failure("Invalid cloud data")}
        humidity.withUnsafeBytes { p in
            field.replace(region:MTLRegionMake3D(0,0,0,96,96,96),mipmapLevel:0,slice:0,withBytes:p.baseAddress!,bytesPerRow:96,bytesPerImage:96*96)
        }
        maps["humidity"]=field
        let waveDesc=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba8Unorm,width:384,height:384,mipmapped:true)
        waveDesc.storageMode = .shared
        let wave=try checked(gpu.makeTexture(descriptor:waveDesc),"Swell")
        let waves=try Data(contentsOf:path.appendingPathComponent("sea.rgba"))
        guard waves.count==384*384*4 else {throw Failure("Invalid sea data")}
        waves.withUnsafeBytes { p in
            wave.replace(region:MTLRegionMake2D(0,0,384,384),mipmapLevel:0,withBytes:p.baseAddress!,bytesPerRow:384*4)
        }
        maps["seaDetail"]=wave
        let batch=try checked(cmd.makeCommandBuffer(),"Scene build")
        let transfer=try checked(batch.makeBlitCommandEncoder(),"Sea mips")
        transfer.generateMipmaps(for:wave)
        transfer.endEncoding()
        var cursor=0,first=manifest.nv,last=0
        for group in manifest.groups {
            if group.rig==Self.vegetation {
                guard group.family==4 || group.family==5 else{throw Failure("Invalid vegetation batch")}
                first=min(cursor,first);last=cursor+group.base
            }
            cursor+=group.base
        }
        guard cursor==manifest.nv && last<=cursor else{throw Failure("Invalid vertex ranges")}
        leafSpan=min(first,last)..<last
        wind=try checked(gpu.makeBuffer(length:max(last,1)*16,options:.storageModeShared),"Bending leaves")
        wind.label="Wind-deformed foliage"
        // Optional compact deformation stream (019). It is used only when the
        // manifest describes a valid file that matches the foliage range and
        // the machine has headroom; otherwise the original 48-byte path runs.
        // CAPE_WIND_LEGACY=1 forces the legacy path, CAPE_WIND_COMPACT=0 keeps
        // it off, and the physical-memory guard keeps machines below 8 GB on
        // legacy (8 GB and above may use the compact stream).
        let windEnv=ProcessInfo.processInfo.environment
        var packedInput:MTLBuffer?=nil
        var packedBase:UInt32=0
        if windEnv["CAPE_WIND_LEGACY"] != "1", windEnv["CAPE_WIND_COMPACT"] != "0",
           let w=manifest.wind, w.version==1, w.stride==32, w.file=="deform.dat",
           w.first==leafSpan.lowerBound, w.count==leafSpan.count, w.count>0,
           w.count<=24_000_000, ProcessInfo.processInfo.physicalMemory>=8<<30,
           let buffer=try? load(w.file,w.count*w.stride) {
            buffer.label="Wind deform stream"
            packedInput=buffer
            packedBase=UInt32(w.first)
        }
        windInput=packedInput
        windBase=packedBase
        usesPackedWind=packedInput != nil
        // The bake exports the conservative raster cutout proof next to the
        // vertex/index streams. Older scene files without it fall back to the
        // identical in-memory build in Forest, so both paths stay compatible.
        let proofURL=path.appendingPathComponent("leafcut.bin")
        let leafRisk:MTLBuffer?
        if let data=try? Data(contentsOf:proofURL,options:.mappedIfSafe) {
            guard data.count==manifest.nv else {throw Failure("Unexpected byte length leafcut.bin")}
            leafRisk=try checked(data.withUnsafeBytes { ptr in
                gpu.makeBuffer(bytes:ptr.baseAddress!,length:data.count,options:.storageModeShared)
            },"Leaf cutout proof")
            leafRisk?.label="Leaf cutout proof"
        }else{
            leafRisk=nil
        }
        forest=try Forest(gpu,manifest,vertices,indices,wind,risk:leafRisk)
        // The first build uses the rest pose. Positions and packed normals are
        // addressed by the same absolute index as the immutable vertex stream.
        // Static sectors are never bent or refitted; they read this rest pose
        // from the wind stream so rasterisation, shadow and reflection rays all
        // see one consistent, undeformed surface.
        let source=vertices.contents()
        let dst=wind.contents().assumingMemoryBound(to:WindPoint.self)
        for v in leafSpan {
            let raw=source.advanced(by:v*48)
            let p=raw.load(as:Vec4.self)
            let h=raw.load(fromByteOffset:16,as:SIMD4<Float16>.self)
            var n=Vec3(Float(h.x),Float(h.y),Float(h.z))
            let length=simd_length(n)
            if length > 0 {n /= length} else {n=Vec3(0,0,1)}
            func code(_ value:Float)->UInt32 {
                UInt32((max(0,min(1,0.5+0.5*value))*1023).rounded())
            }
            dst[v]=WindPoint(x:p.x,y:p.y,z:p.z,
                             normal:code(n.x)|(code(n.y)<<10)|(code(n.z)<<20))
        }
        var parts:[MTLPrimitiveAccelerationStructureDescriptor]=[]
        var maxScratch=0
        var windScratch=0
        for rig in 0..<(Self.vegetation+forest.sectors.count) {
            let dynamic=rig>=Self.vegetation
            let fixed=dynamic && forest.sectors[rig-Self.vegetation].isStatic
            let start,end:Int
            if dynamic {
                let range=forest.sectors[rig-Self.vegetation].indices
                start=range.lowerBound;end=range.upperBound
            }else{
                let members=manifest.groups.filter{$0.rig==rig && $0.solid}
                start=try checked(members.first,"Empty geometry").first
                end=members.last!.first+members.last!.count
                guard end-start==members.reduce(0,{$0+$1.count}) else {throw Failure("Non-contiguous mesh group")}
            }
            let tri=MTLAccelerationStructureTriangleGeometryDescriptor()
            // Static sectors keep the immutable 48-byte rest stream and never
            // participate in bend/refit. Dynamic sectors read the 16-byte wind pose.
            tri.vertexBuffer=dynamic && !fixed ? wind:vertices
            tri.vertexStride=dynamic && !fixed ? 16:48;tri.vertexFormat = .float3
            tri.indexBuffer=indices;tri.indexBufferOffset=start*4;tri.indexType = .uint32
            tri.triangleCount=(end-start)/3;tri.opaque=true
            let block=MTLPrimitiveAccelerationStructureDescriptor()
            block.geometryDescriptors=[tri]
            if dynamic && !fixed {block.usage = [.refit]}
            // One descriptor per vegetation sector, static ones included, so
            // canopy[i] and refitOffsets[i] stay aligned with sector index i.
            if dynamic {
                canopy.append(block)
                refitOffsets.append(fixed ? 0:windScratch)
            }
            parts.append(block)
            rigOffsets.append(UInt32(start))
            let sizes=gpu.accelerationStructureSizes(descriptor:block)
            let blas=try checked(gpu.makeAccelerationStructure(size:sizes.accelerationStructureSize),"Geometry tree")
            blas.label="Geometry "+String(rig)
            geometries.append(blas)
            maxScratch=max(maxScratch,sizes.buildScratchBufferSize)
            if dynamic && !fixed {
                windScratch+=(sizes.refitScratchBufferSize+4095) & ~4095
            }
        }
        let work=try checked(gpu.makeBuffer(length:max(1024,maxScratch),options:.storageModePrivate),"Spatial scratch")
        for (i,part) in parts.enumerated(){
            let builder=try checked(batch.makeAccelerationStructureCommandEncoder(),"Tree encoder")
            builder.build(accelerationStructure:geometries[i],descriptor:part,scratchBuffer:work,scratchBufferOffset:0)
            builder.endEncoding()
        }
        batch.commit()
        let size=MemoryLayout<MTLAccelerationStructureInstanceDescriptor>.stride
        instanceData=try checked(gpu.makeBuffer(length:size*parts.count*3,options:.storageModeShared),"RT instances")
        descriptor.instanceDescriptorBuffer=instanceData
        descriptor.instanceDescriptorStride=size
        descriptor.instanceCount=parts.count
        descriptor.instancedAccelerationStructures=geometries
        let sizes=gpu.accelerationStructureSizes(descriptor:descriptor)
        acceleration=try checked(gpu.makeAccelerationStructure(size:sizes.accelerationStructureSize),"Top level")
        scratch=try checked(gpu.makeBuffer(length:max(sizes.buildScratchBufferSize,windScratch,4096),options:.storageModePrivate),"Dynamic scratch")
        batch.waitUntilCompleted()
        if let error=batch.error {throw error}
    }
    // Bend the captured foliage sectors into the wind stream. Only leaf
    // positions and normals change; every BLAS object and instance transform
    // keeps its identity, so the top-level tree needs no rebuild here or after
    // refitTrees (see updateTrees).
    func bendLeaves(_ batch:MTLCommandBuffer,_ kernel:MTLComputePipelineState,frames:MTLBuffer,
                    offset:Int)throws{
        guard forest.dispatch else{return}
        let deform=try checked(batch.makeComputeCommandEncoder(),"Sway")
        deform.label="Wind · leaf poses"
        deform.setComputePipelineState(kernel)
        deform.setBuffer(frames,offset:offset,index:0)
        if let packed=windInput {
            deform.setBuffer(packed,offset:0,index:1)
            var base=UVec(windBase,0,0,0)
            deform.setBytes(&base,length:MemoryLayout<UVec>.stride,index:4)
        }else{
            deform.setBuffer(vertices,offset:0,index:1)
        }
        deform.setBuffer(wind,offset:0,index:2)
        for i in canopy.indices where forest.dirty[i] {
            let runs=forest.sectors[i].lanes
            deform.setBuffer(forest.lanes,offset:runs.lowerBound*8,index:3)
            deform.dispatchThreadgroups(.init(width:runs.count,height:1,depth:1),
                                        threadsPerThreadgroup:.init(width:256,height:1,depth:1))
        }
        deform.endEncoding()
    }
    // Refit the wind-deformed leaf BLAS in place. A refit changes only the
    // triangles inside an existing acceleration structure: topology and every
    // instance matrix stay valid, which is why refit needs no TLAS rebuild.
    // The top-level tree is rebuilt in updateTrees only when an instance
    // matrix changes (a door, or a far sector's rigid shift).
    func refitTrees(_ batch:MTLCommandBuffer)throws{
        guard forest.dispatch else{return}
        let refit=try checked(batch.makeAccelerationStructureCommandEncoder(),"Leaf shadow geometry")
        refit.label="Wind · update the reflection and shadow tree"
        for i in canopy.indices where forest.dirty[i] {
            guard !forest.sectors[i].isStatic else{continue}
            let leaves=geometries[Self.vegetation+i]
            refit.refit(sourceAccelerationStructure:leaves,descriptor:canopy[i],destinationAccelerationStructure:leaves,
                        scratchBuffer:scratch,scratchBufferOffset:refitOffsets[i],options:[.vertexData])
        }
        refit.endEncoding()
    }
    // A still camera with a frozen clock only needs to bend the leaves
    // once, even for a long exposure integrated over many ray samples.
    func bend(_ batch:MTLCommandBuffer,_ kernel:MTLComputePipelineState,frames:MTLBuffer,
              offset:Int)throws{
        try bendLeaves(batch,kernel,frames:frames,offset:offset)
        try refitTrees(batch)
    }
    // Diagnostic path for the P2-018 update-vs-rebuild boundary: rebuild each
    // dirty dynamic leaf BLAS from scratch. The per-frame path always refits;
    // this is only called by tools that measure whether a full rebuild ever
    // beats an incremental refit, and to check that leaf tips which left the
    // previous bounds are still hit after either update.
    func rebuildTrees(_ batch:MTLCommandBuffer)throws{
        guard forest.dispatch else{return}
        for i in canopy.indices where forest.dirty[i] {
            guard !forest.sectors[i].isStatic else{continue}
            let builder=try checked(batch.makeAccelerationStructureCommandEncoder(),"Leaf rebuild")
            builder.label="Wind · rebuild the reflection and shadow tree"
            builder.build(accelerationStructure:geometries[Self.vegetation+i],descriptor:canopy[i],
                          scratchBuffer:scratch,scratchBufferOffset:0)
            builder.endEncoding()
        }
    }
    // Door and window transforms are independent of the vegetation.
    func rigs(_ sliding:Vec4) -> [Rig] {
        var entries=[Rig]()
        for i in geometries.indices {
            var m=I4
            if i>0 && i<Self.vegetation {
                let x:Float=(i<3 ? sliding.x*1.25 : sliding.y*1.025)*(i%2==0 ? 1 : -1)
                m=translated(x,0,0)
            }
            if i>=Self.vegetation {
                let p=forest.sectors[i-Self.vegetation].shift
                m=translated(p.x,p.y,p.z)
            }
            // index.z carries the rig id for the motion-vector pass (031):
            // 1/2 terrace doors, 3/4 entry doors, otherwise 0. Rig stays 80 B.
            entries.append(Rig(matrix:m,index:UVec(rigOffsets[i],i>=Self.vegetation ? 1:0,UInt32(i),0)))
        }
        return entries
    }
    // Rebuild the top-level tree only when an instance matrix really changed.
    // A leaf refit updates BLAS contents in place and changes no matrix, so it
    // never requires this rebuild. Neither does a frozen clock, a still camera,
    // or a frame whose far sectors keep their previous shift. Door motion, a
    // changed far-sector shift and the first frame do rebuild.
    func updateTrees(_ batch:MTLCommandBuffer,_ poses:[Rig],_ frame:Int) throws {
        let transform=poses.map{$0.matrix}
        guard transform != pose else {return}
        let size=MemoryLayout<MTLAccelerationStructureInstanceDescriptor>.stride
        let offset=poses.count*size*(frame%3)
        let ptr=instanceData.contents().advanced(by:offset).bindMemory(to:MTLAccelerationStructureInstanceDescriptor.self,capacity:poses.count)
        for i in poses.indices {
            var instance=MTLAccelerationStructureInstanceDescriptor()
            instance.accelerationStructureIndex=UInt32(i)
            instance.options=[.opaque,.disableTriangleCulling]
            instance.mask=0xff
            let mat=transform[i]
            var tr=MTLPackedFloat4x3()
            withUnsafeMutableBytes(of:&tr) { storage in
                let values=storage.bindMemory(to:Float.self)
                for j in 0..<4 { for k in 0..<3 { values[j*3+k]=mat[j][k] } }
            }
            instance.transformationMatrix=tr
            ptr[i]=instance
        }
        descriptor.instanceDescriptorBufferOffset=offset
        let b=try checked(batch.makeAccelerationStructureCommandEncoder(),"Instance build")
        b.build(accelerationStructure:acceleration,descriptor:descriptor,scratchBuffer:scratch,scratchBufferOffset:0)
        b.endEncoding()
        revision+=1
        pose=transform
    }
}
