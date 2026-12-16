import AppKit
import MetalKit
import Foundation

let smokeTest = CommandLine.arguments.dropFirst().first == "--smoke"

final class CapeApp:NSObject,NSApplicationDelegate,NSWindowDelegate {
    private var window:NSWindow!
    private var content:GameView!
    private func commands(){
        let bar=NSMenu()
        let root=NSMenuItem()
        bar.addItem(root)
        let app=NSMenu()
        root.submenu=app
        app.addItem(withTitle:"关于岬雨",action:#selector(NSApplication.orderFrontStandardAboutPanel(_:)),keyEquivalent:"")
        app.addItem(.separator())
        app.addItem(withTitle:"隐藏岬雨",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        app.addItem(withTitle:"退出岬雨",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let controls=NSMenuItem()
        controls.title="漫游";bar.addItem(controls)
        let menu=NSMenu(title:"漫游");controls.submenu=menu
        for (i,title) in ["地点","天气与时间","画质","漫游设置","声音","摄影","操作说明","返回漫游"].enumerated(){
            let item=menu.addItem(withTitle:title,action:#selector(select(_:)),keyEquivalent:["l",",","1","2","3","4","/","0"][i])
            item.target=self;item.tag=(i+1)%8
        }
        menu.addItem(.separator())
        let fullscreen=menu.addItem(withTitle:"切换全屏",action:#selector(NSWindow.toggleFullScreen(_:)),keyEquivalent:"f")
        fullscreen.keyEquivalentModifierMask=[.control,.command]
        let wind=NSMenuItem()
        let windows=NSMenu(title:"窗口");wind.submenu=windows
        windows.addItem(withTitle:"最小化",action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m")
        windows.addItem(withTitle:"关闭",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        bar.addItem(wind)
        NSApp.windowsMenu=windows;NSApp.mainMenu=bar
    }
    @objc func select(_ item:NSMenuItem){content?.menu(item.tag)}
    func applicationDidFinishLaunching(_ notification:Notification){
        commands()
        guard let gpu=MTLCreateSystemDefaultDevice(),gpu.supportsRaytracing else{
            let warning=NSAlert()
            warning.messageText="此设备不支持 Metal 光线追踪"
            warning.informativeText="请在支持 Metal 光线追踪的 Apple 芯片 Mac 上启动岬雨。"
            warning.runModal();NSApp.terminate(nil);return
        }
        let room=NSScreen.main?.visibleFrame.size ?? CGSize(width:1440,height:900)
        let side:CGFloat = smokeTest ? 960:min(1590,room.width*0.91,room.height*1.565)
        let rect=NSRect(x:0,y:0,width:side,height:side*9/16)
        window=NSWindow(contentRect:rect,styleMask:[.titled,.resizable,.miniaturizable,.closable,.fullSizeContentView],
                        backing:.buffered,defer:false)
        window.title="岬雨"
        window.titlebarAppearsTransparent=true;window.titleVisibility = .hidden
        window.appearance=NSAppearance(named:.darkAqua)
        window.contentMinSize=NSSize(width:768,height:510)
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.backgroundColor=NSColor(srgbRed:0.035,green:0.075,blue:0.098,alpha:1)
        window.isReleasedWhenClosed=false;window.delegate=self
        window.acceptsMouseMovedEvents=true
        content=GameView(frame:rect,device:gpu)
        content.prepare()
        window.contentView=content
        content.observePresentation()
        window.center()
        if smokeTest {
            window.alphaValue=0
            window.ignoresMouseEvents=true
            window.orderBack(nil)
            DispatchQueue.main.asyncAfter(deadline:.now()+90){print("AppKit timeout");exit(4)}
        }else{
            window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
        }
        let root=Bundle.main.resourceURL!
        DispatchQueue.global(qos:.userInitiated).async {
            do{
                let world=try World(gpu,path:root)
                DispatchQueue.main.async{self.content.hud.loading="准备光影与风雨";self.content.hud.needsDisplay=true}
                let shader=try String(contentsOf:root.appendingPathComponent("lighting.metal"),encoding:.utf8)
                let engine=try Renderer(world,source:shader)
                DispatchQueue.main.async {
                    do{
                        try self.content.install(world:world,engine:engine)
                        if smokeTest {try self.content.exercise()}
                    }
                    catch{self.failure(error)}
                }
            }catch{DispatchQueue.main.async{self.failure(error)}}
        }
    }
    func failure(_ error:Error){
        NSLog("Cape Rain %@",String(describing:error))
        if smokeTest{exit(1)}
        content.hud.failed=true;content.hud.loading=String(describing:error)
        content.hud.needsDisplay=true
    }
    func windowDidEnterFullScreen(_ n:Notification){content?.fullScreenChanged(true)}
    func windowDidExitFullScreen(_ n:Notification){content?.fullScreenChanged(false)}
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool {true}
}
@main enum Launch {
    static func main(){
        if commandArgs.dropFirst().first=="--version"{print(buildID);return}
        if smokeTest || commandArgs.dropFirst().first=="--capture" {
            do{try requireBuild()}catch{print(error);exit(1)}
            if !smokeTest && commandArgs.count<4 {print("Usage: --capture <folder> <views>");exit(2)}
        }
        if commandArgs.count>=4 && commandArgs[1]=="--capture" {
            do {
                let gpu=try checked(MTLCreateSystemDefaultDevice(),"No GPU")
                if !gpu.supportsRaytracing {throw Failure("Metal RT is unavailable")}
                let bundle=try checked(Bundle.main.resourceURL,"Game resources missing")
                let world=try World(gpu,path:bundle)
                let shader=try String(contentsOf:bundle.appendingPathComponent("lighting.metal"),encoding:.utf8)
                try renderChecks(world:world,source:shader,folder:URL(fileURLWithPath:commandArgs[2]),views:Array(commandArgs.dropFirst(3)))
            }catch{print(error);exit(1)}
            return
        }
        let application=NSApplication.shared
        let delegate=CapeApp()
        application.setActivationPolicy(smokeTest ? .accessory:.regular)
        application.delegate=delegate
        withExtendedLifetime(delegate){application.run()}
    }
}
