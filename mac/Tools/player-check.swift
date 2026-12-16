import Foundation
import simd
@main enum PlayerCheck {
    static func main() throws {
        let game=try Player(at:URL(fileURLWithPath:CommandLine.arguments[1]))
        guard MemoryLayout<FrameData>.stride==384 && MemoryLayout<Rig>.stride==80 else {throw Failure("MSL packing mismatch")}
        var locations=Set<Int>()
        for index in 0...19 {
            game.action("snap",index);game.advance(0)
            let snap=game.state
            guard snap.place==index && snap.position.y>0 else {throw Failure("Invalid viewpoint "+String(index))}
            let transform=snap.matrix(1920,1080,.zero)
            let pos=Vec4(snap.position+snap.forward*0.72,1)
            guard length(transform.inverse*(transform*pos)-pos)<0.003 else {throw Failure("projection")}
            locations.insert(index)
        }
        game.action("snap",6);game.advance(0)
        game.settings.renderScale=0.75
        game.settings.rain=0
        let saturated=game.wetness
        for _ in 0..<60 { game.advance(1/60) }
        guard game.wetness<saturated && game.wetness>0.85 && game.state.air.y>0.8 else{throw Failure("Retained film")}
        let root=URL(fileURLWithPath:CommandLine.arguments[1])
        let live=game.state
        let now=game.time
        let landscape=try game.still(at:root,wallpaper:false)
        let portrait=try game.still(at:root,wallpaper:true)
        guard landscape.time==now && portrait.time==now && landscape.travel==game.travel &&
            portrait.travel==game.travel && landscape.camera.position==live.position &&
            landscape.camera.forward==live.forward && landscape.camera.place==live.place &&
            portrait.camera.fixedCover && portrait.camera.place==0 && landscape.settings.quality==3 &&
            landscape.wetness==game.wetness && portrait.wetness==game.wetness &&
            landscape.settings.renderScale==1 && portrait.settings.renderScale==1 &&
            portrait.settings.quality==3 && game.state.place==6 && game.settings.quality==2 &&
            game.settings.renderScale==0.75
        else{throw Failure("Capture changed the running game")}
        let A=portrait.frame(width:2160,height:3840,count:1,previous:I4,history:false,dt:0,lightCount:0,tripod:true)
        let B=portrait.frame(width:2160,height:3840,count:2,previous:A.viewProj,history:true,dt:0,lightCount:0,tripod:true)
        guard A.eye==B.eye && A.eye.w==now && A.viewProj.columns.2 != B.viewProj.columns.2 &&
              A.optics.w==1 && B.optics.w==1 else{throw Failure("Photo samples")}
        let C=game.frame(width:1920,height:1080,count:0,previous:I4,history:false,dt:1/60,lightCount:0)
        let D=game.frame(width:1920,height:1080,count:1,previous:C.viewProj,history:true,dt:1/60,lightCount:0)
        guard C.viewProj==D.viewProj && C.optics.w==0 && D.optics.w==0 && C.lens.x>1 &&
              C.weather.z==game.wetness && C.weather.z>0 && C.climate.x<0.011 && C.climate.x>0 else{throw Failure("Live lens or moisture")}
        game.settings.rain=1
        for _ in 0..<360 {game.advance(1/60)}
        guard game.wetness>0.999 else{throw Failure("Rewetting")}
        game.action("snap",0);game.advance(0)
        game.action("tour")
        var route=Set<Int>()
        for _ in 0..<2465 {
            game.advance(1/30);route.insert(game.state.place)
        }
        guard route==Set(0...5) && !game.state.touring else {throw Failure("Tour incomplete "+String(describing:route))}
        print(locations.count,"positions, wet film, exposure, both photo lenses, fixed live samples and the 82s route verified")
    }
}
