import AppKit
import Metal
import Foundation
import simd

private struct Revision:Decodable { let id:String }
let buildID:String = {
    guard let url=Bundle.main.url(forResource:"build",withExtension:"json"),
          let data=try? Data(contentsOf:url),
          let build=try? JSONDecoder().decode(Revision.self,from:data) else{return "development"}
    return build.id
}()

func requireBuild()throws {
    if let requested=ProcessInfo.processInfo.environment["EXPECTED_BUILD"],requested != buildID {
        throw Failure("Requested build "+requested+", running "+buildID)
    }
}

func saveFrame(_ texture:MTLTexture, to url:URL)throws{
    let w=texture.width,h=texture.height
    var bytes=[UInt8](repeating:0,count:w*h*4)
    texture.getBytes(&bytes,bytesPerRow:w*4,from:MTLRegionMake2D(0,0,w,h),mipmapLevel:0)
    let source=try checked(CGDataProvider(data:Data(bytes) as CFData),"Pixel data")
    let space=CGColorSpace(name:CGColorSpace.sRGB)!
    let info=CGBitmapInfo.byteOrder32Little.union(.init(rawValue:CGImageAlphaInfo.premultipliedFirst.rawValue))
    let cg=try checked(CGImage(width:w,height:h,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:w*4,space:space,bitmapInfo:info,provider:source,decode:nil,shouldInterpolate:false,intent:.defaultIntent),"Capture")
    let ext=url.pathExtension
    let data=try checked(NSBitmapImageRep(cgImage:cg).representation(using:ext=="jpg" ? .jpeg:.png,properties:[.compressionFactor:0.955]),"File encoding")
    try data.write(to:url,options:.atomic)
}
// World-space reference lenses can be reused across scenes without
// changing the player path, collision tests or the heights of the beds.
private let gardens:[String:(Vec3,Vec3,Float)]=[
    "approach":(Vec3(5.2,1.65,-0.09),Vec3(5.58,0.84,-3.68),0.97),
    "poolRake":(Vec3(4.59,1.70,8.52),Vec3(1.00,0,1.60),1),
    "poolDown":(Vec3(4.59,1.70,8.52),Vec3(3.58,0,8.025),1),
    "courtGlass":(Vec3(5.54,2.02,-3.435),Vec3(8.35,2.87,-11.352),1),
    "insideSea":(Vec3(20.33,6.14,7.56),Vec3(4.57,5.05,4.30),1),
    "entrySea":(Vec3(9.075,2.66,-14.26),Vec3(-1.285,2.22,0),1),
    "wood":(Vec3(20.362,2.66,8.456),Vec3(19.286,1.755,9.36),0.685),
    "pillow":(Vec3(11.75,6.14,-17.97),Vec3(10.1,5.31,-19.019),0.724),
    "stone":(Vec3(3.896,5.4,20.866),Vec3(3.671,4.121,21.795),0.698),
    "dew":(Vec3(5.211,3.658,9.512),Vec3(5.501,2.936,8.714),0.644),
    "bluff":(Vec3(-1.872,2.105,-4.152),Vec3(-3.682,-0.745,-6.824),0.756),
    "orchid":(Vec3(4.612,1.767,-2.577),Vec3(3.955,1.756,-3.531),0.684),
    "border":(Vec3(5.229,1.70,-1.811),Vec3(3.098,1.384,-3.919),1),
    "stairs":(Vec3(5.150,1.7,7.29),Vec3(6.30,3.702,11.121),1),
    "fig":(Vec3(3.30,5.63,-8.40),Vec3(3.65,5.83,-10.892),0.72),
    "palm":(Vec3(1.67,4.72,-0.33),Vec3(-3.04,5.21,-7.94),0.82)
]
func renderChecks(world:World,source:String,folder:URL,views:[String])throws{
    try requireBuild()
    try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
    let env=ProcessInfo.processInfo.environment
    let width=Int(env["W"] ?? "") ?? 1440
    let height=Int(env["H"] ?? "") ?? 810
    guard (16...8192).contains(width),(16...8192).contains(height),width*height<=34000000 else{throw Failure("Capture dimensions")}
    let stamp=folder.appendingPathComponent("capture.json")
    if FileManager.default.fileExists(atPath:stamp.path),buildID != "development" {
        throw Failure("Use a new folder to avoid mixing captures")
    }
    let options=env.filter { ["W","H","LEVEL","N","JPG","STEPS","DT","FREEZE","TIME","RAIN","WIND","EV","DAYLIGHT","LIGHT","SCALE","HOUR","ANGLE","CLOUDS","SWELL","MIST","FOV","CAPE_NO_STILL","CAPE_NO_FINE_LEAVES","CAPE_NO_ROOM_CACHE","CAPE_NO_BOUNCE_CACHE","CAPE_NO_LAMP_CACHE"].contains($0.key) }
    print("Build",buildID,"·",world.device.name)
    let player=try Player(at:world.path)
    let renderer=try Renderer(world,source:source)
    let dst=try texture(world.device,width,height,.bgra8Unorm,"Camera",usage:[.shaderRead,.shaderWrite],shared:true)
    player.settings.rain=Float(env["RAIN"] ?? "") ?? 1
    player.settings.wind=Float(env["WIND"] ?? "") ?? 0.92
    player.settings.daylight=Float(env["DAYLIGHT"] ?? "") ?? 1
    player.settings.lamplight=Float(env["LIGHT"] ?? "") ?? 1
    func option(_ name:String,_ fallback:Float,_ limits:ClosedRange<Float>)throws->Float {
        guard let raw=env[name] else{return fallback}
        guard let number=Float(raw),limits.contains(number) else{throw Failure("Invalid "+name)}
        return number
    }
    player.settings.windAngle=try option("ANGLE",player.settings.windAngle,-180...180)
    player.settings.clouds=try option("CLOUDS",player.settings.clouds,0...1)
    player.settings.swell=try option("SWELL",1,0...2)
    player.settings.mist=try option("MIST",1,0...2)
    player.settings.hour=try option("HOUR",18.5,0...24)
    player.settings.fov=try option("FOV",55.2,35...82)
    player.settings.exposure=Float(env["EV"] ?? "") ?? 1
    player.settings.quality=Int(env["LEVEL"] ?? "") ?? 2
    let scale=Float(env["SCALE"] ?? "1") ?? .nan
    guard (0.5...1).contains(scale),scale==1 || renderer.supportsMetalFX else{throw Failure("MetalFX scale unavailable")}
    player.settings.renderScale=scale
    let frames=max(1,Int(env["N"] ?? "") ?? 1)
    guard (0...3).contains(player.settings.quality) else{throw Failure("Unknown quality setting")}
    var metadata:[String:Any]=["build":buildID,"gpu":world.device.name,"width":width,"height":height,
        "inputWidth":Int((Float(width)*scale).rounded()),"inputHeight":Int((Float(height)*scale).rounded()),"scale":scale,
        "quality":player.settings.quality,"samples":frames,"angles":views,"options":options,
        "created":ISO8601DateFormatter().string(from:Date())]
    let settings=player.settings
    metadata["weather"]=["rain":settings.rain,"wind":settings.wind,"windAngle":settings.windAngle,
        "clouds":settings.clouds,"swell":settings.swell,"mist":settings.mist,"hour":settings.hour,
        "daylight":settings.daylight,"lamplight":settings.lamplight]
    var poses=[String:Any]()
    for view in views{
        player.setTime(Float(env["TIME"] ?? "") ?? 4.735)
        player.cover=view=="cover"
        player.stand=nil
        if let (eye,target,zoom)=gardens[view] {
            let start=["insideSea":15,"entrySea":6,"wood":11,"pillow":8,"stone":5][view] ?? 0
            player.action("snap",start)
            player.advance(0)
            var lens=player.state
            let delta=target-eye
            lens.position=eye;lens.yaw=atan2(-delta.x,-delta.z)
            lens.pitch=atan2(delta.y,hypot(delta.x,delta.z));lens.zoom=zoom
            player.stand=lens
        }else if player.cover {player.action("snap",0)}
        else if let index=Int(view), index>0 && index<=world.config.locations.count {player.action("snap",index-1)}
        else{throw Failure("Invalid view "+view)}
        var elapsed:[Double]=[]
        for i in 0..<frames{
            let step=Float(env["DT"] ?? "") ?? 0.016
            player.advance(i==0 || env["FREEZE"]=="1" ? 0:step)
            if i==0 {
                let lens=player.camera
                let m=lens.matrix(width,height,.zero)
                let v=cross(Vec3(m[0].y,m[1].y,m[2].y),lens.forward)
                let pose:[String:Any]=["position":[lens.position.x,lens.position.y,lens.position.z],
                    "yaw":lens.yaw,"pitch":lens.pitch,"roll":lens.roll,"zoom":lens.zoom,
                    "verticalFovDegrees":2*atan(1/length(v))*180/Float.pi,
                    "viewProjection":(0..<4).flatMap{ x in (0..<4).map{ y in m[x][y] }}]
                poses[view]=pose
            }
            let ms=try renderer.draw(player,step,to:dst,sync:true)
            elapsed.append(ms)
            if env["STEPS"]=="1" {try saveFrame(dst,to:folder.appendingPathComponent(view+String(format:"-%03d.png",i+1)))}
        }
        if env["PROFILE"]=="1" {
            print("Final submitted",view,renderer.lastDrawCalls,renderer.lastTriangles,renderer.lastRainParticles,renderer.lastRefitTriangles)
        }
        let filename=view+((env["JPG"] ?? "0")=="1" ? ".jpg":".png")
        try saveFrame(dst,to:folder.appendingPathComponent(filename))
        print("GPU",view,width,height,"ms",elapsed.prefix(2).map{String(format:"%.1f",$0)}, "last",String(format:"%.1f",elapsed.last!))
    }
    metadata["poses"]=poses
    try JSONSerialization.data(withJSONObject:metadata,options:[.sortedKeys,.prettyPrinted]).write(to:stamp,options:.atomic)
}
