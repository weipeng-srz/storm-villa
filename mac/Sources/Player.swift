import Foundation
import simd


struct GameOptions:Codable,Equatable {
    var rain:Float=1,wind:Float=0.92,daylight:Float=1,lamplight:Float=1
    var volume:Float=0.45, exposure:Float=1, quality=2
    var lightning=false, muted=false, headBob=true
    var renderScale:Float=1
    var hour:Float=18.5, windAngle:Float = -25.53973, clouds:Float=0.87, swell:Float=1, mist:Float=1
    var lightningRate:Float=1
    var oceanVolume:Float=1, rainVolume:Float=1, windVolume:Float=1
    var roomVolume:Float=1, stepVolume:Float=1, thunderVolume:Float=1
    var speed:Float=1.5, sensitivity:Float=1, fov:Float=55.2, motion:Float=1, inertia:Float=0
    var resolution=0, photoSize=0, photoSamples=16
    var dynamicScale=false, fullScreen=false
    var resolutionName:String { renderModeLabel }
    var photoLabel:String { photoSize==0 ? "4K":"8K" }
    var longEdge:Int {photoSize==0 ? 3840:7680}
    static let resolutionNames=["自适应窗口","1080p","1440p","Retina","4K"]
    // Persistence, schema and salvage live in Adjustments.swift (SettingsStore/
    // SettingsSchema). `saved` still returns nil until a valid preference has
    // been written, so first launch can apply the device-adaptive default; a
    // repaired record counts as saved and keeps every field it could decode.
    // Motion-bounds certification (mac/Tools/room-bounds.mjs reconcileMotion)
    // parses this literal cap from Player.swift. SettingsSchema.amount is the
    // full-range source of truth; keep both at 0...2 when changing limits.
    private var valid:Bool {
        return [rain,wind,swell,mist,lamplight,motion,lightningRate,oceanVolume,rainVolume,
                windVolume,roomVolume,stepVolume,thunderVolume].allSatisfy{(0...2).contains($0)}
    }
    static func saved(_ store:UserDefaults = .standard)->Self? {SettingsStore.saved(store)}
    static func read(_ store:UserDefaults = .standard)->Self {SettingsStore.read(store)}
    func save(_ store:UserDefaults = .standard){guard valid else{return};_ = SettingsStore.save(self,to:store)}
    // First-launch policy for the interactive window. The baseline M4 16 GB /
    // 24 GB working-set tier ran quality 2 at 4.44 FPS in 1080p, far outside a
    // 60 Hz budget, while quality 0 + MetalFX balanced (2/3, 1280x720 -> 1080p)
    // was 40.65 FPS and quality 1 native was 22.51 FPS in the same 1080p
    // offscreen runs. Low-memory or non-Max/Ultra GPUs therefore start fluid
    // with a fixed 2/3 scale (not dynamic scaling, whose first slow frames can
    // oscillate the render size and rebuild targets); large unified-memory
    // Max/Ultra GPUs start at quality 1 native. A saved choice always wins:
    // this function is only consulted when no valid preference exists.
    static func adaptiveDefault(workingSetBytes: UInt64, deviceName: String, metalFX: Bool) -> Self {
        let highMemory = workingSetBytes >= (24 << 30)
        let premium = deviceName.contains("Max") || deviceName.contains("Ultra")
        var options = Self()
        options.dynamicScale = false
        if highMemory && premium {
            options.quality = 1
            options.renderScale = 1
        } else {
            options.quality = 0
            options.renderScale = metalFX ? 2.0 / 3.0 : 1
        }
        return options
    }
    var direction:SIMD2<Float>{
        let a=windAngle*(Float.pi/180)
        return SIMD2<Float>(cos(a),sin(a))
    }
    // At 18:30, keep the reference exposure and neutral light balance.
    // Twilight fades much faster than the noon illuminance varies.
    var sky:Vec4 {
        let h=hour<=12 ? hour:24-hour
        func ramp(_ a:Float,_ b:Float)->Float {
            let t=max(0,min(1,(h-a)/(b-a)))
            return t*t*(3-2*t)
        }
        let twilight=ramp(3.5,5.5),sun=ramp(5.5,10.5)
        let tint=Vec3(0.70,0.84,1.13)*(1-twilight)+Vec3(repeating:twilight)+Vec3(0.057,0.018,-0.04)*sun
        return Vec4(tint,0.072+0.928*twilight+0.47*sun)
    }
    // Preserve the shortest arc across north and midnight. Every subsystem
    // reads the same interpolated values, including when a control is dragged.
    mutating func blend(towards target:Self,dt:Float){
        let prior=self
        self=target
        func damp(_ a:Float,_ b:Float,_ rate:Float,_ cycle:Float=0)->Float {
            var d=b-a
            if cycle>0 {d-=cycle*(d/cycle).rounded()}
            if abs(d)<0.0001 {return b}
            return a+d*(1-exp(-dt*rate))
        }
        rain=damp(prior.rain,rain,4.6)
        wind=damp(prior.wind,wind,1.8)
        windAngle=damp(prior.windAngle,windAngle,1.25,360)
        if windAngle>180 {windAngle-=360} else if windAngle < -180 {windAngle+=360}
        hour=damp(prior.hour,hour,1.8,24)
        if hour>24 {hour-=24} else if hour<0 {hour+=24}
        clouds=damp(prior.clouds,clouds,0.9)
        mist=damp(prior.mist,mist,1.4)
        swell=damp(prior.swell,swell,0.49)
        daylight=damp(prior.daylight,daylight,2.2)
        lamplight=damp(prior.lamplight,lamplight,4)
        exposure=damp(prior.exposure,exposure,6)
        fov=damp(prior.fov,fov,7)
        volume=damp(prior.volume,volume,12)
    }
}
struct PlayerState {
    var position=Vec3(5.59,5.4,14.03)
    var yaw:Float=asin(0.37), pitch:Float=0, roll:Float=0, zoom:Float=1
    var place=0, floor=0
    var fixedCover=false
    var entry=Vec4.zero, air=Vec4.zero
    var events=0, pace:Float=0
    var touring=false, seated=false
    var baseFov:Float=55.2
    var forward:Vec3 {Vec3(-sin(yaw)*cos(pitch),sin(pitch),-cos(yaw)*cos(pitch))}
    var side:Vec3 {Vec3(cos(yaw),0,-sin(yaw))}
    var up:Vec3 {cross(side,forward)}
    var fov:Float { baseFov * .pi / 180 * zoom }
    func matrix(_ width:Int,_ height:Int,_ jitter:SIMD2<Float>) -> Mat4 {
        let w=Float(width), h=Float(height)
        let a=side*cos(roll)+up*sin(roll)
        let b=up*cos(roll)-side*sin(roll)
        let front=forward
        let view=Mat4(Vec4(a.x,b.x,-front.x,0),Vec4(a.y,b.y,-front.y,0),
                      Vec4(a.z,b.z,-front.z,0),Vec4(-dot(a,position),-dot(b,position),dot(front,position),1))
        let narrow = max(0,min(1,(1.36-w/h)/0.7975))
        let vertical:Float = fixedCover ? 85.9 * .pi / 180 : fov*(1+0.45*narrow)
        let tangent=1/tan(vertical*0.5)
        let near:Float=0.035, far:Float=1248
        // Preserve the lens shift of the sea-facing reference as the
        // player leaves the terrace.
        let coast=0.5+0.5*cos(yaw-asin(0.37))
        let lift=max(0,min(1,(position.y-1.62)/3.78))*coast*(1-0.72*air.y)*cos(pitch)
        let shift:Float = fixedCover ? -0.132 : -(0.40064-0.278*narrow)*(0.36+0.64*lift)
        // Reversed Z puts the highest precision at distant mullions and reveals.
        let z=near/(far-near)
        let proj=Mat4(Vec4(tangent*h/w,0,0,0),Vec4(0,tangent,0,0),
                      Vec4(jitter.x*2/w,shift+jitter.y*2/h,z,-1),Vec4(0,0,far*z,0))
        return proj*view
    }
}
// Frame data is a POD prefix followed by 12 aligned float4 wave records.
struct FrameData {
    var viewProj=I4, invViewProj=I4, prevViewProj=I4
    var eye=Vec4.zero, gaze=Vec4.zero, viewport=Vec4.zero
    var climate=Vec4.zero, air=Vec4.zero, lens=Vec4.zero
    var door=Vec4.zero, weather=Vec4(0.902,-0.431,1,0.65)
    var stats=UVec.zero
    var optics=Vec4.zero
    var environment=Vec4(0.87,1,1,18.5), skyTint=Vec4(1,1,1,0)
}
// Motion-vector side buffer for temporal upscaling (031/032). Kept out of
// FrameData so the 384-byte main contract and wakes tail stay unchanged.
// prevViewProj/viewProj are unjittered; jitter.xy is the screen-space sample
// offset (-jit.x,+jit.y), z marks sampling active, w marks a history reset.
struct MotionFrame {
    var prevViewProj: Mat4 = I4
    var viewProj: Mat4 = I4
    var invViewProj: Mat4 = I4
    var viewport: Vec4 = .zero
    var jitter: Vec4 = .zero
    var flags: Vec4 = .zero
}
struct Inputs {
    var x:Float=0,z:Float=0,pan:Float=0,tilt:Float=0
    var fast=false
}
// Stop submitting identical frames after an explicit pause, but keep
// receiving input. The live storm never enters this path. Exact comparisons
// include adaptation, doors, camera inertia and pending environmental fades.
struct PausedDrawing {
    private struct Stamp:Equatable {
        let size:SIMD4<Int32>
        let position,lens,air,entry,clock:Vec4
        let direction:SIMD2<Float>
        let cover:Bool
        let environment:GameOptions
        let wakes:[Vec4]
        // Real-time age of the newest active ring. A paused click or footfall
        // keeps submitting while its ripple expands (2.7 s); once the last
        // ring has faded this drops to 0 and the 48-frame settle can resume.
        let wakeClock:Float
    }
    private var last:Stamp?
    private var consecutive=0
    static let settleFrames=48
    mutating func reset() {last=nil;consecutive=0}
    mutating func hold(_ p:Player,width:Int,height:Int,sourceWidth:Int,sourceHeight:Int)->Bool {
        guard p.frozen,!p.changed,width>0,height>0,sourceWidth>0,sourceHeight>0 else {
            reset();return false
        }
        let a=p.camera
        let b=Stamp(size:SIMD4(Int32(width),Int32(height),Int32(sourceWidth),Int32(sourceHeight)),
                    position:Vec4(a.position,a.air.y),lens:Vec4(a.yaw,a.pitch,a.roll,a.fov),
                    air:p.state.air,entry:p.state.entry,clock:Vec4(p.time,p.travel,p.wetness,p.adaptation),
                    direction:p.drift,cover:a.fixedCover,environment:p.mixed,wakes:p.wakes,
                    wakeClock:p.activeWakeClock)
        if last != b {last=b;consecutive=0;return false}
        // Allow the exposure/AA history to converge before retaining the
        // last drawable on the layer. Any change reopens submission now.
        if consecutive<Self.settleFrames {consecutive+=1;return false}
        return true
    }
}

final class Player {
    private let simulation:Navigation
    private(set) var state=PlayerState()
    private(set) var time:Float=0
    private(set) var travel:Float=0
    // Wake timestamps use their own real-time clock so a ring still expands
    // while the world clock is frozen by Space. In normal play it advances at
    // the same step as `time`; only a pause separates them.
    private(set) var wakeClock:Float=0
    private(set) var wakes=[Vec4](repeating:Vec4(0,0,-100,0),count:12)
    var settings=GameOptions()
    var cover=false { didSet { if cover != oldValue {changed=true} } }
    var stand:PlayerState? { didSet {changed=true} }
    var camera:PlayerState {
        if let stand {return stand}
        var lens=state
        if cover {
            lens.position=Vec3(5.92,5.88,12.38)
            lens.yaw=0.366;lens.pitch=0;lens.roll=0;lens.zoom=1
            lens.fixedCover=true
        }
        return lens
    }
    var input=Inputs()
    var changed=true
    private(set) var wetness:Float=1
    fileprivate var adaptation:Float=1
    private var instantExposure=true
    private var historyLength:UInt32=0
    private var lastJitter=SIMD2<Float>.zero
    private var lastMotionViewProj: Mat4?
    private var lastMotionSize: (Int, Int)?
    private(set) var motion = MotionFrame()
    private(set) var jitter = SIMD2<Float>.zero
    var temporalSampling = false
    private var lastCameraPosition:Vec3?
    private var lastCameraFov:Float?
    private var lastCameraAspect:Float?
    private var lastCameraYaw:Float?
    private var lastCameraPitch:Float?
    private var nextWake=0
    private var nextFlash:Float=11
    private var lastFlash:Float = -10
    // 100: the event's cloud-source range/energy in metres. Sound.Listener
    // derives its strike from the same breakDirection*range and the same
    // sqrt(760/max(470,m)) energy, so picture and thunder share one event.
    private(set) var flashRange:Float=880
    private(set) var flashEnergy:Float=1
    init(at url:URL) throws {
        simulation=try Navigation(at:url)
        advance(0)
    }
    @discardableResult func action(_ key:String,_ value:Any=0) -> Bool {
        if ["goto","snap","next","tour"].contains(key) {
            changed=true;input=Inputs()
        }
        if key=="snap" {instantExposure=true}
        return simulation.action(key,value)
    }
    func disturb(_ x: Float,_ z: Float,_ power:Float=0.185) {
        wakes[nextWake]=Vec4(x,z,wakeClock,power)
        nextWake=(nextWake+1)%12
    }
    // Newest wake still inside the pool ripple window (2.7 s). Used by
    // PausedDrawing so the HUD/water animation is not held mid-ring; the
    // shader uses the same 2.7 s cut-off.
    var activeWakeClock:Float {
        let active=wakes.contains { $0.w>0 && wakeClock>=$0.z && wakeClock-$0.z<2.7 }
        return active ? wakeClock : 0
    }
    // Pause only the world's clock. Framing and exposure remain live.
    var frozen=false
    // Weather/sea envelopes that must hold still while `frozen` is set.
    private static let frozenWeather:[WritableKeyPath<GameOptions,Float>]=[
        \.rain,\.wind,\.windAngle,\.hour,\.clouds,\.mist,\.swell,\.daylight,\.lamplight
    ]
    var canRest:Bool {simulation.canRest}
    private(set) var mixed=GameOptions()
    fileprivate var drift=SIMD2<Float>.zero
    private var flashIndex=0
    // `held` freezes walking, seating, sliding doors and an auto-tour while
    // keeping mouse look, zoom and exposure live. The menu passes held=true;
    // Space sets `frozen`, which additionally stops the world clock and weather.
    func advance(_ dt:Float,held:Bool=false){
        let step=max(0,dt), elapsed=frozen ? 0:step
        let paused=frozen || held
        let initial=mixed.direction*mixed.wind
        if frozen {
            // A frozen world keeps its weather/sea envelopes exactly where the
            // pause caught them (fix-audio freezes the sound field's weather on
            // the same flag); only exposure, FOV and volume keep following the
            // sliders so framing and sound preview remain live while paused.
            let before=mixed
            mixed.blend(towards:settings,dt:step)
            for path in Self.frozenWeather {mixed[keyPath:path]=before[keyPath:path]}
        }else{
            mixed.blend(towards:settings,dt:step)
        }
        let distance=elapsed*2.45
        drift+=(initial+mixed.direction*mixed.wind)*(distance*0.5)
        time+=elapsed
        wakeClock+=step
        travel+=distance*mixed.wind
        state=simulation.advance(step,input,headBob:settings.headBob,speed:settings.speed,
                                 motion:settings.motion,inertia:settings.inertia,held:paused)
        state.baseFov=mixed.fov
        input.pan=0;input.tilt=0
        if state.events & 64 != 0 {
            // Footfall wakes follow the footstep event (emitted after contact),
            // so a splash never precedes the foot landing. Power scales with
            // surface wetness and stride pace and fades in dry interiors;
            // static players emit no events, so nothing retriggers at rest.
            let pace=min(1.6,max(0.35,state.pace))
            let wet=max(0.05,min(1,wetness))
            let shelter=max(0,min(1,state.air.y))
            let power=0.055+(0.185-0.055)*wet*(1-0.72*shelter)*(0.72+0.28*pace)
            disturb(state.position.x,state.position.z,power)
        }
        if !settings.lightning {nextFlash=11}
        else if elapsed>0 {
            nextFlash-=elapsed*settings.lightningRate
            if nextFlash<=0 {
                lastFlash=time
                flashIndex+=1
                nextFlash=17+26*abs(sin(Float(flashIndex)*91.713))
                // 100: one event carries position (breakDirection*range) and
                // energy. Matches Sound.Listener's strike formula exactly:
                // range = 880+239*sin(.757*t)+61*cos(1.761*t), energy =
                // sqrt(760/max(470,range)). Closer strikes flash brighter.
                flashRange=880+239*sin(0.757*time)+61*cos(1.761*time)
                flashEnergy=sqrt(760/max(470,flashRange))
                state.events |= 128
            }
        }
        let age=time-lastFlash
        if age>=0 && age<2 {
            state.air.x=flashEnergy*(0.33*exp(-age*6)+0.127*exp(-abs(age-0.26)*15))
        }
        let target=min(1,max(0,mixed.rain))
        let sun=mixed.sky.w*mixed.daylight
        let drying:Float=0.012+0.019*mixed.wind+0.014*sun+0.012*(1-mixed.clouds)
        let rate=target>wetness ? 0.83+0.48*mixed.rain : drying
        wetness+=(target-wetness)*(1-exp(-elapsed*rate))
        let indoors=state.air.y
        let gain:Float=(1+indoors*(0.215-0.065*min(1.5,mixed.lamplight))) *
            (1+(1-indoors)*0.25*max(0,1-sun))
        let tau:Float=gain>adaptation ? 1.27:0.51
        adaptation=instantExposure ? gain : adaptation+(gain-adaptation)*(1-exp(-step/tau))
        instantExposure=false
    }
    // Copy live pose and wind phase without touching the walking simulation.
    func still(at url:URL,wallpaper:Bool)throws->Player {
        let shot=try Player(at:url)
        shot.settings=settings;shot.settings.quality=3;shot.settings.renderScale=1
        shot.mixed=mixed;shot.drift=drift;shot.frozen=true
        shot.wetness=wetness
        shot.cover=wallpaper
        shot.time=time;shot.travel=travel;shot.wakeClock=wakeClock;shot.wakes=wakes
        shot.flashRange=flashRange;shot.flashEnergy=flashEnergy
        if wallpaper {
            shot.action("snap",0);shot.advance(0)
            shot.state.air.x=state.air.x
        }else{
            shot.state=state
            shot.adaptation=adaptation;shot.instantExposure=false
            shot.stand=stand
        }
        return shot
    }
    func setTime(_ t:Float) {
        mixed=settings;time=t;travel=t*settings.wind*2.45;drift=travel*mixed.direction
        wakeClock=max(wakeClock,t)
        nextFlash=11;lastFlash = -10;flashIndex=0
        flashRange=880;flashEnergy=1
        wetness=min(1,max(0,settings.rain));instantExposure=true;changed=true
    }
    func frame(width w:Int,height h:Int, count n:Int, previous:Mat4,history:Bool,dt:Float,lightCount:Int,tripod:Bool=false)->FrameData{
        var data=FrameData()
        let k=UInt32(n%64+1)
        func halton(_ b: UInt32)->Float {
            var i=k, sum:Float=0, f:Float=1
            while i>0 {f/=Float(b);sum+=f*Float(i%b);i/=b}
            return sum-0.5
        }
        // Only a frozen, off-screen photograph moves the sampling grid.
        // A live camera stays on fixed pixel centres, even on its first frame.
        let jit=(tripod || temporalSampling) ? SIMD2<Float>(halton(2),halton(3)):.zero
        jitter=jit
        // optics.x = real-time wake clock consumed by Water/Rain for wake
        // ageing (paused clicks and footfalls still expand); optics.y = 100
        // flash range in metres while a flash is lighting the scene (0 when
        // idle, so stills/tools and non-flash live frames stay bit-identical);
        // z = direct-cache reuse; w = fixed-tripod/photo mode. Exposure enters
        // via lens.x and never fed adaptation from here.
        let flashActive = !tripod && state.air.x > 0.0002
        data.optics=Vec4(wakeClock,flashActive ? flashRange : 0,0,tripod ? 1:0)
        let lens=camera
        // History invalidation is tied to the projection, not only to explicit
        // `changed` flags. A teleport, aspect change, sudden FOV/zoom jump or
        // very large turn starts a fresh history; smooth movement, walking and
        // continuous zooming keep reprojecting from the previous view-projection
        // (the shader also shifts by the jitter delta). Door movement is left to
        // the temporal pass, which already rejects only the moving door region.
        let aspect=Float(w)/Float(h)
        let fov=lens.fov
        var projectionCut=false
        if let op=lastCameraPosition,let of=lastCameraFov,let oa=lastCameraAspect,
           let oy=lastCameraYaw,let ot=lastCameraPitch {
            let moved=length(lens.position-op)
            projectionCut = moved>1.5 || abs(aspect-oa)>0.003
                || abs(fov-of)>max(0.10,of*0.12)
                || abs(lens.yaw-oy)>0.7 || abs(lens.pitch-ot)>0.5
        }
        lastCameraPosition=lens.position;lastCameraFov=fov;lastCameraAspect=aspect
        lastCameraYaw=lens.yaw;lastCameraPitch=lens.pitch
        let validHistory=history && !changed && !projectionCut
        // Motion vectors come from the unjittered projection so a fixed
        // tripod/photo camera reports zero motion even while samples jitter.
        let unjittered=lens.matrix(w,h,.zero)
        let motionReset = lastMotionViewProj == nil || lastMotionSize?.0 != w || lastMotionSize?.1 != h
            || changed || !history
        motion=MotionFrame(prevViewProj: motionReset ? unjittered:lastMotionViewProj!,
                           viewProj: unjittered, invViewProj: unjittered.inverse,
                           viewport: Vec4(Float(w),Float(h),1/Float(w),1/Float(h)),
                           jitter: Vec4(-jit.x,jit.y,(tripod || temporalSampling) ? 1:0,motionReset ? 1:0),
                           flags: .zero)
        lastMotionViewProj=unjittered;lastMotionSize=(w,h)
        data.viewProj=lens.matrix(w,h,jit)
        data.invViewProj=data.viewProj.inverse
        data.prevViewProj=previous
        data.eye=Vec4(lens.position,time)
        data.gaze=Vec4(lens.forward,dt)
        data.viewport=Vec4(Float(w),Float(h),1/Float(w),1/Float(h))
        let front=travel*0.025
        let sky=mixed.sky
        let daylight=mixed.daylight*sky.w*(0.987+0.049*sin(front)+0.032*sin(2.16*front+0.27))
        data.climate=Vec4(mixed.rain*(cover ? 0.95:1),mixed.wind,daylight,mixed.lamplight*(cover ? 1.30:1))
        data.air=state.air
        data.lens=Vec4(mixed.exposure*adaptation*(cover ? 1.065:1),Float(settings.quality),validHistory ? 1:0,travel)
        data.door=Vec4(state.entry.x,state.entry.y,drift.x,drift.y)
        data.environment=Vec4(mixed.clouds,mixed.swell,mixed.mist,mixed.hour)
        data.skyTint=Vec4(sky.x,sky.y,sky.z,min(1,state.air.x*3))
        let phase=time*1.13
        let swell:Float=0.49+0.31*sin(phase*0.61)+0.20*cos(phase*1.71+2.1)
        let pulse:Float=0.14+0.73*swell+0.136*sin(phase*3.05)
        data.weather=Vec4(mixed.direction.x,mixed.direction.y,wetness,pulse)
        if !validHistory { historyLength=0 }
        let shift = (lastJitter - jit) * SIMD2<Float>(1,-1)
        let packed = UInt32(Float16(shift.x).bitPattern) | UInt32(Float16(shift.y).bitPattern)<<16
        data.stats=UVec(UInt32(truncatingIfNeeded:n),UInt32(lightCount),historyLength,packed)
        historyLength=min(historyLength+1,4096)
        lastJitter=jit
        changed=false
        return data
    }
}
