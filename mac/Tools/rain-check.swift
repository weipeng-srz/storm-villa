// swiftc -O mac/Sources/{World,Forest,ForestPanels,Navigation,Player,Rain}.swift mac/Tools/rain-check.swift -o .mac-build/rain-check
// EXPECTED_BUILD=cr-... CAPE_RESOURCES=mac/Build/岬雨.app/Contents/Resources .mac-build/rain-check
// With no resource override, use the unpacked development scene and shaders.
import Foundation
import Metal
import simd

@main enum RainCheck {
    struct Result {
        var lit=0, slopes=0, positive=0, negative=0
        var total:Double=0, variance:Double=0
    }
    static func main() {
        do {
            let gpu=try checked(MTLCreateSystemDefaultDevice(),"GPU unavailable")
            let env=ProcessInfo.processInfo.environment
            let resource=env["CAPE_RESOURCES"]
            let root=URL(fileURLWithPath:resource ?? ".mac-build/scenery")
            var shader:String?
            if resource != nil {
                struct Stamp:Decodable {let id:String}
                let data=try Data(contentsOf:root.appendingPathComponent("build.json"))
                let id=try JSONDecoder().decode(Stamp.self,from:data).id
                if let expected=env["EXPECTED_BUILD"],expected != id {throw Failure("Unexpected build "+id)}
                shader=try String(contentsOf:root.appendingPathComponent("lighting.metal"),encoding:.utf8)
                print("Rain check",id)
            } else if env["EXPECTED_BUILD"] != nil { throw Failure("Specify CAPE_RESOURCES for a signed build") }
            let world=try World(gpu,path:root)
            #if RAIN_SCENE
            let names=["Shared","Botany","Gallery","House","Kitchen","Clouds","Surfaces","Paving","Water","Ocean","Rain","Droplets","Cove","Pipeline","Reflections","Light","Transport","Glazing","Film"]
            var source=try shader ?? names.map {try String(contentsOfFile:"mac/Shaders/"+$0+".metal",encoding:.utf8)}.joined(separator:"\n")
            if ProcessInfo.processInfo.environment["SEA_MASK"]=="1" {
                source=source.replacingOccurrences(of:"s.transmission=saturate(opacity);",with:"s.transmission=1.f;s.ao=0.f;s.emission=float3(opacity,0.f,1.f-opacity);")
            }
            guard commandArgs.count>2 else {throw Failure("Specify a folder and one or more views")}
            let folder=URL(fileURLWithPath:commandArgs[1])
            if commandArgs[2]=="macro" {
                try details(world,source,folder)
            }else{
                try renderChecks(world:world,source:source,folder:folder,views:Array(commandArgs.dropFirst(2)))
            }
            #else
            try checks(world,shader)
            #endif
        } catch { print("Rain check failed:",error);exit(1) }
    }

    #if RAIN_SCENE
    // A low, oblique macro view makes disconnects between the ring, spray,
    // refraction field and contact point much easier to spot.
    static func details(_ world:World,_ source:String,_ folder:URL) throws {
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let env=ProcessInfo.processInfo.environment
        let w=Int(env["W"] ?? "") ?? 1440,h=Int(env["H"] ?? "") ?? 810
        let player=try Player(at:world.path)
        let renderer=try Renderer(world,source:source)
        let dst=try texture(world.device,w,h,.bgra8Unorm,"Rain detail",usage:[.shaderRead,.shaderWrite],shared:true)
        player.settings.quality=Int(env["LEVEL"] ?? "") ?? 3
        player.settings.rain=Float(env["RAIN"] ?? "") ?? 1
        player.settings.wind=Float(env["WIND"] ?? "") ?? 0.92
        let views:[(String,Vec3,Vec3,Float)]=[
            ("pool",Vec3(3.98,0.39,5.12),Vec3(3.53,0,3.86),0.79),
            ("steps",Vec3(5.01,1.2,2.08),Vec3(4.62,0,0.25),0.92),
            ("stone",Vec3(8.26,0.45,-0.63),Vec3(7.08,0,-1.82),0.83),
            ("court",Vec3(4.75,1.84,-6.86),Vec3(3.95,0.96,-8.74),0.78),
            ("glazing",Vec3(12.57,2.06,-10.68),Vec3(12.13,1.95,-11.34),0.8),
            ("window",Vec3(15.97,2.07,1.21),Vec3(15.66,2.04,1.56),0.92),
            ("eaves",Vec3(12.01,1.81,1.23),Vec3(14.82,3.12,1.52),1)]
        for (name,eye,target,zoom) in views {
            var lens=PlayerState()
            let delta=target-eye
            lens.position=eye
            lens.yaw=atan2(-delta.x,-delta.z)
            lens.pitch=atan2(delta.y,hypot(delta.x,delta.z))
            lens.zoom=zoom
            player.stand=lens
            player.setTime(Float(env["TIME"] ?? "") ?? 4.73)
            let dt=Float(env["DT"] ?? "") ?? 0.016
            for frame in 0..<max(1,Int(env["N"] ?? "") ?? 4) {
                player.advance(frame==0 ? 0:dt)
                _=try renderer.draw(player,dt,to:dst,sync:true)
            }
            try saveFrame(dst,to:folder.appendingPathComponent(name+".png"))
            print(name,player.camera.position)
        }
    }
    #endif

    static func checks(_ world: World,_ packaged:String?) throws {
        let gpu=world.device
        let shader=try packaged ?? ["Shared","Surfaces","Paving","Water","Rain","Droplets"].map {
            try String(contentsOfFile:"mac/Shaders/"+$0+".metal",encoding:.utf8)
        }.joined(separator:"\n")
        // Sample the actual pane function at millimetre resolution. Probe
        // a low windward bay, the top of that bay, and the leeward lounge.
        let glassProbe="""

        kernel void samplePanes(constant Frame &f [[buffer(0)]], device float4 *values [[buffer(1)]],
                                uint2 id [[thread_position_in_grid]]) {
            float2 st=(float2(id)+.5f)*.001f;
            float3 bay=float3(15.665f,1.24f+st.y,1.32f+st.x);
            float3 top=bay+float3(0,2.2f,0);
            float3 back=float3(1.32f+st.x,3.86f+st.y,18.6f);
            values[id.x+512*id.y]=float4(
                paneFilm(bay.zy,bay,true,1.f,f).z,
                paneFilm(top.zy,top,true,1.f,f).z,
                paneFilm(back.xy,back,false,1.f,f).z,
                paneFilm(bay.zy,bay,true,14.f,f).z);
        }
        """
        let library=try gpu.makeLibrary(source:shader+glassProbe,options:nil)
        let rain=try Rain(world:world,library:library)
        let frames=try checked(gpu.makeBuffer(length:3072,options:.storageModeShared),"Frames")
        let panes=try gpu.makeComputePipelineState(function:checked(library.makeFunction(name:"samplePanes"),"Window probe"))
        let pixels=512*512
        let sample=try checked(gpu.makeBuffer(length:pixels*MemoryLayout<Vec4>.stride,options:.storageModeShared),"Window field")
        func windows(_ amount:Float,_ t:Float) throws -> Vec4 {
            var frame=FrameData()
            frame.eye.w=t
            frame.climate=Vec4(amount,0.92,1,1)
            frame.weather=Vec4(0.902,-0.431,amount,0.52)
            let cmd=try checked(world.queue.makeCommandBuffer(),"Window command")
            let compute=try checked(cmd.makeComputeCommandEncoder(),"Window encoder")
            compute.setComputePipelineState(panes)
            frames.contents().initializeMemory(as:UInt8.self,repeating:0,count:1024)
            frames.contents().storeBytes(of:frame,as:FrameData.self)
            compute.setBuffer(frames,offset:0,index:0)
            compute.setBuffer(sample,offset:0,index:1)
            compute.dispatchThreads(MTLSize(width:512,height:512,depth:1),
                                    threadsPerThreadgroup:MTLSize(width:16,height:8,depth:1))
            compute.endEncoding()
            cmd.commit();cmd.waitUntilCompleted()
            if let error=cmd.error {throw error}
            let data=sample.contents().assumingMemoryBound(to:Vec4.self)
            var coverage=Vec4.zero
            for i in 0..<pixels {coverage+=data[i]}
            return coverage/Float(pixels)
        }
        let dryPane=try windows(0,4.73),bay=try windows(1,4.73),later=try windows(1,6.04)
        print("Glass film mean coverage (windward, soffit, leeward, far film)",bay)
        guard dryPane == .zero,bay.x>0.0001,bay.x<0.05,bay.x>bay.y,bay.x>bay.z,
              bay.w>0.01,bay.w>bay.y*4,
              later.x != bay.x else {throw Failure("Glass exposure, filtering or timing mismatch")}
        let w=1024,h=576
        func target(_ format:MTLPixelFormat) throws -> MTLTexture {
            let desc=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:format,width:w,height:h,mipmapped:false)
            desc.usage=[.renderTarget,.shaderRead]
            desc.storageMode = format == .depth32Float ? .private:.shared
            return try checked(gpu.makeTexture(descriptor:desc),"Test target")
        }
        let image=try target(.rgba16Float),depth=try target(.depth32Float)
        let sampleSize=192
        let sampleBytes=sampleSize*sampleSize*8
        let probe=try checked(gpu.makeBuffer(length:sampleBytes,options:.storageModeShared),"Wave readback")
        var seq=0
        @discardableResult
        func run(_ name:String, eye:Vec3=Vec3(4.52,1.37,5.18),pitch:Float = -0.36,
                 distance:Float=0, quality:Int=2, rate:Float=1, time:Float=4.73, wake:Bool=false) throws -> Result {
            let offset=1024*(seq%3)
            seq+=1
            var view=PlayerState()
            view.position=eye
            view.pitch=pitch
            var f=FrameData()
            f.viewProj=view.matrix(w,h,.zero)
            f.invViewProj=f.viewProj.inverse
            f.eye=Vec4(eye,time)
            f.optics.x=time // wake clock; independent of frozen eye.w
            f.gaze=Vec4(view.forward,1/60)
            f.climate=Vec4(rate,0.92,1,1)
            f.weather=Vec4(0.902,-0.431,min(1,rate),0.52)
            f.lens=Vec4(1,Float(quality),0,0.92*2.45*time)
            f.door=Vec4(0,0,f.weather.x*f.lens.w,f.weather.y*f.lens.w)
            f.viewport=Vec4(Float(w),Float(h),1/Float(w),1/Float(h))
            f.stats=UVec(0,UInt32(world.config.lights.count),0,0)
            let memory=frames.contents().advanced(by:offset)
            memory.initializeMemory(as:UInt8.self,repeating:0,count:1024)
            memory.storeBytes(of:f,as:FrameData.self)
            if wake {
                let pt=eye+3.08*view.forward
                let mark=Vec4(pt.x,pt.z,time-0.104,0.36)
                memory.advanced(by:MemoryLayout<FrameData>.stride).storeBytes(of:mark,as:Vec4.self)
            }
            let cmd=try checked(world.queue.makeCommandBuffer(),"Validation command")
            let atlas=try rain.rings(cmd,frames:frames,offset:offset)
            let pass=MTLRenderPassDescriptor()
            let c=pass.colorAttachments[0]!
            c.texture=image;c.loadAction = .clear;c.storeAction = .store
            c.clearColor=MTLClearColor(red:0,green:0,blue:0,alpha:1)
            pass.depthAttachment.texture=depth
            pass.depthAttachment.loadAction = .clear
            pass.depthAttachment.storeAction = .store
            if distance>0 {
                let z=f.viewProj*Vec4(eye+distance*view.forward,1)
                pass.depthAttachment.clearDepth=Double(z.z/z.w)
            } else {pass.depthAttachment.clearDepth=0}
            let clear=try checked(cmd.makeRenderCommandEncoder(descriptor:pass),"Clear")
            clear.endEncoding()
            try rain.draw(cmd,frames:frames,offset:offset,depth:depth,hdr:image)
            let blit=try checked(cmd.makeBlitCommandEncoder(),"Readback")
            let side=min(sampleSize,atlas.width)
            let origin=atlas.width==1 ? MTLOrigin(x:0,y:0,z:0):MTLOrigin(x:240,y:300,z:0)
            blit.copy(from:atlas,sourceSlice:0,sourceLevel:0,sourceOrigin:origin,
                      sourceSize:.init(width:side,height:side,depth:1),to:probe,
                      destinationOffset:0,destinationBytesPerRow:sampleSize*8,destinationBytesPerImage:sampleBytes)
            blit.endEncoding()
            cmd.commit();cmd.waitUntilCompleted()
            if let error=cmd.error {throw error}
            var result=Result()
            var pixels=[SIMD4<Float16>](repeating:.zero,count:w*h)
            image.getBytes(&pixels,bytesPerRow:w*8,from:MTLRegionMake2D(0,0,w,h),mipmapLevel:0)
            for p in pixels {
                guard p.x.isFinite,p.y.isFinite,p.z.isFinite,p.w>=0,p.w<=1 else {throw Failure(name+" invalid HDR")}
                if max(p.x,p.y,p.z)>0.002 {
                    guard p.w<1 else {throw Failure(name+" missing coverage")}
                    result.lit+=1
                }
                result.total+=Double(p.x)+Double(p.y)+Double(p.z)
            }
            let data=probe.contents().assumingMemoryBound(to:SIMD4<Float16>.self)
            for i in 0..<side*side {
                let p=data[i]
                guard p.x.isFinite,p.y.isFinite,p.z.isFinite,p.w.isFinite,p.z>=0 else {throw Failure(name+" invalid atlas")}
                if p.z>0.0001 {result.slopes+=1}
                if p.x>0.001 {result.positive+=1}
                if p.x < -0.001 {result.negative+=1}
                result.variance+=Double(p.z)
            }
            let ms=(cmd.gpuEndTime-cmd.gpuStartTime)*1000
            print(name,atlas.width,result.lit,result.slopes,String(format:"RGB %.2f variance %.2f GPU %.3f ms",result.total,result.variance,ms))
            return result
        }
        print(gpu.name,"case atlas lit-pixels slopes")
        for quality in 0...3 {
            let p=try run("pool-\(quality)",quality:quality)
            guard p.lit>64,p.positive>64,p.negative>64 else{throw Failure("No rain at quality \(quality)")}
        }
        let dry=try run("dry",rate:0)
        let light=try run("light",rate:0.14)
        let full=try run("storm")
        let next=try run("next",time:4.746)
        let tap=try run("dry-wake",rate:0,wake:true)
        guard dry.total==0,dry.variance==0,tap.lit>0,light.total>0,
              full.total>light.total,full.variance>light.variance,
              next.variance != full.variance,next.total != full.total else {throw Failure("Time, intensity or wake mismatch")}
        // The whole entrance court receives impacts, including the middle
        // of the open paving. Test the baked sites and the actual depth pass
        // independently. A visible high-altitude curtain cannot pass this test.
        let sites=world.splashes.contents().assumingMemoryBound(to:Float.self)
        var tiles=[Int](repeating:0,count:8)
        for i in stride(from:0,to:world.splashes.length/MemoryLayout<Float>.stride,by:7) {
            let x=sites[i],z=sites[i+2]
            guard sites[i+6]==0 || sites[i+6]==1 else {throw Failure("Unknown impact surface")}
            if x>=2 && x<6 && z >= -9.5 && z < -7.5 {
                guard abs(sites[i+1]-0.96)<0.001,sites[i+6]==0 else {throw Failure("Incorrect impact height")}
                tiles[Int(x-2)+4*Int(z+9.5)]+=1
            }
        }
        print("Open court contacts per square metre",tiles)
        guard tiles.allSatisfy({ $0>20 }) else {throw Failure("Open court missing impact sites")}
        var exposed=0
        for i in 0..<3 {
            let patch=try run("court-ground-\(i)",eye:Vec3(4.03,1.63,-8.42),pitch:-1.46,
                              distance:0.88,time:4.73+Float(i)*0.131)
            exposed+=patch.lit
        }
        guard exposed>24 else {throw Failure("Rain blocked above open paving")}
        let rooms:[(String,Vec3,Float)]=[("lounge",Vec3(5.8,5.3,23),2),
                                      ("court",Vec3(9,2.3,-14),2),
                                      ("wing",Vec3(20,2.3,0),2),
                                      ("gym",Vec3(19.25,5.9,22.22),2),
                                      ("court-soffit",Vec3(9.08,2.32,-10.63),0.4),
                                      ("lounge-soffit",Vec3(5.8,5.28,17.8),0.34)]
        for (label,eye,depth) in rooms {
            let here=try run(label+"-inside",eye:eye,pitch:0,distance:depth)
            let there=try run(label+"-outside",eye:eye,pitch:0)
            guard here.total==0,there.lit>0 else {throw Failure(label+" shelter mismatch")}
        }
        print("Rain checks complete")
    }
}
