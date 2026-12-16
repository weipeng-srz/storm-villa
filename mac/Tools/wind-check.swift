// swiftc -O mac/Sources/{World,AssetCatalog,AssetValidation,Forest,ForestPanels,ForestStill,Rest,Navigation,Player,Rain,Renderer,StillView,Visibility,Upscaler}.swift mac/Tools/wind-check.swift -o .mac-build/wind-check
// EXPECTED_BUILD="$id" .mac-build/wind-check mac/Build/岬雨.app/Contents/Resources
// .mac-build/wind-check .mac-build/scenery .mac-build/current.metal
// WIND_018=1 ... additionally compares refit vs rebuild plus ray probes (P2-018).
//
// Two passes share one World and one renderer:
//   exact    — tripod capture (dt=0, optics.w=1): Forest refits every sector and
//              the original 99% triangle / 95% screen assertions apply.
//   gameplay — non-tripod defaults (dt=1/60, quality 2): the near field is
//              refit every frame, distant sectors use anchor+rigid shift with a
//              bounded per-frame correction budget. After resynchronising on
//              weather/clock jumps, a steady 60 fps and a steady 12 fps run
//              verify the far error bound, the correction budget and the longest
//              wait. Exactness of the rendered approximation is measured
//              directly: the wind stream holds the anchor pose for far sectors,
//              so the probe ray is cast at wind+shift and compared with an
//              exact per-vertex animation of the same rest triangle.
import Foundation
import Metal
import simd

@main enum WindCheck {
    static let width=256, height=144, perGroup=1024
    static let groups=["palm","garden","forest"]
    // Must match Forest.nearReach: above it the pixel check measures the far
    // approximation instead of the strict 4 mm surface window.
    static let reach:Float=7.0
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
    // Mirrors the Weather constant in the probe shader (24 bytes).
    struct Weather {
        var clock:Float
        var rain:Float
        var wind:Float
        var along:SIMD2<Float>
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

    // Tri-probe rays are cast at wind(anchor)+shift, so every leaf, near or far,
    // must match its primitive exactly. Pixel probes measure both the strict
    // raster surface window and the far eye-ray visibility; the exact current
    // triangle centroid is recomputed from the rest stream to bound drift.
    static let shader="""
    #include <metal_stdlib>
    #include <metal_raytracing>
    using namespace metal;
    using namespace raytracing;
    struct Point { packed_float3 position; uint normal; };
    struct Mesh {
        packed_float3 p; ushort family,code; half4 norm; float2 uv; uchar4 dye; uchar4 aux; half4 fx;
    };
    struct Weather { float clock,rain,wind; float2 along; };
    inline float weatherPulse(float seconds,float phase) {
        float travel=seconds*1.13f-phase;
        float swell=.49f+.31f*sin(travel*.61f)+.20f*cos(travel*1.71f+2.1f);
        return .14f+.73f*swell+.136f*sin(travel*3.05f);
    }
    inline float2 weatherPhaseAxis(float2 wind) {
        return wind*.8382573f-float2(-wind.y,wind.x)*.03737373f;
    }
    // Same family 4/5 position terms as Botany.metal animateBotany.
    inline float3 exactPosition(Mesh m,constant Weather &w) {
        float3 p=float3(m.p),result=p;
        float2 across=float2(-w.along.y,w.along.x);
        float turn=dot(p.xz,weatherPhaseAxis(w.along)-float2(.74f,-.395f));
        float4 dye=float4(m.dye)/255.f;
        float4 aux=float4(m.aux)/255.f;
        float4 fx=float4(m.fx);
        if(m.family==4u){
            float phase=(fx.x-.5f)*96.f+turn;
            float gust=weatherPulse(w.clock,phase);
            float pulse=w.clock*4.9f+dot(p.xz,float2(1.91f,2.42f))+dye.y*23.f;
            float displacement=fx.y*1.25f*w.wind*gust;
            float flutter=fx.z*.25f*w.wind*(.41f+.65f*gust);
            float side=(sin(pulse)+.27f*cos(2.2f*pulse+.9f))*flutter;
            float sag=w.rain*(.19f+.084f*sin(1.824f*w.clock+dye.y*153.f))*fx.z;
            if(abs(dye.x*255.f-6.f)<.5f && aux.w>3.5f/255.f){
                float delayed=3.37f*w.clock-phase-1.6f*m.uv.y+dot(p.xz,float2(-1.14f,.51f))+6.f*dye.y;
                side=flutter*(1.08f*sin(delayed)+.39f*sin(pulse-m.uv.y));
                sag=w.rain*(.203f+.069f*w.wind*sin(delayed-1.14f))*fx.z;
            }
            result.xz+=w.along*displacement+(.035f*w.along+.648f*across)*side;
            result.y+=-.155f*displacement+.55f*side-sag;
        }else if(m.family==5u){
            float amplitude=fx.x*1.62f;
            float gust=weatherPulse(w.clock,fx.y*188.f-94.f+turn);
            float sway=w.wind*amplitude*gust;
            float flutter=amplitude*dye.w*w.wind*(.107f+.19f*gust)*sin(4.18f*w.clock+dot(p,float3(.78f,1.97f,-.74f)));
            result.xz+=w.along*sway+(.973f*across-.284f*w.along)*flutter;
            result.y+=-.119f*sway+.411f*flutter-.104f*w.rain*amplitude;
        }
        return result;
    }
    kernel void checkWind(instance_acceleration_structure tree [[buffer(0)]],
        device const Point *wind [[buffer(1)]], device const uint *indices [[buffer(2)]],
        device const uint *ids [[buffer(3)]], device uint2 *out [[buffer(4)]],
        constant uint &count [[buffer(5)]], constant float4x4 &inverse [[buffer(6)]],
        constant float3 &eye [[buffer(7)]], constant uint *base [[buffer(8)]],
        device float4 *shift [[buffer(9)]], device const Mesh *verts [[buffer(10)]],
        constant Weather &weather [[buffer(11)]],
        device float2 *pixelDist [[buffer(12)]], device uint *pixelHit [[buffer(13)]],
        device float *probeError [[buffer(14)]],
        texture2d<float,access::read> props [[texture(0)]],
        depth2d<float,access::read> depth [[texture(1)]],texture2d<float,access::read> pane [[texture(2)]],
        uint tid [[thread_position_in_grid]]) {
        pixelDist[tid]=float2(-1.f,-1.f);
        pixelHit[tid]=0xffffffffu;
        probeError[tid]=0.f;
        if(tid<count){
            uint i=3*ids[tid];
            float3 s=shift[tid].xyz;
            float3 a=wind[indices[i]].position+s,b=wind[indices[i+1]].position+s,c=wind[indices[i+2]].position+s;
            float3 n=cross(b-a,c-a);
            float3 ea=exactPosition(verts[indices[i]],weather);
            float3 eb=exactPosition(verts[indices[i+1]],weather);
            float3 ec=exactPosition(verts[indices[i+2]],weather);
            probeError[tid]=distance((ea+eb+ec)/3.f,(a+b+c)/3.f);
            if(length(n)<1e-9f){out[tid]=uint2(0xffffffffu,0u);return;}
            ray r;
            r.direction=normalize(n);
            float3 centre=(a+b+c)/3.f;
            r.origin=centre-.001f*r.direction;
            r.min_distance=.00094f;r.max_distance=.00106f;
            intersector<triangle_data,instancing> tracer;
            tracer.assume_geometry_type(geometry_type::triangle);
            auto hit=tracer.intersect(r,tree,0xff);
            uint instance=hit.type==intersection_type::none ? 0xffffffffu:hit.instance_id;
            pixelHit[tid]=instance;
            bool leaf=instance>=5u && instance!=0xffffffffu;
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
            return;
        }
        uint w=depth.get_width(),h=depth.get_height(),j=tid-count;
        uint2 p=uint2(j%w,j/w);
        uint family=uint(round(props.read(p).z*255.f));
        if((family!=4 && family!=5) || pane.read(p).w>0.f){out[tid]=uint2(0xfffffffeu,0);return;}
        float2 uv=(float2(p)+.5f)/float2(w,h);
        float z=depth.read(p);
        uint rasterDepth=as_type<uint>(z);
        float4 q=inverse*float4(uv*float2(2,-2)+float2(-1,1),z,1);
        float3 surface=q.xyz/q.w;
        float3 viewDir=normalize(surface-eye);
        float viewDist=distance(surface,eye);
        intersector<triangle_data,instancing> tracer;
        tracer.assume_geometry_type(geometry_type::triangle);
        // Strict 4 mm window at the raster surface: the exact path.
        ray r;r.origin=surface-.002f*viewDir;r.direction=viewDir;
        r.min_distance=0.f;r.max_distance=.004f;
        auto hit=tracer.intersect(r,tree,0xff);
        bool strict=hit.type!=intersection_type::none && hit.instance_id>=5u;
        // Long eye ray: measures whether the approximated tree still shows
        // foliage on this pixel and how far its depth drifted.
        ray longRay;longRay.origin=eye;longRay.direction=viewDir;
        longRay.min_distance=.05f;longRay.max_distance=viewDist+3.f;
        auto longHit=tracer.intersect(longRay,tree,0xff);
        bool farLeaf=longHit.type!=intersection_type::none && longHit.instance_id>=5u;
        pixelDist[tid]=float2(viewDist,farLeaf ? longHit.distance : -1.f);
        pixelHit[tid]=longHit.type==intersection_type::none ? 0xffffffffu:longHit.instance_id;
        out[tid]=uint2(strict ? 5u : (hit.type==intersection_type::none ? 0xffffffffu:hit.instance_id),rasterDepth);
    }
    """

    struct FrameReport {
        var groupInstances=[Int](repeating:0,count:3)
        var groupExact=[Int](repeating:0,count:3)
        var groupReverse=[Int](repeating:0,count:3)
        var visible=0, strictMatched=0
        var nearVisible=0, nearStrict=0, farVisible=0, farAny=0, farBound=0
        var farErrors=[Float]()
        var nearProbes=0, nearExact=0, nearReverse=0, nearDriftMax:Float=0
        var staticProbes=0, staticExact=0, staticDriftMax:Float=0
        var farProbes=0, farExact=0, farReverse=0, farOther=0, farDriftMax:Float=0
        var farDrift=[Float]()
        var farWithinBound=0
    }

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
        let forest=world.forest
        guard forest.sectors.count<=32,
              forest.nearSectorCount+forest.farSectorCount+forest.staticSectorCount==forest.sectors.count else {
            throw Failure("Unexpected foliage sector layout")
        }
        let renderer=try Renderer(world,source:source)
        let player=try Player(at:root)
        let dst=try texture(gpu,width,height,.bgra8Unorm,"Wind check",usage:[.shaderWrite,.shaderRead],shared:true)
        var camera=PlayerState()
        camera.position=Vec3(1.67,4.72,-0.33)
        let d=Vec3(-3.04,5.21,-7.94)-camera.position
        camera.yaw=atan2(-d.x,-d.z);camera.pitch=atan2(d.y,hypot(d.x,d.z));camera.zoom=0.82
        player.stand=camera
        let fn=try checked(gpu.makeLibrary(source:shader,options:nil).makeFunction(name:"checkWind"),"Wind probe")
        let pipeline=try gpu.makeComputePipelineState(function:fn)
        let (ids,tips)=try samples(world)
        let probes=try checked(gpu.makeBuffer(bytes:ids,length:4*ids.count,options:.storageModeShared),"Ray IDs")
        let rays=ids.count+width*height
        let results=try checked(gpu.makeBuffer(length:rays*8,options:.storageModeShared),"Ray results")
        let pixelDist=try checked(gpu.makeBuffer(length:rays*8,options:.storageModeShared),"Pixel distance")
        let pixelHit=try checked(gpu.makeBuffer(length:rays*4,options:.storageModeShared),"Pixel hit")
        let probeError=try checked(gpu.makeBuffer(length:rays*4,options:.storageModeShared),"Probe drift")
        let shiftBuffer=try checked(gpu.makeBuffer(length:max(ids.count,1)*16,options:.storageModeShared),"Probe shift")
        let rest=world.vertices.contents().assumingMemoryBound(to:Vertex.self)
        let wind=world.wind.contents().assumingMemoryBound(to:Point.self)
        let start=world.wind.contents().advanced(by:16*world.leafSpan.lowerBound)
        let size=16*world.leafSpan.count
        let allSectors=forest.sectors
        let first=Int(world.rigOffsets[World.vegetation])
        let sectorsCount=allSectors.count
        let deform=allSectors.map{$0.maxDeform}+[Float](repeating:1.0,count:max(0,32-sectorsCount))
        let dynamicTriangles=allSectors.filter{!$0.isStatic}.reduce(0){$0+$1.indices.count/3}
        let maxSectorTriangles=allSectors.map{$0.indices.count/3}.max() ?? 0
        func sectorOf(_ id:UInt32)->Int {
            let pos=first+3*Int(id)
            for (i,s) in allSectors.enumerated() where s.indices.contains(pos) { return i }
            return -1
        }
        let probeSector=ids.map{sectorOf($0)}
        var inverse=camera.matrix(width,height,.zero).inverse
        enum Mode { case exact, transition, steady }
        var mode=Mode.exact
        var report=FrameReport()
        var lastProbeMs:Double=0
        let bench018=ProcessInfo.processInfo.environment["WIND_018"]=="1"
        print("Build",build,gpu.name,allSectors.count,"vegetation sectors",world.leafSpan.count,"vertices")
        print("Sectors near/far/static",forest.nearSectorCount,forest.farSectorCount,forest.staticSectorCount,
              "triangles near/far/static",forest.nearTriangles,forest.farTriangles,forest.staticTriangles)
        // A direct probe must reproduce the current wind pose; a far probe is
        // compared with an exact animation of the same triangle; a static
        // sector may only differ by its <=2 cm low-deformation freeze.
        let nearDriftLimit:Float=0.003
        let staticDriftLimit:Float=0.03
        func farLimit(_ sector:Int)->Float {
            return 0.8*deform[min(max(sector,0),31)]+0.20
        }
        // Cast every probe, compare the TLAS against wind+shift and the exact
        // animation, and measure the command buffer's GPU time for the
        // update-vs-rebuild comparison.
        func runProbe(_ label:String) throws -> FrameReport {
            let live=forest.sectors
            let targets=try checked(renderer.attachments,"Raster targets")
            let shifts=shiftBuffer.contents().assumingMemoryBound(to:SIMD4<Float>.self)
            for k in 0..<ids.count {
                let s=probeSector[k]>=0 ? live[probeSector[k]].shift : .zero
                shifts[k]=SIMD4(s.x,s.y,s.z,0)
            }
            var weather=Weather(clock:player.time,rain:player.mixed.rain,
                                wind:min(1.5,max(0,player.mixed.wind)),along:player.mixed.direction)
            let cmd=try checked(world.queue.makeCommandBuffer(),"Ray check")
            let e=try checked(cmd.makeComputeCommandEncoder(),"Ray encoder")
            e.setComputePipelineState(pipeline)
            e.setAccelerationStructure(world.acceleration,bufferIndex:0)
            for geometry in world.geometries {e.useResource(geometry,usage:.read)}
            e.setBuffer(world.wind,offset:0,index:1)
            e.setBuffer(world.indices,offset:first*4,index:2)
            e.setBuffer(probes,offset:0,index:3)
            e.setBuffer(results,offset:0,index:4)
            var count=UInt32(ids.count)
            e.setBytes(&count,length:4,index:5)
            e.setBytes(&inverse,length:64,index:6)
            e.setBytes(&camera.position,length:16,index:7)
            world.rigOffsets.withUnsafeBytes{ e.setBytes($0.baseAddress!,length:$0.count,index:8) }
            e.setBuffer(shiftBuffer,offset:0,index:9)
            e.setBuffer(world.vertices,offset:0,index:10)
            e.setBytes(&weather,length:MemoryLayout<Weather>.stride,index:11)
            e.setBuffer(pixelDist,offset:0,index:12)
            e.setBuffer(pixelHit,offset:0,index:13)
            e.setBuffer(probeError,offset:0,index:14)
            e.setTexture(targets.opaque[3],index:0)
            e.setTexture(targets.depth,index:1)
            e.setTexture(targets.glass[0],index:2)
            e.dispatchThreads(.init(width:rays,height:1,depth:1),threadsPerThreadgroup:.init(width:64,height:1,depth:1))
            e.endEncoding();cmd.commit();cmd.waitUntilCompleted()
            if let error=cmd.error { throw error }
            let hits=results.contents().assumingMemoryBound(to:SIMD2<UInt32>.self)
            let pdist=pixelDist.contents().assumingMemoryBound(to:SIMD2<Float>.self)
            let phit=pixelHit.contents().assumingMemoryBound(to:UInt32.self)
            let perr=probeError.contents().assumingMemoryBound(to:Float.self)
            var r=FrameReport()
            // Triangle probes. Every pose is reconstructed at wind+shift, so the
            // existing 99% exact / 99.9% exact+reverse assertion is unchanged.
            var groupInstances=[Int](repeating:0,count:groups.count)
            var groupExact=[Int](repeating:0,count:groups.count)
            var groupReverse=[Int](repeating:0,count:groups.count)
            for (j,name) in groups.enumerated() {
                for k in j*perGroup..<(j+1)*perGroup {
                    let status=hits[k].x & 0x7fffffff
                    let leaf=status==UInt32(World.vegetation)
                    if leaf {
                        groupInstances[j]+=1
                        if hits[k].y==ids[k] {groupExact[j]+=1}
                        if hits[k].x>>31==1 {groupReverse[j]+=1}
                    } else if hits[k].x != 0xffffffff {
                        let s=probeSector[k]
                        if s>=0 && !live[s].isStatic && !live[s].direct {r.farOther+=1}
                    }
                    guard leaf else {continue}
                    let s=probeSector[k]
                    if s<0 {continue}
                    let drift=perr[k]
                    if live[s].isStatic {
                        r.staticProbes+=1
                        if hits[k].y==ids[k] {r.staticExact+=1}
                        r.staticDriftMax=max(r.staticDriftMax,drift)
                    } else if live[s].direct {
                        r.nearProbes+=1
                        if hits[k].y==ids[k] {r.nearExact+=1}
                        if hits[k].x>>31==1 {r.nearReverse+=1}
                        r.nearDriftMax=max(r.nearDriftMax,drift)
                    } else {
                        r.farProbes+=1
                        if hits[k].y==ids[k] {r.farExact+=1}
                        if hits[k].x>>31==1 {r.farReverse+=1}
                        r.farDrift.append(drift)
                        r.farDriftMax=max(r.farDriftMax,drift)
                        if drift<=farLimit(s) {r.farWithinBound+=1}
                    }
                }
                if groupExact[j]*100<perGroup*99 || (groupExact[j]+groupReverse[j])*1000<perGroup*999 {
                    throw Failure("\(label) \(name) TLAS mismatch \(groupInstances[j])/\(groupExact[j])/\(groupReverse[j])/\(perGroup)")
                }
                if r.farOther>0 {throw Failure("\(label) far probe hit non-foliage")}
            }
            // Pixel probes.
            for k in ids.count..<rays {
                let x=hits[k].x
                if x==0xfffffffe {continue}
                r.visible+=1
                let strict=x==5
                if strict {r.strictMatched+=1}
                guard pdist[k].x>0 else {continue}
                // A pixel closer than reach-0.5 m can only belong to a near
                // sector: every far-group patch is >7 m from the route, and
                // the camera is within 0.5 m of a route sample.
                if pdist[k].x<=reach-0.5 {
                    r.nearVisible+=1
                    if strict {r.nearStrict+=1}
                } else {
                    r.farVisible+=1
                    let hi=phit[k]
                    if hi != 0xffffffff && hi>=5 {
                        r.farAny+=1
                        let sec=Int(hi)-5
                        let tolerance=0.8*deform[min(max(sec,0),31)]+0.25
                        let error=abs(pdist[k].y-pdist[k].x)
                        r.farErrors.append(error)
                        if error<=tolerance {r.farBound+=1}
                    }
                }
            }
            r.groupInstances=groupInstances
            r.groupExact=groupExact
            r.groupReverse=groupReverse
            lastProbeMs=(cmd.gpuEndTime-cmd.gpuStartTime)*1000
            return r
        }
        func draw(_ label:String,_ dt:Float,time:Float?=nil) throws -> [Point] {
            if let time { player.setTime(time) }
            let moment=renderer.frame
            let probeFrame=player.frame(width:width,height:height,count:moment,previous:renderer.previous,
                                        history:moment>0,dt:dt,lightCount:world.config.lights.count,tripod:dt==0)
            inverse=probeFrame.viewProj.inverse
            _=try renderer.draw(player,dt,to:dst,sync:true)
            let calm=player.settings.wind==0 && player.settings.rain==0
            for i in world.leafSpan {
                let v=wind[i],n=v.normal
                let normal=Vec3(Float(n&1023),Float((n>>10)&1023),Float((n>>20)&1023))*(2/1023)-1
                guard v.x.isFinite,v.y.isFinite,v.z.isFinite,abs(length_squared(normal)-1)<0.005,
                      !calm || v.position==rest[i].position
                    else { throw Failure("\(label) invalid position or packed normal at vertex \(i)") }
            }
            report = try runProbe(label)
            let r=report
            guard r.visible>=512 else {throw Failure("\(label) too few visible foliage pixels: \(r.visible)")}
            switch mode {
            case .exact, .transition:
                guard r.strictMatched*100>=r.visible*95 else {
                    throw Failure("\(label) raster/TLAS surface mismatch \(r.strictMatched)/\(r.visible)")
                }
            case .steady:
                guard r.nearVisible>=128,r.farVisible>=128 else {
                    throw Failure("\(label) too few near/far pixels: \(r.nearVisible)/\(r.farVisible)")
                }
                guard r.nearStrict*100>=r.nearVisible*97 else {
                    throw Failure("\(label) near-field raster/TLAS mismatch \(r.nearStrict)/\(r.nearVisible)")
                }
                guard r.farAny*100>=r.farVisible*90 else {
                    throw Failure("\(label) far-field visibility \(r.farAny)/\(r.farVisible)")
                }
                guard r.farBound*100>=r.farVisible*85 else {
                    throw Failure("\(label) far-field depth bound \(r.farBound)/\(r.farVisible)")
                }
                guard r.nearDriftMax<=nearDriftLimit else {
                    throw Failure("\(label) near-field drift \(r.nearDriftMax) m")
                }
                if r.staticProbes>0 {guard r.staticDriftMax<=staticDriftLimit else {
                    throw Failure("\(label) static drift \(r.staticDriftMax) m")
                }}
                guard r.farProbes>0 else {throw Failure("\(label) no far probes")}
                let within=r.farWithinBound*100>=r.farProbes*99
                guard within else {
                    throw Failure("\(label) far drift out of bound \(r.farWithinBound)/\(r.farProbes)")
                }
            }
            let farSummary=r.farProbes>0
                ? String(format:"far drift mean %.1f p95 %.1f max %.1f mm",
                         r.farDrift.reduce(0,+)/Float(r.farDrift.count)*1000,
                         r.farDrift.sorted()[max(0,Int(Float(r.farDrift.count)*0.95)-1)]*1000,r.farDriftMax*1000)
                : "no far probes"
            print(label,"TLAS instance/exact/reverse/total",
                  groups.indices.map{ j in
                      "\(groups[j]) \(r.groupInstances[j])/\(r.groupExact[j])/\(r.groupReverse[j])/\(perGroup)"
                  }.joined(separator:" "),
                  "rasterStrict \(r.strictMatched)/\(r.visible)",
                  String(format:"near %.1f%% farDepth %.1f%% %@",r.nearVisible>0 ? Float(r.nearStrict)/Float(r.nearVisible)*100:0,
                         r.farVisible>0 ? Float(r.farBound)/Float(r.farVisible)*100:0,farSummary))
            return tips.map{wind[$0]}
        }
        // P2-018: compare an incremental refit with a full rebuild of the same
        // dirty leaf sectors. Both paths are followed by the same ray probe so
        // the comparison includes querying the updated tree, and both must still
        // hit leaf tips that left the previous bounds.
        func compareBuildPaths(_ label:String) throws {
            guard forest.dispatch else {throw Failure("\(label) no dirty sectors")}
            let dirty=forest.dirty.filter{$0}.count
            let tris=forest.sectors.enumerated().filter{forest.dirty[$0.offset] && !$0.element.isStatic}
                .reduce(0){$0+$1.element.indices.count/3}
            func time(_ rebuild:Bool) throws -> (Double,FrameReport) {
                let cmd=try checked(world.queue.makeCommandBuffer(),"Build compare")
                if rebuild {try world.rebuildTrees(cmd)} else {try world.refitTrees(cmd)}
                cmd.commit();cmd.waitUntilCompleted()
                if let error=cmd.error {throw error}
                let ms=(cmd.gpuEndTime-cmd.gpuStartTime)*1000
                let r=try runProbe("\(label)-\(rebuild ? "rebuild":"refit")")
                return (ms+lastProbeMs,r)
            }
            let refit=try time(false)
            let rebuilt=try time(true)
            for (name,result) in [("refit",refit),("rebuild",rebuilt)] {
                let r=result.1
                let total=r.nearProbes+r.staticProbes+r.farProbes
                let exact=r.nearExact+r.staticExact+r.farExact
                guard total>0,r.farOther==0,exact*100>=total*99 else {
                    throw Failure("\(label) \(name) probe mismatch exact \(exact)/\(total) other \(r.farOther)")
                }
                guard r.visible>=512 else {throw Failure("\(label) \(name) too few visible pixels")}
            }
            let ratio=rebuilt.0/max(0.0001,refit.0)
            print(String(format:"018 %@: dirty %d sectors %.2fM tris; refit+probe %.3f ms; rebuild+probe %.3f ms; rebuild/refit %.2fx; exact %d/%d probes",
                         label,dirty,Double(tris)/1e6,refit.0,rebuilt.0,ratio,
                         refit.1.nearExact+refit.1.staticExact+refit.1.farExact,
                         refit.1.nearProbes+refit.1.staticProbes+refit.1.farProbes))
        }
        func movement(_ name:String,_ a:[Point],_ b:[Point]) throws {
            let delta=zip(a,b).map{length($1.position-$0.position)}
            let moving=delta.filter{$0>0.0001}.count
            let mean=delta.reduce(0,+)/Float(delta.count)
            let normals=zip(a,b).filter{$0.normal != $1.normal}.count
            print(name,"tips \(moving)/\(delta.count)",String(format:"mean %.3f mm",mean*1000),"changed normals",normals)
            guard moving*10>9*delta.count,mean>0.001,normals>delta.count/2 else {throw Failure(name+" tips did not bend")}
        }
        func repeatPose(_ name:String,_ time:Float,_ speed:Float,_ rain:Float,_ dt:Float) throws {
            let bytes=Data(bytes:start,count:size),revision=world.revision
            let hits=results.contents().assumingMemoryBound(to:SIMD2<UInt32>.self)
            let pixels=ids.count..<rays
            let depth=pixels.map{hits[$0].y}
            // Tripod captures advance a Halton sample jitter each frame, so the
            // depth image legitimately changes; the frozen gameplay pose uses
            // fixed pixel centres and must reproduce the depth bits exactly.
            let strictDepth=dt>0
            func compare(_ label:String) throws {
                player.settings.wind=speed;player.settings.rain=rain
                _=try draw(label,dt,time:time)
                guard bytes.withUnsafeBytes({memcmp($0.baseAddress!,start,size)==0}) else {throw Failure(label+" wind buffer drift")}
                if strictDepth {
                    guard depth==pixels.map({hits[$0].y}) else {throw Failure(label+" foliage depth drift")}
                }
                guard world.forest.work==0,world.forest.corrections==0 else {throw Failure(label+" refit on frozen pose")}
                print(label,strictDepth ? "wind bytes and visible foliage depth identical, no refit":"wind bytes identical, no refit (tripod jitter changes depth)")
            }
            try compare(name)
            if speed>0 {
                guard world.revision==revision else {throw Failure("Frozen pose rebuilt TLAS")}
                // Recompute the same pose from rest, bypassing lastGust.
                _=try draw("reset",dt,time:time)
                try compare("replay")
            }
        }
        func steady(_ label:String,_ dt:Float,_ frames:Int,_ driftLimit:Float,_ waitLimit:Float) throws {
            mode = .steady
            player.settings.wind=0.92;player.settings.rain=1
            let base=player.time
            var totalCorrections=0, totalFar=0, nearSum=0, farSum=0
            var farDrift=[Float](), farErrors=[Float]()
            var nearVisible=0,nearStrict=0,farVisible=0,farAny=0,farBound=0,visible=0,strict=0
            var farProbes=0,farExact=0,farReverse=0,farWithin=0
            var nearProbes=0,nearExact=0,staticProbes=0,staticExact=0
            var maxAge:Float=0, maxDrift:Float=0
            for frame in 0..<frames {
                player.advance(dt)
                _=try draw("\(label)-\(frame)",dt)
                let work=forest.work
                guard !forest.resynced else {throw Failure("\(label) unexpected full resync at frame \(frame)")}
                guard forest.corrections<=2 else {throw Failure("\(label) correction budget \(forest.corrections)") }
                guard forest.work==forest.nearWork+forest.farWork else {
                    throw Failure("\(label) work breakdown \(forest.work) != \(forest.nearWork)+\(forest.farWork)")
                }
                guard work*2<dynamicTriangles else {
                    throw Failure("\(label) per-frame refit \(work) is not below half of \(dynamicTriangles)")
                }
                guard forest.farWork<=2*maxSectorTriangles else {
                    throw Failure("\(label) far work \(forest.farWork) exceeds two sectors")
                }
                guard forest.nearWork>0 else {throw Failure("\(label) empty near field")}
                totalCorrections+=forest.corrections
                totalFar+=forest.farWork
                nearSum+=forest.nearWork
                farSum+=forest.farWork
                // Longest wait and per-sector capture coverage.
                for (i,s) in forest.sectors.enumerated() where !s.isStatic {
                    guard let anchor=s.anchor else {throw Failure("\(label) sector \(i) has no anchor")}
                    maxAge=max(maxAge,max(0,player.time-anchor.time))
                }
                let r=report
                farDrift.append(contentsOf:r.farDrift)
                farErrors.append(contentsOf:r.farErrors)
                nearVisible+=r.nearVisible;nearStrict+=r.nearStrict
                farVisible+=r.farVisible;farAny+=r.farAny;farBound+=r.farBound
                visible+=r.visible;strict+=r.strictMatched
                farProbes+=r.farProbes;farExact+=r.farExact;farReverse+=r.farReverse;farWithin+=r.farWithinBound
                nearProbes+=r.nearProbes;nearExact+=r.nearExact
                staticProbes+=r.staticProbes;staticExact+=r.staticExact
                maxDrift=max(maxDrift,r.farDriftMax)
            }
            // Every dynamic sector must have been refreshed at least once; the
            // near field is refreshed every frame and has age zero.
            guard forest.sectors.contains(where:{!$0.isStatic}) else {throw Failure("\(label) no dynamic sectors")}
            for (i,s) in forest.sectors.enumerated() where !s.isStatic {
                guard let anchor=s.anchor,anchor.time>base else {
                    throw Failure("\(label) sector \(i) was never refreshed during the steady run")
                }
            }
            guard totalCorrections>0,totalCorrections<=2*frames else {
                throw Failure("\(label) corrections \(totalCorrections) outside 1...\(2*frames)")
            }
            let farCount=forest.sectors.filter{!$0.isStatic && !$0.direct}.count
            guard totalCorrections>=farCount else {
                throw Failure("\(label) only \(totalCorrections) corrections for \(farCount) far sectors")
            }
            guard maxAge<=waitLimit else {
                throw Failure(String(format:"%@ longest wait %.3f s exceeds %.2f s",label,maxAge,waitLimit))
            }
            let sorted=farDrift.sorted()
            let p95=sorted.isEmpty ? 0:sorted[max(0,Int(Float(sorted.count)*0.95)-1)]
            let farErrSorted=farErrors.sorted()
            let errP95=farErrSorted.isEmpty ? 0:farErrSorted[max(0,Int(Float(farErrSorted.count)*0.95)-1)]
            print(String(format:"%@ %d frames dt %.4f: work/frame near %.2fM far %.2fM (avg), corrections %d (max 2/frame), longest wait %.3fs, far probes %d exact %d rev %d, far drift mean %.1f p95 %.1f max %.1f mm, far depth err p95 %.1f mm",
                         label,frames,dt,Double(nearSum)/Double(frames)/1e6,Double(farSum)/Double(frames)/1e6,
                         totalCorrections,maxAge,farProbes,farExact,farReverse,
                         farDrift.reduce(0,+)/Float(max(1,farDrift.count))*1000,p95*1000,maxDrift*1000,errP95*1000))
            print(String(format:"   raster near strict %d/%d (%.1f%%), far foliage %d/%d (%.1f%%), far depth bound %d/%d (%.1f%%), overall strict %d/%d (%.1f%%)",
                         nearStrict,nearVisible,nearVisible>0 ? Float(nearStrict)/Float(nearVisible)*100:0,
                         farAny,farVisible,farVisible>0 ? Float(farAny)/Float(farVisible)*100:0,
                         farBound,farVisible,farVisible>0 ? Float(farBound)/Float(farVisible)*100:0,
                         strict,visible,visible>0 ? Float(strict)/Float(visible)*100:0))
            guard farProbes>0,nearProbes>0 else {throw Failure("\(label) missing near/far probes")}
            guard nearExact*100>=nearProbes*99 else {throw Failure("\(label) near probes \(nearExact)/\(nearProbes)")}
            guard farExact*100>=farProbes*99, (farExact+farReverse)*1000>=farProbes*999 else {
                throw Failure("\(label) far probes \(farExact)/\(farReverse)/\(farProbes)")
            }
            guard farWithin*100>=farProbes*99 else {
                throw Failure("\(label) far drift within bound \(farWithin)/\(farProbes)")
            }
            guard p95<=driftLimit else {
                throw Failure(String(format:"%@ far p95 drift %.3f m exceeds %.2f m",label,p95,driftLimit))
            }
            guard maxDrift<=driftLimit*2.5 else {
                throw Failure(String(format:"%@ far max drift %.3f m exceeds %.2f m",label,maxDrift,driftLimit*2.5))
            }
            if staticProbes>0 {
                guard staticExact*100>=staticProbes*99 else {throw Failure("\(label) static probes \(staticExact)/\(staticProbes)")}
            }
            if bench018 {try compareBuildPaths("\(label)-dirty")}
            // A frozen pose after the steady run must not refit or rebuild.
            let revision=world.revision
            let bytes=Data(bytes:start,count:size)
            let hits=results.contents().assumingMemoryBound(to:SIMD2<UInt32>.self)
            let pixels=ids.count..<rays
            let depth=pixels.map{hits[$0].y}
            _=try draw("\(label)-frozen",dt)
            guard world.forest.work==0,world.forest.corrections==0 else {
                throw Failure("\(label) frozen pose refit \(world.forest.work)")
            }
            guard world.revision==revision else {throw Failure("\(label) frozen pose rebuilt TLAS")}
            guard bytes.withUnsafeBytes({memcmp($0.baseAddress!,start,size)==0}) else {
                throw Failure("\(label) frozen wind buffer drift")
            }
            guard depth==pixels.map({hits[$0].y}) else {throw Failure("\(label) frozen foliage depth drift")}
            print("   frozen pose: no refit, no TLAS rebuild, wind bytes and depth identical")
        }
        player.settings.quality=2
        for exact in [true,false] {
            mode = exact ? .exact : .transition
            let dt:Float=exact ? 0:1.0/60.0
            print("Mode",exact ? "exact (tripod, dt=0, every sector refit)" : "gameplay (dt=1/60, quality 2, near + bounded far)")
            player.settings.wind=0;player.settings.rain=0
            let calm=try draw(exact ? "exact-dry":"play-dry",dt,time:1)
            try repeatPose(exact ? "exact-dry-later":"play-dry-later",4.735,0,0,dt)
            player.settings.wind=0.92;player.settings.rain=0
            let gust=try draw(exact ? "exact-gust":"play-gust",dt,time:4.735)
            if !exact && bench018 {try compareBuildPaths("full-resync")}
            try movement("wind only",calm,gust)
            player.settings.wind=0.92;player.settings.rain=1
            let wet=try draw(exact ? "exact-rain":"play-rain",dt,time:4.735)
            let drop=zip(gust,wet).map{$0.y-$1.y}.reduce(0,+)/Float(tips.count)
            guard drop>0.0001 else {throw Failure("Rain did not weigh down the palm tips")}
            print(String(format:"rain mean sag %.3f mm",drop*1000))
            let later=try draw(exact ? "exact-storm":"play-storm",dt,time:5.235)
            try movement("time only",wet,later)
            try repeatPose(exact ? "exact-frozen":"play-frozen",5.235,0.92,1,dt)
            if !exact {
                try steady("steady-60fps",1.0/60.0,30,0.12,0.5)
                try steady("steady-12fps",1.0/12.0,24,0.30,1.8)
            }
        }
        print("Wind check passed",build)
    }
    static func main() {
        do {try verify()} catch {
            FileHandle.standardError.write(Data("Wind check failed: \(error)\n".utf8))
            exit(1)
        }
    }
}
