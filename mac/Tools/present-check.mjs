// Optional, standalone onscreen measurement. Nothing here runs as part of game startup.
// From storm-villa, with Node 22 and Swift targeting Apple silicon / macOS 14:
//   node mac/Tools/present-check.mjs .mac-build/present --build
//   .mac-build/present/present-check --self-test                 # no window or GPU
//   .mac-build/present/present-check --verify mac/Build/岬雨.app  # no window or GPU
//   VIEW=1 LEVEL=2 WARMUP=4 DURATION=30 EXPECTED_BUILD=cr-... \
//     .mac-build/present/present-check mac/Build/岬雨.app .mac-build/result
// For a snapshot, set PRESENT_SOURCES to its mac/Sources directory at build time.
// Choose a fresh result directory. The diagnostic opens a small, click-through
// nonactivating panel. User input, sound, HUD, preferences and auto scaling are absent.
// It reports presentation of the native 1920x1080 drawable, composited to the panel.
// It does not measure fullscreen scanout or the foreground application's full workload.
import fs from 'node:fs'
import {createHash} from 'node:crypto'
import {spawnSync} from 'node:child_process'
import {dirname, join, resolve} from 'node:path'
import {fileURLToPath} from 'node:url'

const [folder, mode = '--typecheck', ...extra] = process.argv.slice(2)
if (!folder || extra.length || !['--build', '--typecheck', '--generate'].includes(mode)) {
  throw Error('Usage: node present-check.mjs temporary-directory [--typecheck | --build | --generate]')
}
const here = fileURLToPath(import.meta.url)
const source = fs.realpathSync(process.env.PRESENT_SOURCES || join(dirname(here), '../Sources'))
fs.mkdirSync(resolve(folder), {recursive:true})
const out = fs.realpathSync(folder)
if ([source, dirname(here), fs.realpathSync(join(dirname(here), '../Sources'))].includes(out)) {
  throw Error('Use a separate diagnostic directory')
}
const sha = bytes => createHash('sha256').update(bytes).digest('hex')
const names = ['World','Rain','Renderer','Player','Navigation','HouseVisibility','Visibility','Upscaler','Forest',
  'ForestPanels','ForestStill','StillView','Rest','AssetCatalog','AssetValidation','Adjustments'].filter(name => fs.existsSync(join(source,name+'.swift')))
const read = name => fs.readFileSync(join(source, name+'.swift'), 'utf8')
const inputs = new Map(names.map(name => [name, read(name)]))
const hashes = names.map(name => '    "mac/Sources/'+name+'.swift":"'+sha(inputs.get(name))+'"')
const once = (text, pattern, sub) => {
  if ([...text.matchAll(pattern)].length !== 1) throw Error('Renderer changed, expected one '+pattern)
  return text.replace(pattern, sub)
}
// Keep all encoders, signals, presentation, buffering and timing policy intact.
// The original command buffer is private to Renderer.draw. The temporary copy
// exposes one synchronous attachment point after its existing completion handler.
let renderer = once(inputs.get('Renderer'), /^final class Renderer\s*\{/gm,
  '$&\n    var observeFrame: ((MTLCommandBuffer) -> Void)?')
renderer = once(renderer, /^([ \t]+)cmd\.commit\(\)[ \t]*$/gm, '$1observeFrame?(cmd)\n$&')
const settings = inputs.get('Player').includes('var dynamicScale')
  ? 'player.settings.dynamicScale=false; player.settings.resolution=1' : ''
const swift = String.raw`
import AppKit
import MetalKit
import QuartzCore
import CryptoKit
import Darwin

private typealias Report = [String:Any]
private let inputHashes = [
__HASHES__
]
private let toolHash = "__TOOL_HASH__"
private let width = 1920, height = 1080, targetHz = 60

private struct Stamp: Decodable {
    let id, source: String
    let inputs, resources: [String:String]
    static func verify(_ app: URL) throws -> Stamp {
        let check = Process()
        check.executableURL = URL(fileURLWithPath:"/usr/bin/codesign")
        check.arguments = ["--verify","--strict","--deep",app.path]
        try check.run()
        check.waitUntilExit()
        guard check.terminationStatus == 0 else { throw Failure("App signature verification failed") }
        let root = app.appendingPathComponent("Contents/Resources")
        let data = try Data(contentsOf:root.appendingPathComponent("build.json"))
        let stamp = try JSONDecoder().decode(Stamp.self,from:data)
        if let expected = ProcessInfo.processInfo.environment["EXPECTED_BUILD"], expected != stamp.id {
            throw Failure("Expected \(expected), found \(stamp.id)")
        }
        let differences = inputHashes.keys.filter { stamp.inputs[$0] != inputHashes[$0] }.sorted()
        guard differences.isEmpty else {
            throw Failure("Renderer sources differ from \(stamp.id). Rebuild with matching PRESENT_SOURCES. \(differences)")
        }
        let shader = try Data(contentsOf:root.appendingPathComponent("lighting.metal"))
        let hash = SHA256.hash(data:shader).map { String(format:"%02x",$0) }.joined()
        guard stamp.resources["Resources/lighting.metal"] == hash else { throw Failure("Shader digest mismatch") }
        return stamp
    }
}

private struct Request {
    let app, output: URL
    let view, level: Int
    let warmup, duration: Double
    init(_ args: [String]) throws {
        guard args.count == 3 else {
            throw Failure("Usage: present-check <signed .app> <new output directory> | --verify <.app> | --self-test")
        }
        app = URL(fileURLWithPath:args[1]).standardizedFileURL.resolvingSymlinksInPath()
        output = URL(fileURLWithPath:args[2]).standardizedFileURL.resolvingSymlinksInPath()
        guard app.pathExtension == "app", !output.path.hasPrefix(app.path+"/"),
              !FileManager.default.fileExists(atPath:output.path) else {
            throw Failure("Use a signed app and a new output directory outside it")
        }
        func number(_ name:String,_ value:Double,_ range:ClosedRange<Double>) throws -> Double {
            guard let raw = ProcessInfo.processInfo.environment[name] else { return value }
            guard let v = Double(raw), v.isFinite, range.contains(v) else { throw Failure("Invalid \(name)") }
            return v
        }
        guard let camera = Int(exactly:try number("VIEW",1,1...20)),
              let quality = Int(exactly:try number("LEVEL",2,0...3)) else { throw Failure("Use integer VIEW and LEVEL") }
        view = camera
        level = quality
        warmup = try number("WARMUP",4,0...60)
        duration = try number("DURATION",30,1...300)
    }
}

// All row mutations are on the main queue. Handlers retain no drawable or
// command buffer past the callback. A missing callback differs from a zero time.
@MainActor private final class Row: @preconcurrency Encodable {
    let id, span: Int
    let warmup, key, active: Bool
    let begin: Double
    var drawableID: Int?, presentedTime: Double?, gpuStart: Double?, gpuEnd: Double?
    var acquireMs: Double = 0, threadCpuMs: Double = 0, drawWallMs: Double = 0
    var beforeCommit: Double?, gpuMs: Double?, presentationIntervalMs: Double?
    var missed60HzSlots: Int?, missedFixedVsync: Int?
    var status = "noDrawable", error: String?
    init(_ id:Int,_ span:Int,_ warmup:Bool,_ begin:Double,_ key:Bool=false,_ active:Bool=false) {
        self.id=id; self.span=span; self.warmup=warmup; self.begin=begin
        self.key=key; self.active=active
    }
    func watch(_ command: MTLCommandBuffer) {
        command.addCompletedHandler { [self] buffer in
            let start = buffer.gpuStartTime, end = buffer.gpuEndTime
            let problem = buffer.status == .completed ? nil : String(describing:buffer.error)
            DispatchQueue.main.async {
                self.gpuStart=start; self.gpuEnd=end
                if end > start && start > 0 { self.gpuMs=(end-start)*1000 }
                if let problem { self.error=problem }
            }
        }
        beforeCommit=CACurrentMediaTime()
    }
}

private struct Span {
    var start: Double
    var stop: Double?
    func duration(_ now:Double) -> Double { max(0,(stop ?? now)-start) }
}

private func distribution(_ values:[Double]) -> Report {
    let sorted=values.sorted()
    guard let first=sorted.first, let last=sorted.last else { return ["n":0] }
    func percentile(_ p:Int) -> Double { sorted[(sorted.count*p-1)/100] }
    return ["n":sorted.count,"min":first,"max":last,"mean":sorted.reduce(0,+)/Double(sorted.count),
            "p50":percentile(50),"p95":percentile(95),"p99":percentile(99)]
}

private let scenePaths = ["Resources/scene.json", "Resources/vertices.dat", "Resources/triangles.dat",
    "Resources/route.json", "Resources/lighting.metal", "Resources/room-bounds.json"]
// Same canonical scene fingerprint as mac/Tools/fingerprint.mjs context and
// MeasureMeta in mac/Sources/Walk.swift.
private func sceneFingerprint(_ resources:[String:String]) -> Report {
    var files = [String:String]()
    for path in scenePaths { if let hash = resources[path] { files[path] = hash } }
    let algorithm = "sha256(sorted 'path=fileSHA256\\\\n')"
    guard !files.isEmpty else {
        return ["fingerprint":NSNull(),"basis":"unavailable","files":[String:String](),"algorithm":algorithm]
    }
    let lines = files.keys.sorted().map { "\($0)=\(files[$0]!)\n" }.joined()
    let digest = SHA256.hash(data:Data(lines.utf8)).map { String(format:"%02x",$0) }.joined()
    return ["fingerprint":digest,"basis":"build.json","files":files,"algorithm":algorithm]
}

@MainActor private func metrics(_ rows:[Row],_ spans:[Span],_ fixedInterval:Double?) -> Report {
    let sample=rows.filter { !$0.warmup }
    // A 60 Hz renderer intentionally holds each frame for two refreshes on a
    // fixed 120 Hz screen. A nonintegral divisor has no single expected hold.
    let hold=fixedInterval.flatMap { period -> Int? in
        guard period.isFinite, period>0 else {return nil}
        let ratio=max(1,1/(Double(targetHz)*period))
        return abs(ratio-ratio.rounded())<0.01 ? Int(ratio.rounded()) : nil
    }
    var previous: Row?
    var timingBreaks=0
    for row in rows {
        row.presentationIntervalMs=nil; row.missed60HzSlots=nil; row.missedFixedVsync=nil
        guard row.beforeCommit != nil else { continue }
        if row.error != nil { row.status="metalError"; previous=nil; continue }
        guard let t=row.presentedTime else { row.status="missingHandler"; previous=nil; continue }
        guard t>0 else { row.status="zeroTime"; continue }
        let span=spans[row.span]
        guard t>=span.start, t<=(span.stop ?? .infinity) else {
            row.status="outsideVisibleSpan"; previous=nil; continue
        }
        row.status="presented"
        guard !row.warmup else { continue }
        if let prior=previous, prior.span==row.span, let from=prior.presentedTime {
            let delta=t-from
            if delta>0 {
                row.presentationIntervalMs=delta*1000
                row.missed60HzSlots=max(0,Int((delta*Double(targetHz)).rounded())-1)
                if let fixedInterval, let hold {
                    row.missedFixedVsync=max(0,Int((delta/fixedInterval).rounded())-hold)
                }
            } else { timingBreaks+=1 }
        }
        previous=row
    }
    let intervals=sample.compactMap(\.presentationIntervalMs).sorted()
    let n=intervals.count, slow=n>=100 ? (n+99)/100 : 0
    let low: Double? = slow>0 ? 1000*Double(slow)/intervals.suffix(slow).reduce(0,+) : nil
    let fps: Double? = n>0 ? 1000*Double(n)/intervals.reduce(0,+) : nil
    let commits=sample.filter { $0.beforeCommit != nil }
    let fixedMisses: Int? = hold == nil || n==0 ? nil : sample.compactMap(\.missedFixedVsync).reduce(0,+)
    let missedTargets: Int? = n==0 ? nil : sample.compactMap(\.missed60HzSlots).reduce(0,+)
    return [
        "drawAttempts":sample.count, "submitted":commits.count,
        "statuses":Dictionary(grouping:sample,by:\.status).mapValues(\.count),
        "presented":sample.filter { $0.status=="presented" }.count,
        "missingCompletion":commits.filter { $0.gpuEnd==nil }.count,
        "nonMonotonicPresentationTimes":timingBreaks, "validIntervals":n,
        "fps":fps as Any, "onePercentLowFps":low as Any, "onePercentLowFrames":slow,
        "presentationIntervalMs":distribution(intervals),
        "estimatedMissed60HzSlots":missedTargets as Any,
        "expectedFixedRefreshesPerTarget":hold as Any,
        "estimatedMissedFixedVsync":fixedMisses as Any,
        "cpuThreadMs":distribution(commits.map(\.threadCpuMs)),
        "cpuDrawWallMs":distribution(commits.map(\.drawWallMs)),
        "drawableAcquireMs":distribution(sample.map(\.acquireMs)),
        "gpuMs":distribution(commits.compactMap(\.gpuMs))
    ]
}

private final class CornerPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor private final class PresentationRun: NSObject, NSApplicationDelegate, NSWindowDelegate, MTKViewDelegate {
    let request: Request, stamp: Stamp, player: Player, renderer: Renderer
    private let loadMs: Double
    private var panel: CornerPanel!
    private var surface: MTKView!
    private var started=0.0, last=0.0, visibleSeconds=0.0
    private var rows=[Row](), events=[Report](), spans=[Span]()
    private var exposed=false, sleeping=false, systemAsleep=false, sessionInactive=false
    private var draining=false, fault: String?
    private var metadata=Report()
    private var fixedInterval: Double?
    private var originalScreen:NSScreen?

    init(_ request: Request,_ stamp: Stamp) throws {
        self.request=request; self.stamp=stamp
        let start=CACurrentMediaTime()
        let root=request.app.appendingPathComponent("Contents/Resources")
        let gpu=try checked(MTLCreateSystemDefaultDevice(),"Metal unavailable")
        guard gpu.supportsRaytracing else {throw Failure("No ray tracing support")}
        let world=try World(gpu,path:root)
        let shader=try String(contentsOf:root.appendingPathComponent("lighting.metal"),encoding:.utf8)
        renderer=try Renderer(world,source:shader)
        player=try Player(at:root)
        player.settings.quality=request.level
        player.settings.renderScale=1
        __SETTINGS__
        guard world.config.locations.indices.contains(request.view-1) else { throw Failure("Invalid camera") }
        player.action("snap",request.view-1)
        player.setTime(0); player.advance(0)
        guard player.state.place == request.view-1 else { throw Failure("Camera did not match") }
        loadMs=(CACurrentMediaTime()-start)*1000
        super.init()
    }

    func applicationDidFinishLaunching(_ notification:Notification) {
        guard let screen=NSScreen.main else { print("SKIP no desktop display"); exit(77) }
        originalScreen=screen
        let room=screen.visibleFrame
        let units=floor(min(24,room.width/64,room.height/36))
        guard units>=4 else { print("SKIP no room for panel"); exit(77) }
        let rect=NSRect(x:room.maxX-16*units-12,y:room.minY+12,width:16*units,height:9*units)
        panel=CornerPanel(contentRect:rect,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.isReleasedWhenClosed=false
        panel.hidesOnDeactivate=false
        panel.isFloatingPanel=false
        panel.level = .normal
        panel.ignoresMouseEvents=true
        panel.hasShadow=false
        panel.isOpaque=true
        panel.animationBehavior = .none
        panel.backgroundColor = .black
        surface=MTKView(frame:NSRect(origin:.zero,size:rect.size),device:renderer.device)
        surface.isPaused=true
        surface.enableSetNeedsDisplay=false
        surface.framebufferOnly=false
        surface.colorPixelFormat = .bgra8Unorm
        surface.preferredFramesPerSecond=targetHz
        surface.autoResizeDrawable=false
        surface.delegate=self
        panel.contentView=surface
        surface.drawableSize=CGSize(width:width,height:height)
        let sync=(surface.layer as? CAMetalLayer)?.displaySyncEnabled
        let lo=screen.minimumRefreshInterval, hi=screen.maximumRefreshInterval
        if lo>0 && abs(lo-hi)<1e-7 && sync == true { fixedInterval=lo }
        let proc=ProcessInfo.processInfo
        metadata=[
            "build":stamp.id,"source":stamp.source,"sourceHashes":inputHashes,"toolSHA256":toolHash,
            "shaderSHA256":stamp.resources["Resources/lighting.metal"] as Any,
            "created":ISO8601DateFormatter().string(from:Date()),"gpu":renderer.device.name,
            "os":proc.operatingSystemVersionString,"thermalStart":proc.thermalState.rawValue,
            "lowPowerMode":proc.isLowPowerModeEnabled,"loadMs":loadMs,
            "mode":"Passive non-key panel, production async renderer, no input, HUD or audio",
            "targetHz":targetHz,"width":width,"height":height,"nativeScale":1,
            "windowPoints":[rect.origin.x,rect.origin.y,rect.width,rect.height],
            "backingScale":screen.backingScaleFactor,"screenMaxFps":screen.maximumFramesPerSecond,
            "minRefreshSeconds":lo,"maxRefreshSeconds":hi,"displaySyncEnabled":sync as Any,
            "fixedRefreshSeconds":fixedInterval as Any,"view":request.view,"level":request.level,
            "warmupSeconds":request.warmup,"requestedSeconds":request.duration
        ]
        let center=NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification,NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.willSleepNotification,NSWorkspace.didWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification,NSWorkspace.sessionDidResignActiveNotification,
                     NSWorkspace.activeSpaceDidChangeNotification] {
            center.addObserver(self,selector:#selector(workspaceChanged(_:)),name:name,object:nil)
        }
        started=CACurrentMediaTime()
        panel.delegate=self
        panel.orderFrontRegardless()
        update("open")
        Task { @MainActor in await run() }
    }

    @objc private func workspaceChanged(_ event: Notification) {
        switch event.name {
        case NSWorkspace.screensDidSleepNotification: sleeping=true
        case NSWorkspace.screensDidWakeNotification: sleeping=false
        case NSWorkspace.willSleepNotification: systemAsleep=true
        case NSWorkspace.didWakeNotification: systemAsleep=false
        case NSWorkspace.sessionDidResignActiveNotification: sessionInactive=true
        case NSWorkspace.sessionDidBecomeActiveNotification: sessionInactive=false
        default: break
        }
        update(event.name.rawValue)
    }
    func windowDidChangeOcclusionState(_ n:Notification) { update("occlusion") }
    func windowDidBecomeKey(_ n:Notification) { update("becameKey") }
    func windowDidResignKey(_ n:Notification) { update("resignedKey") }
    func windowDidChangeScreen(_ n:Notification) {
        if started>0 && !draining, let current=panel.screen, current != originalScreen {
            fault="Display changed during measurement"
        }
        update("displayChanged")
    }
    func applicationDidChangeScreenParameters(_ n:Notification) {
        if started>0 && !draining { fault="Display settings changed during measurement" }
    }
    func applicationDidBecomeActive(_ n:Notification) { update("appActive") }
    func applicationDidResignActive(_ n:Notification) { update("appInactive") }
    func applicationDidHide(_ n:Notification) { update("hidden") }
    func applicationDidUnhide(_ n:Notification) { update("unhidden") }

    private func update(_ reason:String) {
        guard started>0 else {return}
        let now=CACurrentMediaTime(), visible=panel.occlusionState.contains(.visible)
        let canShow=visible && panel.isVisible && panel.isOnActiveSpace && !NSApp.isHidden
            && !panel.isMiniaturized && !sleeping && !systemAsleep && !sessionInactive
        if panel.isKeyWindow || NSApp.isActive { fault="Passive test received focus" }
        guard canShow != exposed || reason != "poll" else {return}
        if canShow != exposed {
            if canShow { spans.append(Span(start:now)) }
            else {
                spans[spans.count-1].stop=now
                visibleSeconds+=spans.last!.duration(now)
            }
            exposed=canShow
            last=0
            surface.isPaused = !canShow || draining || fault != nil
        }
        events.append(["time":now,"cause":reason,"key":panel.isKeyWindow,"active":NSApp.isActive,
                       "unoccluded":visible,"visible":panel.isVisible,"onSpace":panel.isOnActiveSpace,
                       "hidden":NSApp.isHidden,"eligible":canShow,"draining":draining])
    }

    private func elapsed(_ now:Double) -> Double {
        visibleSeconds + (exposed ? spans.last!.duration(now) : 0)
    }

    func mtkView(_ view:MTKView,drawableSizeWillChange size:CGSize) {}
    func draw(in view:MTKView) {
        guard exposed && !draining && fault==nil else {return}
        let start=CACurrentMediaTime(), cpu=clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        let row=Row(rows.count,spans.count-1,elapsed(start)<request.warmup,start,panel.isKeyWindow,NSApp.isActive)
        rows.append(row)
        defer {
            row.threadCpuMs=Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)-cpu)*1e-6
            row.drawWallMs=(CACurrentMediaTime()-start)*1000
        }
        let drawable=view.currentDrawable
        let now=CACurrentMediaTime()
        row.acquireMs=(now-start)*1000
        guard let drawable else {return}
        guard drawable.texture.width==width && drawable.texture.height==height else {
            fault="Unexpected drawable size"; return
        }
        row.drawableID=drawable.drawableID
        drawable.addPresentedHandler { item in
            let t=item.presentedTime
            DispatchQueue.main.async {row.presentedTime=t}
        }
        let dt:Float = last==0 ? 0 : min(0.093,Float(now-last))
        last=now
        player.advance(dt)
        renderer.observeFrame=row.watch
        defer {renderer.observeFrame=nil}
        do {
            _=try renderer.draw(player,dt,to:drawable.texture,present:drawable,sync:false)
            guard row.beforeCommit != nil && renderer.attachments?.width==width &&
                    renderer.attachments?.height==height else { fault="Unexpected render size or missing command hook"; return }
        } catch { fault=String(describing:error); row.error=fault; row.status="drawError" }
    }

    private func run() async {
        let limit=request.warmup+request.duration
        while fault==nil && elapsed(CACurrentMediaTime())<limit {
            try? await Task.sleep(for:.milliseconds(50))
            update("poll")
            if CACurrentMediaTime()-started>limit+8 { break }
        }
        draining=true
        surface.isPaused=true
        let end=CACurrentMediaTime(), active=elapsed(end)
        let submitted=rows.filter { $0.beforeCommit != nil }
        while CACurrentMediaTime()-end<3 &&
              submitted.contains(where:{$0.gpuEnd==nil || $0.presentedTime==nil}) {
            try? await Task.sleep(for:.milliseconds(16))
        }
        update("drained")
        let drained=CACurrentMediaTime()
        panel.delegate=nil
        panel.orderOut(nil)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        let report=metrics(rows,spans,fixedInterval)
        let missing=submitted.filter { $0.gpuEnd==nil || $0.presentedTime==nil }.count
        if let problem=rows.compactMap(\.error).first { fault=problem }
        let enough=(report["validIntervals"] as? Int ?? 0)>0
        let complete=active>=limit && enough && missing==0 && fault==nil
        metadata["summary"]=report
        metadata["complete"]=complete
        metadata["error"]=fault as Any
        metadata["wallSeconds"]=end-started
        metadata["activeSeconds"]=active
        metadata["invisibleSeconds"]=max(0,end-started-active)
        metadata["drainSeconds"]=drained-end
        metadata["missingCallbacksIncludingWarmup"]=missing
        metadata["events"]=events
        metadata["visibleSpans"]=spans.map { [$0.start,$0.stop ?? drained] }
        metadata["thermalEnd"]=ProcessInfo.processInfo.thermalState.rawValue
        metadata["method"]=[
            "time":"Seconds of host uptime. Excludes warmup and does not bridge visibility gaps or missing handlers.",
            "fps":"Count of valid presentedTime intervals divided by their total time.",
            "onePercentLowFps":"1000 / mean of the slowest ceil(N/100) interval milliseconds, null when N < 100.",
            "misses":"Per interval, max(0, round(interval / period) - expected hold). Hold is 1 for the 60 Hz target. Fixed-refresh estimates allow intentional divisors, null on variable or incompatible refresh rates.",
            "cpu":"CPU time of the draw thread only. Wall time also includes drawable acquisition and submission waits.",
            "gpu":"Command-buffer execution from GPU start to GPU end, read in the completion handler.",
            "zeroTime":"The presentation handler returned zero. A timed-out handler is separately classified as missingHandler."
        ]
        do {
            let encoder=JSONEncoder()
            encoder.outputFormatting=[.sortedKeys]
            try encoder.encode(rows).write(to:request.output.appendingPathComponent("frames.json"),options:.atomic)
            let verified=try Stamp.verify(request.app)
            guard verified.id==stamp.id else { throw Failure("Build changed while collecting data") }
            let data=try JSONSerialization.data(withJSONObject:metadata,options:[.prettyPrinted,.sortedKeys])
            try data.write(to:request.output.appendingPathComponent("summary.json"),options:.atomic)
            // Measurement metadata (P1 008): build, scene fingerprint, actual
            // drawable/render dimensions, view/level, weather defaults and
            // feature switches. The panel always renders native 1920x1080.
            var featureFlags=[String:Any]()
            let processEnv=ProcessInfo.processInfo.environment
            for flag in ["CAPE_NO_STILL","CAPE_NO_FINE_LEAVES","CAPE_NO_ROOM_CACHE","CAPE_NO_BOUNCE_CACHE","CAPE_NO_LAMP_CACHE"] {
                featureFlags[flag]=processEnv[flag] ?? NSNull()
            }
            let processInfo=ProcessInfo.processInfo
            let meta:Report=[
                "schema":1,"tool":"present-check","toolVersion":1,
                "created":metadata["created"] as? String ?? ISO8601DateFormatter().string(from:Date()),
                "build":stamp.id,"buildSource":stamp.source,"buildInputs":["count":stamp.inputs.count],
                "scene":sceneFingerprint(stamp.resources),
                "resources":request.app.appendingPathComponent("Contents/Resources").path,
                "host":["gpu":metadata["gpu"] as? String ?? "","os":processInfo.operatingSystemVersionString,
                        "logicalCPUs":processInfo.processorCount,"memoryBytes":processInfo.physicalMemory],
                "measurement":["outputWidth":width,"outputHeight":height,"inputWidth":width,"inputHeight":height,
                    "scale":1,"quality":request.level,"targetFPS":targetHz,"view":request.view,
                    "warmupSeconds":request.warmup,"requestedSeconds":request.duration,
                    "weather":["rain":1,"wind":0.92,"daylight":1,"lamplight":1,"exposure":1,
                               "source":"GameOptions defaults; present-check does not vary weather"],
                    "lightning":false,"features":featureFlags,
                    "renderer":"window-async","clock":"host uptime + presentedTime"] as Report
            ]
            try JSONSerialization.data(withJSONObject:meta,options:[.prettyPrinted,.sortedKeys])
                .write(to:request.output.appendingPathComponent("meta.json"),options:.atomic)
            print(stamp.id,complete ? "OK":"INCOMPLETE",request.output.path)
            print(String(decoding:try JSONSerialization.data(withJSONObject:report,options:.sortedKeys),as:UTF8.self))
            if let fault {print("ERROR",fault); exit(1)}
            exit(complete ? 0:77)
        } catch { print("ERROR",error); exit(1) }
    }
}

@main @MainActor private enum PresentCheck {
    static func main() {
        do {
            let args=CommandLine.arguments
            if args.count==2 && args[1]=="--self-test" {
                try selfTest()
                return
            }
            if args.count==3 && args[1]=="--verify" {
                let stamp=try Stamp.verify(URL(fileURLWithPath:args[2]).standardizedFileURL)
                print("Verified",stamp.id,inputHashes.count,"production Swift inputs and signed resources")
                return
            }
            let request=try Request(args)
            let stamp=try Stamp.verify(request.app)
            try FileManager.default.createDirectory(at:request.output,withIntermediateDirectories:true)
            let app=NSApplication.shared
            guard app.setActivationPolicy(.accessory), NSScreen.main != nil else {
                print("SKIP no desktop session"); exit(77)
            }
            let run=try PresentationRun(request,stamp)
            app.delegate=run
            withExtendedLifetime(run) {app.run()}
        } catch {print("ERROR",error); exit(1)}
    }

    static func selfTest() throws {
        precondition(NSApp==nil)
        func row(_ id:Int,_ t:Double?,_ segment:Int=0,_ warmup:Bool=false) -> Row {
            let r=Row(id,segment,warmup,Double(id))
            r.beforeCommit=1; r.gpuEnd=2; r.presentedTime=t
            return r
        }
        let spans=[Span(start:1,stop:4),Span(start:10,stop:15)]
        let steady=(0...100).map {row($0,1+Double($0)/60)}
        let clean=metrics(steady,spans,1/60)
        let fps=try checked(clean["fps"] as? Double,"fps missing")
        let low=try checked(clean["onePercentLowFps"] as? Double,"low missing")
        guard abs(fps-60)<1e-6,abs(low-60)<1e-6, clean["validIntervals"] as? Int==100,
              clean["estimatedMissedFixedVsync"] as? Int==0 else {throw Failure("Steady-state statistics")}
        let fast=metrics(steady,spans,1/120)
        guard fast["estimatedMissedFixedVsync"] as? Int==0,
              fast["expectedFixedRefreshesPerTarget"] as? Int==2 else {throw Failure("120 Hz intentional hold")}
        let incompatible=metrics(steady,spans,1/144)
        guard incompatible["estimatedMissedFixedVsync"] as? Int==nil else {throw Failure("Fractional cadence")}
        let slow=steady+[row(101,1+103.0/60)]
        let mixed=metrics(slow,spans,1/60)
        let tail=try checked(mixed["onePercentLowFps"] as? Double,"slow tail missing")
        guard abs(tail-30)<1e-6, mixed["estimatedMissedFixedVsync"] as? Int==2 else {
            throw Failure("Long interval or slowest-percent rounding")
        }
        let gap=[row(0,1,0,true),row(1,2),row(2,0),row(3,2+2.0/60),row(4,nil),row(5,3),
                 row(6,10,1),row(7,10+1.0/60,1),row(8,16,1),Row(9,1,false,14)]
        let short=metrics(gap,spans,nil)
        let data=try JSONSerialization.data(withJSONObject:short)
        let json=try checked(try JSONSerialization.jsonObject(with:data) as? Report,"Invalid report")
        guard json["validIntervals"] as? Int==2, json["estimatedMissed60HzSlots"] as? Int==1,
              json["estimatedMissedFixedVsync"] is NSNull, json["onePercentLowFps"] is NSNull,
              gap[2].status=="zeroTime", gap[4].status=="missingHandler",
              gap[8].status=="outsideVisibleSpan",gap[9].status=="noDrawable",NSApp==nil else {
            throw Failure("Unpresented, unavailable and discontinuous samples")
        }
        _=try JSONEncoder().encode(gap)
        print("PASS 60 Hz, delayed frames, 1% Low, VRR, occlusion, missing callbacks, warmup, no NSApplication")
    }
}
`.replace('__HASHES__',hashes.join(',\n')).replace('__SETTINGS__',settings)
   .replace('__TOOL_HASH__',sha(fs.readFileSync(here)))

const marker = '// Generated by present-check.mjs for the standalone window measurement.\n'
const generated = new Map([['MeasuredRenderer.swift',renderer],['PresentCheck.swift',swift]])
for (const [name,body] of generated) {
  const dest = join(out,name)
  if (fs.existsSync(dest) && !fs.readFileSync(dest,'utf8').startsWith(marker)) {
    throw Error('Refusing to replace '+dest)
  }
  const tmp = dest+'.'+process.pid
  fs.writeFileSync(tmp,marker+body,{flag:'wx'})
  fs.renameSync(tmp,dest)
}
if (mode !== '--generate') {
  const args = ['-target','arm64-apple-macos14.0','-swift-version','5','-module-cache-path',join(out,'cache')]
  const binary = join(out,'present-check')
  const tmp = binary+'.'+process.pid
  if (mode === '--build') args.push('-O','-whole-module-optimization','-o',tmp)
  else args.push('-typecheck')
  args.push(...names.filter(n=>n!=='Renderer').map(n=>join(source,n+'.swift')))
  args.push(...Array.from(generated.keys(),name=>join(out,name)))
  const result=spawnSync('swiftc',args,{stdio:'inherit'})
  if (result.error) throw result.error
  if (result.status !== 0) process.exit(result.status ?? 1)
  for (const [name,body] of inputs) if (read(name)!==body) throw Error('Source changed while compiling '+name)
  if (mode === '--build') {
    fs.renameSync(tmp,binary)
    console.log(binary)
  } else console.log('Presentation diagnostic typecheck OK')
}
