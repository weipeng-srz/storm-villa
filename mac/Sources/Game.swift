import AppKit
import MetalKit
import QuartzCore
import simd

final class GameView: MTKView, MTKViewDelegate {
    private var player:Player?
    private var renderer:Renderer?
    let hud=Overlay()
    private let sound=Sound()
    private var keys=Set<UInt16>()
    private var fast=false
    private var tracking:NSTrackingArea?
    private var dragStart=NSPoint.zero
    private var distance:CGFloat=0
    private var dragID = -1
    private var last:CFTimeInterval=0
    private var lastOverlay:CFTimeInterval=0
    private var timerStart:CFTimeInterval=0
    private var frames=0
    private var stats=false
    private var photographing=false
    private var audioRunning=false
    private var pointerLocked=false
    private var activeGame=false
    private let presentation=PresentationGate()
    private var pausedDrawing=PausedDrawing()
    private var dirtySettings=false
    func observePresentation(){
        guard !smokeTest,let w=window else{return}
        presentation.observe(w){[weak self] running in self?.setActive(running)}
    }
    func fullScreenChanged(_ fullscreen:Bool) {
        guard let p=player,!smokeTest else{return}
        p.settings.fullScreen=fullscreen
        p.settings.save()
        overlay(CACurrentMediaTime(),true)
    }
    private func persist() {
        guard !smokeTest,let p=player else{return}
        p.settings.save()
        dirtySettings=false
    }
    private func pointer(_ requested:Bool){
        let wanted=requested && activeGame && !smokeTest && hud.mode==0 && !hud.failed
            && NSApp.isActive && window?.isKeyWindow==true
        if wanted == pointerLocked {return}
        if wanted {
            // Only take relative movement while this game is foreground.
            // Put the invisible pointer in the content area, away from the
            // title bar, so AppKit continues dispatching mouseMoved.
            guard let w=window,let home=NSScreen.screens.first else{return}
            let at=w.convertPoint(toScreen:convert(.init(x:bounds.midX,y:bounds.midY),to:nil))
            CGWarpMouseCursorPosition(CGPoint(x:at.x,y:home.frame.maxY-at.y))
            if CGAssociateMouseAndMouseCursorPosition(0) == .success {
                NSCursor.hide()
                pointerLocked=true
            }
        }else{
            CGAssociateMouseAndMouseCursorPosition(1)
            NSCursor.unhide()
            pointerLocked=false
        }
    }
    private func look(_ dx:CGFloat,_ dy:CGFloat){
        guard hud.mode==0,let p=player else{return}
        let speed:Float=p.settings.sensitivity*2.48 / Float(max(800,bounds.width))
        if !hud.clean && (dx != 0 || dy != 0) {hud.show()}
        p.input.pan-=Float(dx)*speed
        p.input.tilt-=Float(dy)*speed
    }
    override var acceptsFirstResponder:Bool{true}
    override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
    func prepare(){
        self.colorPixelFormat = .bgra8Unorm
        framebufferOnly=false;isPaused=true
        preferredFramesPerSecond=60
        autoResizeDrawable=false
        hud.frame=bounds;hud.autoresizingMask=[.width,.height]
        hud.wantsLayer=true;addSubview(hud)
        delegate=self
    }
    func install(world:World,engine:Renderer) throws{
        let p=try Player(at:world.path)
        player=p;renderer=engine
        if !smokeTest {
            p.settings=GameOptions.read()
            if !engine.supportsMetalFX {p.settings.renderScale=1;p.settings.dynamicScale=false}
            p.setTime(0);p.advance(0)
        }
        hud.metalFX=engine.supportsMetalFX
        hud.choices=world.config.locations.map{$0.name}
        hud.loading="";hud.show()
        applyQuality()
        window?.makeFirstResponder(self)
        if !smokeTest {
            presentation.ready()
            if p.settings.fullScreen && window?.styleMask.contains(.fullScreen)==false {
                window?.toggleFullScreen(nil)
            }
        }
    }
    private func setActive(_ active:Bool){
        guard !smokeTest,let p=player else{return}
        let focused=active && !hud.failed
        activeGame=focused
        pausedDrawing.reset()
        renderer?.adaptive.reset()
        pointer(focused)
        if dirtySettings {persist()}
        last=0;lastOverlay=0;frames=0;timerStart=CACurrentMediaTime()
        keys.removeAll();fast=false;p.input=Inputs()
        dragID = -1;distance=0;hud.hover = -1
        isPaused = !focused
        if focused && !audioRunning {
            do {try sound.start(); audioRunning=true}
            catch {hud.say("音频设备不可用");NSLog("Audio %@",String(describing:error))}
        }else if !focused {
            sound.stop();audioRunning=false
        }
    }
    func applyQuality(){
        guard let p=player,bounds.width>0,bounds.height>0 else{return}
        let index=p.settings.quality
        let ratio=bounds.width/bounds.height
        let density=window?.backingScaleFactor ?? 2
        let pixels:CGFloat=[1440000,3200000,7200000,10600000][index]
        let nominal:CGFloat=[1,1.36,max(density,1.75),max(density,3840/bounds.width)][index]
        let target:CGFloat
        switch p.settings.resolution {
        case 1:target=1920
        case 2:target=2560
        case 3:target=bounds.width*density
        case 4:target=3840
        default:target=min(bounds.width*nominal,sqrt(pixels*ratio))
        }
        let w=max(320,min(target,6016,4320*ratio))
        let h=w/ratio
        let requested=CGSize(width:w.rounded(),height:h.rounded())
        if requested != drawableSize {drawableSize=requested;p.changed=true}
    }
    override func layout(){
        super.layout()
        if !inLiveResize {applyQuality()}
    }
    override func viewDidEndLiveResize(){super.viewDidEndLiveResize();applyQuality()}
    override func updateTrackingAreas(){
        super.updateTrackingAreas()
        if let old=tracking { removeTrackingArea(old) }
        let a=NSTrackingArea(rect:.zero,options:[.mouseMoved,.inVisibleRect,.activeInKeyWindow],owner:self)
        addTrackingArea(a);tracking=a
    }
    func mtkView(_ view:MTKView,drawableSizeWillChange size:CGSize){pausedDrawing.reset()}
    private func overlay(_ t:Double,_ force:Bool=false) {
        guard let p=player else{return}
        let fading=hud.mode==0 && !hud.clean && t>hud.tipUntil-0.4 && lastOverlay<=hud.tipUntil
        if force || fading || t-lastOverlay>0.16 {
            let moved=hud.state.place != p.state.place
            hud.state=p.state;hud.settings=p.settings
            hud.canRest=p.canRest;hud.frozen=p.frozen
            if fading || (lastOverlay<=hud.messageUntil && t>hud.messageUntil) || stats || force ||
               hud.mode>0 || (t<hud.tipUntil && moved) {hud.needsDisplay=true}
            lastOverlay=t
        }
    }
    func draw(in view:MTKView){
        guard (smokeTest || presentation.isRunning),!photographing,let p=player,let engine=renderer else{return}
        let now=CACurrentMediaTime(),dt:Float=last==0 ? 0:min(0.093,Float(now-last))
        last=now
        func down(_ a:UInt16,_ b:UInt16)->Float{keys.contains(a)||keys.contains(b) ? 1:0}
        p.input.x=down(2,124)-down(0,123)
        p.input.z=down(1,125)-down(13,126)
        p.input.fast=fast
        p.advance(dt)
        if !keys.isEmpty && hud.mode==0 && !hud.clean {hud.show()}
        if audioRunning {sound.update(p.state,p.mixed,dt,time:p.time)}
        if !smokeTest && pausedDrawing.hold(p,width:Int(drawableSize.width),height:Int(drawableSize.height),
                    sourceWidth:engine.attachments?.width ?? 0,sourceHeight:engine.attachments?.height ?? 0) {
            if stats {hud.timing="时间暂停   ·   已停止重复绘制   ·   "+buildID}
            frames=0;timerStart=now
            overlay(now)
            return
        }
        guard let drawable=currentDrawable else {pausedDrawing.reset();return}
        if stats {
            frames+=1
            if now-timerStart>0.62 {
                let fps=Double(frames)/(now-timerStart)
                let resolution=String(format:"%d × %d",drawable.texture.width,drawable.texture.height)
                let scaled=engine.attachments.map{ $0.width != drawable.texture.width ? "MetalFX  "+String($0.width)+" × "+String($0.height)+" → " : "" } ?? ""
                hud.timing=String(format:"%.1f fps   ·   ",fps)+scaled+resolution+"   ·   "+buildID
                frames=0;timerStart=now
            }
        }
        overlay(now)
        do{
            try _=engine.draw(p,dt,to:drawable.texture,present:drawable,sync:smokeTest)
        }catch{
            presentation.stop();pointer(false)
            isPaused=true;sound.stop()
            hud.failed=true;hud.loading=String(describing:error);hud.needsDisplay=true
        }
    }
    func exercise()throws{
        let engine=try checked(renderer,"No renderer")
        let p=try checked(player,"No player")
        let yaw=p.state.yaw, pitch=p.state.pitch
        // Deliver a mouseMoved event locally without posting it to the OS.
        // Smoke mode never hides or takes control of the user's pointer.
        let screenTop=NSScreen.screens.first?.frame.maxY ?? bounds.height
        let pt=CGPoint(x:bounds.midX,y:screenTop-bounds.midY)
        let raw=try checked(CGEvent(mouseEventSource:nil,mouseType:.mouseMoved,
                                   mouseCursorPosition:pt,mouseButton:.left),"Mouse event")
        raw.setIntegerValueField(.mouseEventDeltaX,value:40)
        raw.setIntegerValueField(.mouseEventDeltaY,value:-18)
        let move=try checked(NSEvent(cgEvent:raw),"Local mouseMoved")
        guard move.type == .mouseMoved,window?.acceptsMouseMovedEvents==true else{throw Failure("Mouse input")}
        mouseMoved(with:move);p.advance(1/60)
        guard p.state.yaw<yaw && p.state.pitch>pitch else{throw Failure("Free look")}
        menu(1);mouseMoved(with:move)
        guard p.input.pan==0 && p.input.tilt==0 else{throw Failure("Menu did not release camera")}
        menu(0);p.action("snap",0)
        p.settings.quality=0
        applyQuality()
        let destination=CommandLine.arguments.count>2 ? URL(fileURLWithPath:CommandLine.arguments[2],isDirectory:true):nil
        if let destination{try FileManager.default.createDirectory(at:destination,withIntermediateDirectories:true)}
        for i in 0..<14 {
            switch i {
            case 2:perform(80)
            case 3:perform(101)
            case 4:perform(102)
            case 5:perform(3)
            case 6:p.action("snap",3)
            case 7:perform(224)
            case 8:perform(224)
            case 9:perform(224);p.action("snap",18)
            case 10:perform(211)
            case 11:perform(221)
            case 12:p.action("snap",19)
            case 13:perform(212)
            default:break
            }
            draw()
            if hud.failed {throw Failure(hud.loading)}
            if (7...9).contains(i) {
                let scale:Float=engine.supportsMetalFX ? [0.75,2.0/3.0,1.0][i-7] : 1
                guard p.settings.renderScale==scale,
                      let input=engine.attachments,
                      abs(Float(input.width)-Float(drawableSize.width)*scale)<=1,
                      abs(Float(input.height)-Float(drawableSize.height)*scale)<=1 else{throw Failure("MetalFX resize")}
                if i==9 && p.state.place != 18 {throw Failure("Orchid bed")}
            }
            guard engine.frame==i+1 else {throw Failure("No MTKView drawable")}
            if i>=1 && i<=4 {
                hud.displayIfNeeded()
                guard let bitmap=hud.bitmapImageRepForCachingDisplay(in:hud.bounds) else{throw Failure("Overlay surface")}
                hud.cacheDisplay(in:hud.bounds,to:bitmap)
                let expected=[0,1,30,21,23][i]
                guard hud.clicks.count>=expected else{throw Failure("Menu missing at \(i)")}
                if let destination {try bitmap.representation(using:.png,properties:[:])?.write(to:destination.appendingPathComponent("ui\(i).png"))}
            }
        }
        guard p.state.place==19 && !p.settings.headBob && p.settings.quality==2 else{
            throw Failure("Gym, head motion or quality setting")
        }
        for tab in 4...7 {
            menu(tab);draw();hud.displayIfNeeded()
            guard let bitmap=hud.bitmapImageRepForCachingDisplay(in:hud.bounds),
                  hud.clicks.count>=[16,17,21,8][tab-4] else{throw Failure("Missing advanced controls")}
            hud.cacheDisplay(in:hud.bounds,to:bitmap)
            if let destination {
                try bitmap.representation(using:.png,properties:[:])?.write(to:destination.appendingPathComponent("ui\(tab+1).png"))
            }
        }
        menu(0)
        p.action("snap",5);p.advance(0)
        guard p.canRest else {throw Failure("Lounge seat missing")}
        perform(226)
        for _ in 0..<155 {p.advance(1/60)}
        guard p.state.seated else {throw Failure("Chair transition")}
        perform(227)
        let pause=p.time
        p.advance(0.2)
        guard p.time==pause else{throw Failure("Camera freeze")}
        perform(227);p.input.z = -1
        for _ in 0..<155 {p.advance(1/60)}
        guard !p.state.seated && p.time>pause else{throw Failure("Chair exit")}
        perform(229);perform(263)
        guard p.settings.longEdge==7680,p.settings.photoSamples==64 else{throw Failure("Photography controls")}
        print("Seven panels, sitting, resume, clock and 8K photo controls OK")
        print("AppKit MTKView: \(engine.frame) frames, mouseMoved, menus, resize, MetalFX, orchids and gym OK")
        NSApp.terminate(nil)
    }
    private func takePhoto(wallpaper:Bool){
        guard !photographing,let p=player,let engine=renderer else{return}
        let size=p.settings.longEdge,short=size*9/16
        let h=wallpaper ? size:short,w=wallpaper ? short:size
        let count=p.settings.photoSamples,caption="正在渲染 "+p.settings.photoLabel+" 照片"
        guard let shot=try? p.still(at:engine.world.path,wallpaper:wallpaper) else{
            hud.say("相机暂时不可用");return
        }
        let folder=FileManager.default.urls(for:.picturesDirectory,in:.userDomainMask)[0].appendingPathComponent("岬雨",isDirectory:true)
        let fmt=DateFormatter();fmt.dateFormat="yyyy-MM-dd HH.mm.ss.SSS"
        let file=folder.appendingPathComponent((wallpaper ? "海岬 · ":"")+fmt.string(from:Date())+".png")
        // Capture work is serial with respect to display rendering. AppKit
        // remains responsive and Esc can release the mouse between samples.
        photographing=true
        let clean=hud.clean
        menu(0);hud.clean=false
        hud.say(caption,duration:300)
        DispatchQueue.global(qos:.userInitiated).async {
            var result="已保存到「图片 / 岬雨」"
            do {
                try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                let target=try texture(engine.device,w,h,.bgra8Unorm,"Photo",usage:[.shaderRead,.shaderWrite],shared:true)
                for i in 0..<count {
                    _ = try engine.draw(shot,0,to:target,sync:true)
                    let step=i+1
                    DispatchQueue.main.async {self.hud.say(caption+"    "+String(step)+" / "+String(count),duration:300)}
                }
                try saveFrame(target,to:file)
            }catch{
                NSLog("Photo %@",String(describing:error));result="照片未能保存，请检查图片目录权限"
            }
            let message=result
            DispatchQueue.main.async {
                engine.attachments=nil
                self.photographing=false
                self.last=0;p.changed=true
                self.hud.clean=clean;self.hud.say(message)
            }
        }
    }
    func menu(_ target:Int){
        guard let p=player else{return}
        keys.removeAll();fast=false;p.input=Inputs()
        if dirtySettings {persist()}
        hud.mode=target
        pointer(target==0)
        hud.paused=target != 0
        hud.hover = -1
        if target != 0 {hud.clean=false}
        else{hud.show()}
        overlay(CACurrentMediaTime(),true)
    }
    private func perform(_ id:Int){
        guard let p=player else{return}
        let prior=p.settings
        switch id {
        case 0...19: p.action("goto",id);menu(0)
        case 80:menu(hud.mode==0 ? 1:0)
        case 82:p.action("tour");menu(0)
        case 84:takePhoto(wallpaper:true)
        case 83,222:
            p.settings.muted.toggle()
            hud.say(p.settings.muted ? "已静音":"环境声已开启")
        case 100...106:menu(id-99)
        case 210...213:
            p.settings.quality=id-210
            p.settings.dynamicScale=id==210 && hud.metalFX
            p.settings.renderScale=1
            p.changed=true;applyQuality()
        case 220:
            p.settings.lightning.toggle()
            if p.settings.lightning && p.settings.lightningRate==0 {p.settings.lightningRate=1}
        case 221:p.settings.headBob.toggle();hud.say(p.settings.headBob ? "步行起伏已开启":"步行起伏已关闭")
        case 224:
            guard hud.metalFX else{hud.say("当前设备不支持 MetalFX");return}
            let scale=p.settings.renderScale
            p.settings.dynamicScale=false
            p.settings.renderScale=scale>0.9 ? 0.75 : scale>0.7 ? 2.0/3.0 : 1
            p.changed=true
            hud.say(p.settings.resolutionName)
        case 223:
            p.settings=GameOptions()
            p.settings.fullScreen=prior.fullScreen
            p.frozen=false;p.changed=true;applyQuality()
        case 225:window?.toggleFullScreen(nil)
        case 226:
            let available=p.canRest
            menu(0)
            if available {_=p.action("rest")}
            else {hud.say("走近沙发或座椅，再按 Z 坐下")}
        case 227:
            p.frozen.toggle()
            hud.say(p.frozen ? "风雨已暂停，仍可调整取景":"风雨已恢复")
        case 228:takePhoto(wallpaper:false)
        case 229:p.settings.photoSize=1-p.settings.photoSize
        case 230:menu(0);hud.clean=true
        case 231:
            for item in [Adjustment.hour,.rain,.wind,.windAngle,.swell,.mist,.clouds,.lamplight,.daylight,.lightningRate] {
                let path=item.control.path
                p.settings[keyPath:path]=GameOptions()[keyPath:path]
            }
            p.settings.lightning=false
        case 232:stats.toggle();frames=0;timerStart=CACurrentMediaTime();hud.timing=""
        case 233:
            for item in [Adjustment.master,.ocean,.rainfall,.gusts,.room,.steps,.thunder] {
                let path=item.control.path
                p.settings[keyPath:path]=GameOptions()[keyPath:path]
            }
            p.settings.muted=false
        case 240...244:p.settings.resolution=id-240;applyQuality()
        case 250...253:
            guard id==250 || hud.metalFX else{return}
            p.settings.dynamicScale=id==253
            p.settings.renderScale=[1,0.75,2.0/3.0,1][id-250]
            p.changed=true
        case 260...263:p.settings.photoSamples=8 << (id-260)
        default:break
        }
        if p.settings != prior {persist()}
        overlay(CACurrentMediaTime(),true)
    }
    override func keyDown(with event:NSEvent){
        guard let p=player else{return}
        if hud.mode==0 && !hud.clean {hud.show()}
        let k=event.keyCode
        if [0,1,2,13,123,124,125,126].contains(k){
            if hud.mode==0 {keys.insert(k);fast=event.modifierFlags.contains(.shift)}
            return
        }
        if event.isARepeat {return}
        if k==48 || k==53 || k==36 {perform(80);return}
        if let j=([18,19,20,21,23,22,26,28,25] as [UInt16]).firstIndex(of:k){
            perform(j)
            return
        }
        switch k{
        case 3:perform(225)
        case 6:perform(226)
        case 49:perform(227)
        case 4:hud.clean.toggle();if !hud.clean{hud.show()}
        case 34:perform(232)
        case 7:perform(224)
        case 46:perform(83)
        case 17:perform(82)
        case 11:perform(221)
        case 35:takePhoto(wallpaper:false)
        case 9:takePhoto(wallpaper:true)
        case 5:perform(19)
        case 15:perform(0)
        case 12,14:p.action("next",k==12 ? -1:1);menu(0)
        default:super.keyDown(with:event)
        }
        overlay(CACurrentMediaTime(),true)
    }
    override func keyUp(with event:NSEvent){keys.remove(event.keyCode)}
    override func flagsChanged(with event:NSEvent){fast=event.modifierFlags.contains(.shift)}
    override func scrollWheel(with event:NSEvent){
        guard hud.mode==0 else{return}
        player?.action("zoom",-event.scrollingDeltaY*(event.hasPreciseScrollingDeltas ? 1.0:10))
    }
    override func magnify(with event:NSEvent){if hud.mode==0 {player?.action("zoom",-event.magnification*240)}}
    override func mouseMoved(with event:NSEvent){
        guard activeGame || smokeTest else{return}
        let pos=hud.convert(event.locationInWindow,from:nil)
        if hud.mode==0 {
            if pointerLocked || bounds.contains(pos){look(event.deltaX,event.deltaY)}
            return
        }
        let id=hud.id(at:pos)
        if id != hud.hover {hud.hover=id;hud.needsDisplay=true}
    }
    private func slider(_ id:Int,_ cursor:NSPoint) {
        guard let p=player,let track=hud.clicks.first(where:{$0.1==id})?.0 else{return}
        let v=Float(max(0,min(1,(cursor.x-track.minX-7)/(track.width-14))))
        guard let item=Adjustment(rawValue:id) else{return}
        item.apply(v,to:&p.settings)
        dirtySettings=true
        overlay(CACurrentMediaTime(),true)
    }
    override func mouseDown(with event:NSEvent){
        dragStart=hud.convert(event.locationInWindow,from:nil)
        dragID=pointerLocked ? -1:hud.id(at:dragStart);distance=0
        slider(dragID,dragStart)
    }
    override func mouseDragged(with event:NSEvent) {
        let loc=hud.convert(event.locationInWindow,from:nil)
        distance+=abs(event.deltaX)+abs(event.deltaY)
        if Adjustment(rawValue:dragID) != nil{slider(dragID,loc);return}
        if dragID<0 {look(event.deltaX,event.deltaY)}
    }
    override func mouseUp(with event:NSEvent){
        let loc=hud.convert(event.locationInWindow,from:nil)
        defer {dragID = -1;distance=0}
        if dirtySettings {persist()}
        guard distance<6 else{return}
        if dragID>=0 && dragID==hud.id(at:loc) {perform(dragID);return}
        if hud.mode != 0 {return}
        guard let p=player else{return}
        let origin=p.state.position
        let uv=pointerLocked ? SIMD2<Float>(repeating:0.5) : SIMD2<Float>(Float(loc.x/bounds.width),Float(loc.y/bounds.height))
        let inv=p.state.matrix(Int(bounds.width),Int(bounds.height),.zero).inverse
        let h=inv*Vec4(uv.x*2-1,1-uv.y*2,0.89,1)
        let ray=normalize(Vec3(h.x,h.y,h.z)/h.w-origin)
        if ray.y < -0.01 {
            let point=origin-ray*(origin.y/ray.y)
            let lane=point.x+0.49*point.z
            if point.z>=0 && point.z<=8.76 && lane>0 && lane<8.25 && length(point-origin)<27 && p.state.air.y < 0.1 {
                p.disturb(point.x,point.z,0.43);return
            }
        }
        hud.show()
    }
}
