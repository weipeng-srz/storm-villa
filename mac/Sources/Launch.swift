import AppKit
import Darwin
import MetalKit
import Foundation

let smokeTest = CommandLine.arguments.dropFirst().first == "--smoke"

// Launch/Game coordination without new stored properties on the locked views:
// - error page "重试" (id 900) posts .capeRetryLoad; Launch restarts loading.
// - Launch posts .capeFailure with userInfo["copy"] = FailureCopy on startup
//   failure; GameView/Overlay stores it in hud.failure for the structured page.
// - GameView posts .capePhotoActivity (userInfo["active"] = Bool) whenever
//   photo rendering starts/stops; Launch warns before closing/quitting and
//   posts .capePhotoCancel when the user chooses to abandon the photo.
extension Notification.Name {
    static let capeRetryLoad=Notification.Name("studio.caperain.retry-load")
    static let capeFailure=Notification.Name("studio.caperain.failure")
    static let capePhotoActivity=Notification.Name("studio.caperain.photo-activity")
    static let capePhotoCancel=Notification.Name("studio.caperain.photo-cancel")
}

/// Shared failure dialog for startup errors (Launch), runtime render errors
/// and photo-save errors (Game). Startup/render errors offer "退出/查看错误页";
/// photo errors only acknowledge (the app keeps running) and can reveal the log.
func presentFailureAlert(_ copy:FailureCopy,on window:NSWindow?,allowQuit:Bool=true){
    guard !smokeTest else { return }
    let alert=NSAlert()
    alert.alertStyle = .critical
    alert.messageText=copy.title
    alert.informativeText=copy.alertText
    if allowQuit {
        alert.addButton(withTitle:"退出")
        alert.addButton(withTitle:"查看错误页")
        if copy.logPath != nil { alert.addButton(withTitle:"在 Finder 中显示日志") }
    }else{
        alert.addButton(withTitle:"好")
        if copy.logPath != nil { alert.addButton(withTitle:"在 Finder 中显示日志") }
    }
    let handle:(NSApplication.ModalResponse)->Void = { response in
        let quit=allowQuit && response == .alertFirstButtonReturn
        let reveal=allowQuit ? response == .alertThirdButtonReturn : response == .alertSecondButtonReturn
        if quit { NSApp.terminate(nil);return }
        if reveal {
            revealFailureLog(copy.logPath)
            if allowQuit { DispatchQueue.main.async { presentFailureAlert(copy,on:window,allowQuit:true) } }
        }
    }
    if let window,window.isVisible,window.attachedSheet == nil {
        alert.beginSheetModal(for:window,completionHandler:handle)
    }else{
        handle(alert.runModal())
    }
}
func revealFailureLog(_ path:String?){
    guard let path,FileManager.default.fileExists(atPath:path) else { return }
    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath:path)])
}

final class CapeApp:NSObject,NSApplicationDelegate,NSWindowDelegate {
    private var window:NSWindow!
    private var content:GameView!
    private var gpu:MTLDevice?
    // Single-instance lock held for the lifetime of the interactive process.
    private var instanceLockFD:Int32 = -1
    // Fullscreen preference is only persisted for durable user intent, never
    // for the transient exit AppKit performs while closing/quitting.
    private var fullScreen=FullScreenPreference()
    private var windowSaveWork:DispatchWorkItem?
    private var loadTimeout:DispatchWorkItem?
    private var loadGeneration=0
    private weak var timeoutSheet:NSWindow?
    private var observers:[NSObjectProtocol]=[]
    private var photoInFlight=false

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
        // Only the interactive application holds the lock. --smoke must be
        // able to run beside a live game window; --capture never gets here.
        guard claimSingleInstance() else {
            handleSecondInstance()
            NSApp.terminate(nil)
            return
        }
        commands()
        guard let gpu=MTLCreateSystemDefaultDevice(),gpu.supportsRaytracing else{
            let warning=NSAlert()
            warning.messageText="此设备不支持 Metal 光线追踪"
            warning.informativeText="请在支持 Metal 光线追踪的 Apple 芯片 Mac 上启动岬雨。"
            warning.runModal();NSApp.terminate(nil);return
        }
        self.gpu=gpu
        let room=NSScreen.main?.visibleFrame.size ?? CGSize(width:1440,height:900)
        let side:CGFloat = smokeTest ? 960:min(1590,room.width*0.91,room.height*1.565)
        let rect=NSRect(x:0,y:0,width:side,height:side*9/16)
        window=NSWindow(contentRect:rect,styleMask:[.titled,.resizable,.miniaturizable,.closable,.fullSizeContentView],
                        backing:.buffered,defer:false)
        window.title="岬雨"
        window.titlebarAppearsTransparent=true;window.titleVisibility = .hidden
        window.appearance=NSAppearance(named:.darkAqua)
        window.contentMinSize=NSSize(width:WindowPreferences.minWidth,height:WindowPreferences.minHeight)
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.isRestorable=false
        window.backgroundColor=NSColor(srgbRed:0.035,green:0.075,blue:0.098,alpha:1)
        window.isReleasedWhenClosed=false;window.delegate=self
        window.acceptsMouseMovedEvents=true
        content=GameView(frame:rect,device:gpu)
        content.prepare()
        window.contentView=content
        content.observePresentation()
        observeLaunchNotifications()
        if smokeTest {
            window.center()
            window.alphaValue=0
            window.ignoresMouseEvents=true
            window.orderBack(nil)
            DispatchQueue.main.asyncAfter(deadline:.now()+90){print("AppKit timeout");exit(4)}
        }else{
            restoreWindowFrame()
            // Persist the normal frame before any fullscreen transition, so a
            // first launch that enters fullscreen immediately can still
            // restore a windowed frame after quitting from full screen.
            saveWindowFrameNow()
            window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
        }
        beginLoad()
    }
    // MARK: - Single instance
    private func claimSingleInstance()->Bool {
        guard !smokeTest else { return true }
        let fm=FileManager.default
        let support=(try? fm.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true))
            ?? URL(fileURLWithPath:NSTemporaryDirectory(),isDirectory:true)
        let dir=support.appendingPathComponent("岬雨",isDirectory:true)
        try? fm.createDirectory(at:dir,withIntermediateDirectories:true)
        let path=dir.appendingPathComponent("instance.lock").path
        let fd=path.withCString { open($0,O_CREAT|O_RDWR,0o600) }
        // If the lock file cannot be created (read-only home), let the app
        // start rather than locking the user out.
        guard fd >= 0 else { return true }
        if flock(fd,LOCK_EX|LOCK_NB) == 0 {
            instanceLockFD=fd
            return true
        }
        close(fd)
        return false
    }
    private func existingInstance()->NSRunningApplication? {
        let id=Bundle.main.bundleIdentifier ?? "studio.caperain.sanctuary"
        return NSRunningApplication.runningApplications(withBundleIdentifier:id)
            .first { $0.processIdentifier != getpid() }
    }
    private func handleSecondInstance(){
        if let existing=existingInstance() {
            existing.activate(options:[.activateAllWindows])
            return
        }
        let alert=NSAlert()
        alert.messageText="岬雨已在运行"
        alert.informativeText="另一个岬雨实例正在运行。请切换到已打开的窗口；若看不到它，请退出该实例后再启动。"
        alert.addButton(withTitle:"退出")
        alert.runModal()
    }
    // MARK: - Error page retry / photo close-guard notifications
    private func observeLaunchNotifications(){
        let center=NotificationCenter.default
        observers.append(center.addObserver(forName:.capeRetryLoad,object:nil,queue:.main){ [weak self] _ in
            self?.retryLoad()
        })
        observers.append(center.addObserver(forName:.capePhotoActivity,object:nil,queue:.main){ [weak self] note in
            self?.photoInFlight = (note.userInfo?["active"] as? Bool) ?? false
        })
    }
    /// Error page "重试" (id 900). Only allowed from a failed state; beginLoad
    /// bumps the token and restarts the 120 s watchdog. GameView.install is
    /// responsible for rebuilding the PresentationGate after a render error.
    private func retryLoad(){
        guard !smokeTest,let content,content.hud.failed else { return }
        if let window,let sheet=window.attachedSheet { window.endSheet(sheet,returnCode:.cancel) }
        timeoutSheet=nil
        beginLoad()
        if let window,window.isVisible,window.attachedSheet == nil {
            window.makeKeyAndOrderFront(nil)
        }
    }
    // MARK: - Loading, timeout and failure
    private func beginLoad(){
        loadGeneration += 1
        let token=loadGeneration
        loadTimeout?.cancel()
        content.hud.failed=false
        content.hud.loading="准备场景"
        content.hud.needsDisplay=true
        let timeout=DispatchWorkItem { [weak self] in self?.loadTimedOut(token) }
        loadTimeout=timeout
        DispatchQueue.main.asyncAfter(deadline:.now()+120,execute:timeout)
        let root:URL
        do {
            root=try checked(Bundle.main.resourceURL,"Game resources missing")
        } catch { failure(error);return }
        guard let gpu else { failure(Failure("No GPU"));return }
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            guard let self else { return }
            do{
                let world=try World(gpu,path:root)
                DispatchQueue.main.async {
                    guard token == self.loadGeneration else { return }
                    self.content.hud.loading="准备光影与风雨"
                    self.content.hud.needsDisplay=true
                }
                let shader=try String(contentsOf:root.appendingPathComponent("lighting.metal"),encoding:.utf8)
                let engine=try Renderer(world,source:shader)
                DispatchQueue.main.async {
                    guard token == self.loadGeneration else { return }
                    do{
                        try self.content.install(world:world,engine:engine)
                        self.content.hud.failed=false
                        self.finishLoading()
                        if smokeTest {try self.content.exercise()}
                    }
                    catch{self.failure(error)}
                }
            }catch{
                DispatchQueue.main.async {
                    guard token == self.loadGeneration else { return }
                    self.failure(error)
                }
            }
        }
    }
    private func finishLoading(){
        loadTimeout?.cancel();loadTimeout=nil
        loadGeneration += 1
        if let sheet=timeoutSheet,let window=window {
            window.endSheet(sheet,returnCode:.cancel)
        }
        timeoutSheet=nil
    }
    private func dismissTimeoutSheet(){
        if let sheet=timeoutSheet,let window=window {
            window.endSheet(sheet,returnCode:.cancel)
        }
        timeoutSheet=nil
    }
    private func loadTimedOut(_ token:Int){
        guard token == loadGeneration,!smokeTest,let content,let window=window,
              !content.hud.failed,!content.hud.loading.isEmpty else { return }
        content.hud.loading=UXCopy.loadingLong
        content.hud.needsDisplay=true
        let copy=FailureCopy(timeoutAfter:120)
        let alert=NSAlert()
        alert.messageText=copy.title
        alert.informativeText=copy.alertText
        alert.addButton(withTitle:"继续等待")
        alert.addButton(withTitle:"退出")
        let handle:(NSApplication.ModalResponse)->Void = { [weak self] response in
            self?.timeoutSheet=nil
            if response == .alertSecondButtonReturn {
                NSApp.terminate(nil)
            }
        }
        if window.isVisible,window.attachedSheet == nil {
            timeoutSheet=alert.window
            alert.beginSheetModal(for:window,completionHandler:handle)
        }else{
            handle(alert.runModal())
        }
    }
    func failure(_ error:Error){
        loadGeneration += 1
        loadTimeout?.cancel();loadTimeout=nil
        dismissTimeoutSheet()
        NSLog("Cape Rain %@",String(describing:error))
        if smokeTest{exit(1)}
        let copy=FailureLog.report(kind:.startup,error:error,stage:"启动",build:buildID)
        if let content {
            content.hud.failed=true
            content.hud.loading=copy.hudText
            content.hud.needsDisplay=true
        }
        // GameView/Overlay observes this to populate the structured error page
        // (hud.failure = copy). Harmless when nobody is listening yet.
        NotificationCenter.default.post(name:.capeFailure,object:nil,userInfo:["copy":copy])
        presentFailureAlert(copy,on:window)
    }
    // MARK: - Window frame persistence
    private func restoreWindowFrame(){
        let screens=NSScreen.screens.map { $0.visibleFrame }
        guard let restored=WindowPreferences.restore(screens:screens) else {
            window.center()
            return
        }
        window.setFrame(restored.frame,display:false)
        // Zoom state is advisory: re-zoom only when the restored frame still
        // matches the screen's standard frame (a zoomed window).
        if restored.zoomed && !window.isZoomed {
            window.zoom(nil)
        }
    }
    private func scheduleWindowFrameSave(){
        guard !smokeTest else { return }
        windowSaveWork?.cancel()
        let work=DispatchWorkItem { [weak self] in self?.saveWindowFrameNow() }
        windowSaveWork=work
        DispatchQueue.main.asyncAfter(deadline:.now()+0.35,execute:work)
    }
    private func saveWindowFrameNow(){
        guard !smokeTest,let window,fullScreen.target == nil,
              !window.styleMask.contains(.fullScreen),!window.isMiniaturized else { return }
        WindowPreferences.save(window.frame,zoomed:window.isZoomed)
    }
    // MARK: - Fullscreen preference
    private func fullScreenEvent(_ event:FullScreenPreference.Event){
        if let preference=fullScreen.handle(event) {
            content?.fullScreenChanged(preference)
        }
    }
    func windowWillEnterFullScreen(_ notification:Notification){
        saveWindowFrameNow()
        _ = fullScreen.handle(.willEnter)
    }
    func windowDidEnterFullScreen(_ notification:Notification){ fullScreenEvent(.didEnter) }
    func windowWillExitFullScreen(_ notification:Notification){ _ = fullScreen.handle(.willExit) }
    func windowDidExitFullScreen(_ notification:Notification){
        fullScreenEvent(.didExit)
        scheduleWindowFrameSave()
    }
    func windowDidFailToEnterFullScreen(_ window:NSWindow){
        fullScreenEvent(.failEnter)
        scheduleWindowFrameSave()
    }
    func windowDidFailToExitFullScreen(_ window:NSWindow){
        fullScreenEvent(.failExit)
        scheduleWindowFrameSave()
    }
    func windowShouldClose(_ sender:NSWindow)->Bool {
        // A photo still rendering would be lost when the app terminates after
        // the last window closes. Ask first; cancelling is cooperative and
        // never writes a partial PNG.
        if photoInFlight {
            let alert=NSAlert()
            alert.messageText="正在渲染照片"
            alert.informativeText="关闭窗口会丢弃尚未保存的照片。"
            alert.addButton(withTitle:"继续渲染")
            alert.addButton(withTitle:"取消拍摄并关闭")
            if alert.runModal() != .alertSecondButtonReturn { return false }
            NotificationCenter.default.post(name:.capePhotoCancel,object:nil)
            // The user already chose "cancel photo and close"; clearing the
            // in-flight flag here prevents applicationShouldTerminate (run as
            // the last window closes) from asking a second time while the
            // background sample is still unwinding.
            photoInFlight=false
        }
        _ = fullScreen.handle(.shouldClose)
        saveWindowFrameNow()
        return true
    }
    func windowWillClose(_ notification:Notification){ saveWindowFrameNow() }
    func windowDidResize(_ notification:Notification){ scheduleWindowFrameSave() }
    func windowDidMove(_ notification:Notification){ scheduleWindowFrameSave() }
    func windowDidEndLiveResize(_ notification:Notification){ scheduleWindowFrameSave() }
    func windowDidChangeScreen(_ notification:Notification){ scheduleWindowFrameSave() }
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {
        if photoInFlight {
            let alert=NSAlert()
            alert.messageText="正在渲染照片"
            alert.informativeText="退出会丢弃尚未保存的照片。"
            alert.addButton(withTitle:"继续渲染")
            alert.addButton(withTitle:"退出并放弃照片")
            if alert.runModal() != .alertSecondButtonReturn { return .terminateCancel }
            NotificationCenter.default.post(name:.capePhotoCancel,object:nil)
            photoInFlight=false
        }
        saveWindowFrameNow()
        if let preference=fullScreen.handle(.shouldTerminate) {
            content?.fullScreenChanged(preference)
        }
        return .terminateNow
    }
    func applicationWillTerminate(_ notification:Notification){
        _ = fullScreen.handle(.willTerminate)
        saveWindowFrameNow()
        for token in observers { NotificationCenter.default.removeObserver(token) }
        observers.removeAll()
        if instanceLockFD >= 0 { close(instanceLockFD);instanceLockFD = -1 }
    }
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
