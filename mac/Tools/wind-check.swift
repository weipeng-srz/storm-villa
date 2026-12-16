// swiftc -O mac/Sources/{World,Forest,ForestPanels,Navigation,Player,Rain,Renderer,Visibility,Upscaler}.swift mac/Tools/wind-check.swift -o .mac-build/wind-check
// EXPECTED_BUILD="$id" .mac-build/wind-check mac/Build/岬雨.app/Contents/Resources
// .mac-build/wind-check .mac-build/scenery .mac-build/current.metal
import Foundation
import Metal
import simd

@main enum WindCheck {
    static let width=256, height=144, perGroup=1024
    static let groups=["palm","garden","forest"]
    struct Build: Decodable { let id:String }

    // Shared.metal's 48-byte MeshVertex and Pipeline.metal's 16-byte WindPoint.
    struct Vertex {
        let x,y,z:Float
        let family,code:UInt16
        let normal:SIMD4<Float16>
        let uv:SIMD2<Float>
        let dye,aux:SIMD4<UInt8>
        let fx:SIMD4<Float16>
        var position:Vec3 { Vec3(x,y,z) }
        var palmTip:Bool { family==4 && dye.x==6 && aux.w>=4 && uv.y>0.999 && fx.z>0 }
    }
    struct Point {
        let x,y,z:Float
        let normal:UInt32
        var position:Vec3 { Vec3(x,y,z) }
    }

    // Select the same primitive IDs for every pose. Palm triangles must actually
    // contain a free leaflet tip. Reject narrow slivers using minimum altitude.
    static func samples(_ world:World) throws -> ([UInt32],[Int]) {
        let vertices=world.vertices.contents().assumingMemoryBound(to:Vertex.self)
        let indices=world.indices.contents().assumingMemoryBound(to:UInt32.self)
        let first=Int(world.rigOffsets[World.vegetation])
        let count=world.config.groups.filter{$0.rig==World.vegetation && $0.solid}.reduce(0){$0+$1.count}/3
        var bins=[[UInt32]](repeating:[],count:groups.count)
        var tips=[Int]()
        for id in stride(from:0,to:count,by:29) {
            let i=first+3*id
            let a=Int(indices[i]), b=Int(indices[i+1]), c=Int(indices[i+2])
            guard world.leafSpan.contains(a),world.leafSpan.contains(b),world.leafSpan.contains(c)
                else { throw Failure("Vegetation index outside wind buffer") }
            let x=vertices[a],y=vertices[b],z=vertices[c]
            let u=y.position-x.position, v=z.position-x.position
            let longest=max(length_squared(u),length_squared(v),length_squared(u-v))
            guard length_squared(cross(u,v))>0.0015*0.0015*longest else { continue }
            if x.palmTip || y.palmTip || z.palmTip {
                bins[0].append(UInt32(id))
                tips.append(x.palmTip ? a : (y.palmTip ? b:c))
            } else if x.family==4 && x.fx.y>0.001 {
                bins[1].append(UInt32(id))
            } else if x.family==5 && x.fx.x>0.001 {
                bins[2].append(UInt32(id))
            }
        }
        var ids=[UInt32](),selectedTips=[Int]()
        for (j,bin) in bins.enumerated() {
            guard bin.count>=perGroup else { throw Failure("Insufficient triangles for "+groups[j]) }
            for k in 0..<perGroup {
                let i=k*bin.count/perGroup
                ids.append(bin[i])
                if j==0 { selectedTips.append(tips[i]) }
            }
        }
        return (ids,selectedTips)
    }

    // The first rays span 0.12 mm about each triangle's deformed centroid.
    // Independently cross-check visible foliage at raster pixel centres.
    // Exclude panes because the glass pass overwrites the opaque depth there.
    static let shader="""
    #include <metal_stdlib>
    #include <metal_raytracing>
    using namespace metal;
    using namespace raytracing;
    struct Point { packed_float3 position; uint normal; };
    kernel void checkWind(instance_acceleration_structure tree [[buffer(0)]],
        device const Point *wind [[buffer(1)]],device const uint *indices [[buffer(2)]],
        device const uint *ids [[buffer(3)]],device uint2 *out [[buffer(4)]],
        constant uint &count [[buffer(5)]],constant float4x4 &inverse [[buffer(6)]],
        constant float3 &eye [[buffer(7)]], constant uint *base [[buffer(8)]],
        texture2d<float,access::read> props [[texture(0)]],
        depth2d<float,access::read> depth [[texture(1)]],texture2d<float,access::read> pane [[texture(2)]],
        uint tid [[thread_position_in_grid]]) {
        ray r;
        float3 centre=0.f;
        uint rasterDepth=0;
        if(tid<count){
            uint i=3*ids[tid];
            float3 a=wind[indices[i]].position,b=wind[indices[i+1]].position,c=wind[indices[i+2]].position;
            float3 n=cross(b-a,c-a);
            if(length(n)<1e-9f){out[tid]=uint2(0xffffffffu);return;}
            r.direction=normalize(n);
            centre=(a+b+c)/3.f;
            r.origin=centre-.001f*r.direction;
            r.min_distance=.00094f;r.max_distance=.00106f;
        }else{
            uint w=depth.get_width(),h=depth.get_height(),j=tid-count;
            uint2 p=uint2(j%w,j/w);
            uint family=uint(round(props.read(p).z*255.f));
            if((family!=4 && family!=5) || pane.read(p).w>0.f){out[tid]=uint2(0xfffffffeu);return;}
            float2 uv=(float2(p)+.5f)/float2(w,h);
            float z=depth.read(p);
            rasterDepth=as_type<uint>(z);
            float4 q=inverse*float4(uv*float2(2,-2)+float2(-1,1),z,1);
            float3 surface=q.xyz/q.w;
            r.direction=normalize(surface-eye);
            r.origin=surface-.002f*r.direction;
            r.min_distance=0.f;r.max_distance=.004f;
        }
        intersector<triangle_data,instancing> tracer;
        tracer.assume_geometry_type(geometry_type::triangle);
        auto hit=tracer.intersect(r,tree,0xff);
        uint instance=hit.type==intersection_type::none ? 0xffffffffu:hit.instance_id;
        bool leaf=instance>=5u && instance!=0xffffffffu;
        if(tid>=count){out[tid]=uint2(leaf?5u:instance,rasterDepth);return;}
        uint primitive=hit.type==intersection_type::none ? 0xffffffffu:hit.primitive_id;
        // Nearby blades can overlap inside the 120 micrometre test window.
        // Keep the first hit and count recoveries from the other side separately.
        if(leaf){primitive+=(base[instance]-base[5])/3u;instance=5u;}
        if(leaf && primitive!=ids[tid]){
            r.direction=-r.direction;
            r.origin=centre-.001f*r.direction;
            auto back=tracer.intersect(r,tree,0xff);
            if(back.type!=intersection_type::none && back.instance_id>=5u &&
               back.primitive_id+(base[back.instance_id]-base[5])/3u==ids[tid])
                instance|=0x80000000u;
        }
        out[tid]=uint2(instance,primitive);
    }
    """

    static func verify() throws {
        guard commandArgs.count==2 || commandArgs.count==3 else {
            throw Failure("Usage: wind-check <Resources> | <scene-directory> <lighting.metal>")
        }
        let root=URL(fileURLWithPath:commandArgs[1])
        let signed=commandArgs.count==2
        let stamp=root.appendingPathComponent("build.json")
        let build=signed ? try JSONDecoder().decode(Build.self,from:Data(contentsOf:stamp)).id : "development"
        if let expected=ProcessInfo.processInfo.environment["EXPECTED_BUILD"],expected != build {
            throw Failure("Requested build "+expected+", found "+build)
        }
        let path=signed ? root.appendingPathComponent("lighting.metal"):URL(fileURLWithPath:commandArgs[2])
        let source=try String(contentsOf:path,encoding:.utf8)
        let gpu=try checked(MTLCreateSystemDefaultDevice(),"No Metal device")
        let world=try World(gpu,path:root)
        guard World.vegetation==5,world.geometries.count>World.vegetation,!world.leafSpan.isEmpty,
              world.rigs(.zero)[World.vegetation].index.y==1,MemoryLayout<Vertex>.stride==world.config.stride,
              MemoryLayout<Point>.stride==16,world.wind.length>=16*world.leafSpan.upperBound
            else { throw Failure("Missing or invalid rig 5 wind data") }
        let renderer=try Renderer(world,source:source)
        let player=try Player(at:root)
        let dst=try texture(gpu,width,height,.bgra8Unorm,"Wind check",usage:[.shaderWrite,.shaderRead],shared:true)
        var camera=PlayerState()
        camera.position=Vec3(1.67,4.72,-0.33)
        let d=Vec3(-3.04,5.21,-7.94)-camera.position
        camera.yaw=atan2(-d.x,-d.z);camera.pitch=atan2(d.y,hypot(d.x,d.z));camera.zoom=0.82
        player.stand=camera
        var inverse=camera.matrix(width,height,.zero).inverse
        let fn=try checked(gpu.makeLibrary(source:shader,options:nil).makeFunction(name:"checkWind"),"Wind probe")
        let pipeline=try gpu.makeComputePipelineState(function:fn)
        let (ids,tips)=try samples(world)
        let probes=try checked(gpu.makeBuffer(bytes:ids,length:4*ids.count,options:.storageModeShared),"Ray IDs")
        let rays=ids.count+width*height
        let results=try checked(gpu.makeBuffer(length:rays*8,options:.storageModeShared),"Ray results")
        let rest=world.vertices.contents().assumingMemoryBound(to:Vertex.self)
        let wind=world.wind.contents().assumingMemoryBound(to:Point.self)
        let start=world.wind.contents().advanced(by:16*world.leafSpan.lowerBound)
        let size=16*world.leafSpan.count
        print("Build",build,gpu.name,world.forest.sectors.count,"vegetation sectors",world.leafSpan.count,"vertices")

        func draw(_ label:String,_ time:Float,_ speed:Float,_ rain:Float) throws -> [Point] {
            player.settings.wind=speed;player.settings.rain=rain
            player.setTime(time)
            _=try renderer.draw(player,0.016,to:dst,sync:true)
            for i in world.leafSpan {
                let v=wind[i],n=v.normal
                let normal=Vec3(Float(n&1023),Float((n>>10)&1023),Float((n>>20)&1023))*(2/1023)-1
                guard v.x.isFinite,v.y.isFinite,v.z.isFinite,abs(length_squared(normal)-1)<0.005,
                      speed != 0 || rain != 0 || v.position==rest[i].position
                    else { throw Failure("\(label) invalid position or packed normal at vertex \(i)") }
            }
            let targets=try checked(renderer.attachments,"Raster targets")
            let cmd=try checked(world.queue.makeCommandBuffer(),"Ray check")
            let e=try checked(cmd.makeComputeCommandEncoder(),"Ray encoder")
            e.setComputePipelineState(pipeline)
            e.setAccelerationStructure(world.acceleration,bufferIndex:0)
            for geometry in world.geometries {e.useResource(geometry,usage:.read)}
            e.setBuffer(world.wind,offset:0,index:1)
            e.setBuffer(world.indices,offset:Int(world.rigOffsets[World.vegetation])*4,index:2)
            e.setBuffer(probes,offset:0,index:3)
            e.setBuffer(results,offset:0,index:4)
            var count=UInt32(ids.count)
            e.setBytes(&count,length:4,index:5)
            e.setBytes(&inverse,length:64,index:6)
            e.setBytes(&camera.position,length:16,index:7)
            world.rigOffsets.withUnsafeBytes{ e.setBytes($0.baseAddress!,length:$0.count,index:8) }
            e.setTexture(targets.opaque[3],index:0)
            e.setTexture(targets.depth,index:1)
            e.setTexture(targets.glass[0],index:2)
            e.dispatchThreads(.init(width:rays,height:1,depth:1),threadsPerThreadgroup:.init(width:64,height:1,depth:1))
            e.endEncoding();cmd.commit();cmd.waitUntilCompleted()
            if let error=cmd.error { throw error }
            let hits=results.contents().assumingMemoryBound(to:SIMD2<UInt32>.self)
            var report=[String](),ok=true
            for (j,name) in groups.enumerated() {
                var instance=0,exact=0,reverse=0
                for k in j*perGroup..<(j+1)*perGroup where hits[k].x & 0x7fffffff == UInt32(World.vegetation) {
                    instance+=1
                    if hits[k].y==ids[k] { exact+=1 }
                    if hits[k].x>>31==1 { reverse+=1 }
                }
                report.append("\(name) \(instance)/\(exact)/\(reverse)/\(perGroup)")
                if exact*100<perGroup*99 || (exact+reverse)*1000<perGroup*999 { ok=false }
            }
            var visible=0,matched=0
            for k in ids.count..<rays where hits[k].x != 0xfffffffe {
                visible+=1
                if hits[k].x==UInt32(World.vegetation) {matched+=1}
            }
            print(label,"TLAS instance/exact/reverse/total",report.joined(separator:" "),"raster \(matched)/\(visible)")
            guard ok,visible>=512,matched*100>=visible*95 else {throw Failure(label+" raster or TLAS mismatch")}
            return tips.map{wind[$0]}
        }
        func movement(_ name:String,_ a:[Point],_ b:[Point]) throws {
            let delta=zip(a,b).map{length($1.position-$0.position)}
            let moving=delta.filter{$0>0.0001}.count
            let mean=delta.reduce(0,+)/Float(delta.count)
            let normals=zip(a,b).filter{$0.normal != $1.normal}.count
            print(name,"tips \(moving)/\(delta.count)",String(format:"mean %.3f mm",mean*1000),"changed normals",normals)
            guard moving*10>9*delta.count,mean>0.001,normals>delta.count/2 else {throw Failure(name+" tips did not bend")}
        }
        func repeatPose(_ name:String,_ time:Float,_ speed:Float,_ rain:Float) throws {
            let bytes=Data(bytes:start,count:size),revision=world.revision
            let hits=results.contents().assumingMemoryBound(to:SIMD2<UInt32>.self)
            let pixels=ids.count..<rays
            let depth=pixels.map{hits[$0].y}
            func compare(_ label:String) throws {
                _=try draw(label,time,speed,rain)
                guard bytes.withUnsafeBytes({memcmp($0.baseAddress!,start,size)==0}) else {throw Failure(label+" wind buffer drift")}
                guard depth==pixels.map({hits[$0].y}) else {throw Failure(label+" foliage depth drift")}
                print(label,"wind bytes and visible foliage depth identical")
            }
            try compare(name)
            if speed>0 {
                guard world.revision==revision else {throw Failure("Frozen pose rebuilt TLAS")}
                // Recompute the same pose from rest, bypassing lastGust.
                _=try draw("reset",time,0,0)
                try compare("replay")
            }
        }
        let calm=try draw("dry",1,0,0)
        try repeatPose("dry-later",4.735,0,0)
        let gust=try draw("gust",4.735,0.92,0)
        try movement("wind only",calm,gust)
        let wet=try draw("rain",4.735,0.92,1)
        let drop=zip(gust,wet).map{$0.y-$1.y}.reduce(0,+)/Float(tips.count)
        guard drop>0.0001 else {throw Failure("Rain did not weigh down the palm tips")}
        print(String(format:"rain mean sag %.3f mm",drop*1000))
        let later=try draw("storm",5.235,0.92,1)
        try movement("time only",wet,later)
        try repeatPose("frozen",5.235,0.92,1)
        print("Wind check passed",build)
    }
    static func main() {
        do {try verify()} catch {
            FileHandle.standardError.write(Data("Wind check failed: \(error)\n".utf8))
            exit(1)
        }
    }
}
