import Foundation
import MetalKit
import simd

typealias Vec3 = SIMD3<Float>
typealias Vec4 = SIMD4<Float>
typealias UVec = SIMD4<UInt32>
typealias Mat4 = simd_float4x4
let I4 = matrix_identity_float4x4
let commandArgs = CommandLine.arguments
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
struct Batch: Decodable {
    let name: String
    let family, rig: Int
    let clear: Bool
    let first, count, base: Int
    let lo, hi: [Float]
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
    let forest:Forest
    private var canopy=[MTLPrimitiveAccelerationStructureDescriptor]()
    private var refitOffsets=[Int]()
    private let scratch: MTLBuffer
    private let instanceData: MTLBuffer
    private let descriptor=MTLInstanceAccelerationStructureDescriptor()
    private var pose = [Mat4]()
    var revision=0

    init(_ gpu:MTLDevice,path:URL) throws {
        device=gpu; self.path=path
        let cmd = try checked(gpu.makeCommandQueue(),"Command queue unavailable")
        queue=cmd
        let data = try Data(contentsOf:path.appendingPathComponent("scene.json"))
        let manifest = try JSONDecoder().decode(Manifest.self, from:data)
        config=manifest
        guard manifest.stride == 48, manifest.groups.allSatisfy({
            $0.first >= 0 && $0.count % 3 == 0 && $0.first + $0.count <= manifest.ni && (0...Self.vegetation).contains($0.rig)
        }) else { throw Failure("Unrecognized scene layout") }
        try AssetCatalog.validateBuffers(at:path,vertices:manifest.nv,indices:manifest.ni)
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
        forest=try Forest(gpu,manifest,vertices,indices,wind)
        // The first build uses the rest pose. Positions are addressed by
        // the same absolute index as the immutable vertex stream.
        let source=vertices.contents().assumingMemoryBound(to:Vec4.self)
        let dst=wind.contents().assumingMemoryBound(to:Vec4.self)
        for v in leafSpan { dst[v]=source[3*v] }
        var parts:[MTLPrimitiveAccelerationStructureDescriptor]=[]
        var maxScratch=0
        var windScratch=0
        for rig in 0..<(Self.vegetation+forest.sectors.count) {
            let dynamic=rig>=Self.vegetation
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
            tri.vertexBuffer=dynamic ? wind:vertices
            tri.vertexStride=dynamic ? 16:48;tri.vertexFormat = .float3
            tri.indexBuffer=indices;tri.indexBufferOffset=start*4;tri.indexType = .uint32
            tri.triangleCount=(end-start)/3;tri.opaque=true
            let block=MTLPrimitiveAccelerationStructureDescriptor()
            block.geometryDescriptors=[tri]
            if dynamic {block.usage = [.refit]; canopy.append(block)}
            parts.append(block)
            rigOffsets.append(UInt32(start))
            let sizes=gpu.accelerationStructureSizes(descriptor:block)
            let blas=try checked(gpu.makeAccelerationStructure(size:sizes.accelerationStructureSize),"Geometry tree")
            blas.label="Geometry "+String(rig)
            geometries.append(blas)
            maxScratch=max(maxScratch,sizes.buildScratchBufferSize)
            if dynamic {
                refitOffsets.append(windScratch)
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
    // A still camera with a frozen clock only needs to bend the leaves
    // once, even for a long exposure integrated over many ray samples.
    func bend(_ batch:MTLCommandBuffer,_ kernel:MTLComputePipelineState,frames:MTLBuffer,
              offset:Int)throws{
        guard forest.dispatch else{return}
        let deform=try checked(batch.makeComputeCommandEncoder(),"Sway")
        deform.label="Wind · leaf poses"
        deform.setComputePipelineState(kernel)
        deform.setBuffer(frames,offset:offset,index:0)
        deform.setBuffer(vertices,offset:0,index:1)
        deform.setBuffer(wind,offset:0,index:2)
        for i in canopy.indices where forest.dirty[i] {
            let runs=forest.sectors[i].lanes
            deform.setBuffer(forest.lanes,offset:runs.lowerBound*8,index:3)
            deform.dispatchThreadgroups(.init(width:runs.count,height:1,depth:1),
                                        threadsPerThreadgroup:.init(width:256,height:1,depth:1))
        }
        deform.endEncoding()
        let refit=try checked(batch.makeAccelerationStructureCommandEncoder(),"Leaf shadow geometry")
        refit.label="Wind · update the reflection and shadow tree"
        for i in canopy.indices where forest.dirty[i] {
            let leaves=geometries[Self.vegetation+i]
            refit.refit(sourceAccelerationStructure:leaves,descriptor:canopy[i],destinationAccelerationStructure:leaves,
                        scratchBuffer:scratch,scratchBufferOffset:refitOffsets[i],options:[.vertexData])
        }
        refit.endEncoding()
        pose.removeAll(keepingCapacity:true)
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
            entries.append(Rig(matrix:m,index:UVec(rigOffsets[i],i>=Self.vegetation ? 1:0,0,0)))
        }
        return entries
    }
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
