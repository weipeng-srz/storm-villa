import Foundation
import simd

@main enum VerifyOptions {
    static func main() throws {
        let domain="studio.caperain.tests."+UUID().uuidString
        let store=UserDefaults(suiteName:domain)!
        defer {store.removePersistentDomain(forName:domain)}
        var config=GameOptions()
        for item in Adjustment.allCases {
            for point:Float in [0,0.5,1] {
                item.apply(point,to:&config)
                let shown=item.read(config)
                guard abs(Float(shown.0)-point)<0.001,!shown.1.isEmpty else {throw Failure("Slider \(item)")}
                config.save(store)
                guard GameOptions.read(store)==config else {throw Failure("Setting \(item) not retained")}
            }
        }
        var invalid=config
        invalid.resolution=42
        invalid.save(store)
        guard GameOptions.read(store)==config else{throw Failure("Invalid preset")}
        let root=URL(fileURLWithPath:CommandLine.arguments[1])
        let player=try Player(at:root)
        player.settings.windAngle=175;player.settings.hour=23.5
        player.setTime(620)
        var prev=player.frame(width:1920,height:1080,count:0,previous:I4,history:false,dt:1/60,lightCount:0)
        player.settings.windAngle = -175;player.settings.hour=0.5
        player.settings.lightning=true;player.settings.lightningRate=2
        player.settings.fov=68;player.settings.swell=0.01
        var flashes=0
        for step in 1...480 {
            player.advance(1/60)
            let f=player.frame(width:1920,height:1080,count:step,previous:prev.viewProj,history:true,dt:1/60,lightCount:0)
            let d=SIMD2(f.door.z-prev.door.z,f.door.w-prev.door.w)
            if player.state.events&128 != 0 {flashes+=1}
            guard length(d)<0.04 && length(d)>0.035,f.weather.x < -0.99,
                  (f.environment.w>=23.499 || f.environment.w<=0.501),
                  f.environment.y>0,f.environment.y<prev.environment.y
            else{throw Failure("Wind, midnight or wave discontinuity at frame \(step)")}
            prev=f
        }
        guard flashes==1,abs(player.camera.baseFov-68)<0.01 else{throw Failure("Timed storm event or field of view")}
        player.frozen=true
        let at=player.time
        player.advance(2)
        let shot=try player.still(at:root,wallpaper:false)
        guard player.time==at,shot.time==at,player.camera.forward==shot.camera.forward,
              shot.mixed==player.mixed else {throw Failure("Photo framing / simulation clock")}
        print("\(Adjustment.allCases.count) settings, saved endpoints, invalid settings, midnight, wind reversal, flash timing, FOV, still camera OK")
        let scene=try Player(at:root)
        var hold=PausedDrawing()
        func retained(_ w:Int=1920)->Bool {hold.hold(scene,width:w,height:1080,sourceWidth:1920,sourceHeight:1080)}
        _=scene.frame(width:1920,height:1080,count:0,previous:I4,history:false,dt:1/60,lightCount:0)
        for _ in 0..<100 {
            scene.advance(1/60)
            guard !retained() else{throw Failure("Live storm stalled")}
        }
        scene.frozen=true
        for _ in 0..<600 {scene.advance(1/60);_=retained()}
        guard retained(),!retained(1919),!retained() else{throw Failure("Pause / resize")}
        for _ in 0...PausedDrawing.settleFrames { _=retained() }
        guard retained() else{throw Failure("Did not settle")}
        scene.input.pan=0.2;scene.advance(1/60)
        guard !retained() else{throw Failure("Frozen pan")}
        for _ in 0...PausedDrawing.settleFrames { _=retained() }
        guard retained() else{throw Failure("Unstable pause")}
        scene.disturb(1,2)
        guard !retained() else{throw Failure("Wake lost")}
        scene.frozen=false
        guard !retained() else{throw Failure("Resume")}
        print("Active rain, settled pause, resize, look, disturbance and resume OK")
        let meter=AdaptiveScale()
        for mode in 0...3 {
            let original=meter.request(width:1920,height:1080,quality:mode)
            for _ in 0..<65 {meter.record(48,for:original.1)}
            let reduced=meter.request(width:1920,height:1080,quality:mode)
            guard reduced.0<original.0,reduced.0 >= [0.5,0.625,0.75,0.875][mode] else{throw Failure("Budget scaling")}
            for _ in 0..<180 {meter.record(6,for:original.1)}
            guard meter.request(width:1920,height:1080,quality:mode)==reduced else{throw Failure("Stale timing accepted")}
            for _ in 0..<180 {meter.record(6,for:reduced.1)}
            guard meter.request(width:1920,height:1080,quality:mode).0>reduced.0 else{throw Failure("Budget recovery")}
            meter.reset()
        }
        print("4 modes, overshoot, timing invalidation, hysteresis and recovery OK (synthetic timings)")
    }
}
