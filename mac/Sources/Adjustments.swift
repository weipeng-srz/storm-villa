import CoreGraphics
import Foundation

// The same range drives pointer input, knob position and the value label.
// All distances are metres, times are local solar hours and angles are degrees.
enum Adjustment:Int,CaseIterable {
    case hour=300, rain, wind, windAngle, clouds, swell, mist, lightningRate, daylight, lamplight
    case master, ocean, rainfall, gusts, room, steps, thunder
    case speed, sensitivity, fov, motion, inertia, exposure

    typealias Control=(name:String, path:WritableKeyPath<GameOptions,Float>, span:ClosedRange<Float>)
    var control:Control {
        switch self {
        case .hour:          return ("时间",\.hour,0...24)
        case .rain:          return ("雨量",\.rain,0...1.5)
        case .wind:          return ("风力",\.wind,0...1.5)
        case .windAngle:     return ("风向",\.windAngle,-180...180)
        case .clouds:        return ("云量",\.clouds,0...1)
        case .swell:         return ("海浪",\.swell,0...2)
        case .mist:          return ("海雾",\.mist,0...2)
        case .lightningRate: return ("雷暴频率",\.lightningRate,0...2)
        case .daylight:      return ("天光",\.daylight,0.025...1.5)
        case .lamplight:     return ("室内灯光",\.lamplight,0...1.5)
        case .master:        return ("总音量",\.volume,0...1)
        case .ocean:         return ("海浪",\.oceanVolume,0...1.5)
        case .rainfall:      return ("降雨",\.rainVolume,0...1.5)
        case .gusts:         return ("海风",\.windVolume,0...1.5)
        case .room:          return ("室内环境",\.roomVolume,0...1.5)
        case .steps:         return ("脚步",\.stepVolume,0...1.5)
        case .thunder:       return ("雷声",\.thunderVolume,0...1.5)
        case .speed:         return ("步行速度",\.speed,0.5...3)
        case .sensitivity:   return ("鼠标速度",\.sensitivity,0.15...3)
        case .fov:           return ("垂直视角",\.fov,35...82)
        case .motion:        return ("步态幅度",\.motion,0...2)
        case .inertia:       return ("镜头惯性",\.inertia,0...1)
        case .exposure:      return ("曝光",\.exposure,0.16...2.4)
        }
    }
    func apply(_ position:Float,to settings:inout GameOptions){
        let (_,path,range)=control
        var value=range.lowerBound+min(1,max(0,position))*(range.upperBound-range.lowerBound)
        if self == .hour {value=(value*12).rounded()/12}
        if self == .windAngle {value=value.rounded()}
        settings[keyPath:path]=min(range.upperBound,max(range.lowerBound,value))
        if self == .master {settings.muted=false}
        if self == .lightningRate {settings.lightning=value>0}
        if self == .motion {settings.headBob=value>0}
    }
    func read(_ settings:GameOptions)->(CGFloat,String){
        let (_,path,range)=control
        let v=settings[keyPath:path]
        let progress=CGFloat(min(1,max(0,(v-range.lowerBound)/(range.upperBound-range.lowerBound))))
        let display:String
        switch self {
        case .hour:
            // The right end of the track is 24:00, not a wrapped 00:00.
            let minutes=Int((v*60).rounded())
            display=minutes>=1440 ? "24:00" : String(format:"%02d:%02d",minutes/60,minutes%60)
        case .speed:display=String(format:"%.1f m/s",v)
        case .windAngle,.fov:display=String(format:"%.0f°",v)
        case .lightningRate:display=settings.lightning ? String(format:"%.1f×",v):"关闭"
        case .exposure:display=String(format:"%+.1f EV",log2(v))
        default:
            // Keep the 2.5% daylight floor readable instead of rounding it to 2%.
            let percent=v*100
            display=abs(percent-percent.rounded())<0.05 ? String(format:"%.0f%%",percent)
                : percent<10 ? String(format:"%.1f%%",percent) : String(format:"%.0f%%",percent)
        }
        return (progress,display)
    }
}

// MARK: - Accessibility and keyboard stepping for the 23 sliders
// Interface.swift draws its own controls; these helpers give the (locked) view
// everything it needs to expose sliders to VoiceOver and adjust them from the
// keyboard without duplicating range knowledge.
extension Adjustment {
    var accessibilityLabel:String { control.name }
    func accessibilityValue(_ settings:GameOptions)->String { read(settings).1 }
    /// Fraction of the track moved by one arrow-key press.
    var keyboardStep:Float { self == .hour ? 1.0/24.0 : self == .windAngle ? 5.0/360.0 : 0.05 }
    var accessibilityHint:String {
        let range=control.span
        switch self {
        case .hour: return "太阳时间，0 到 24 时；左右方向键每次调整 1 小时"
        case .windAngle: return "风向，-180° 到 180°；左右方向键每次调整 5°"
        case .speed: return "步行速度，\(range.lowerBound) 到 \(range.upperBound) 米每秒"
        case .fov: return "垂直视角，\(Int(range.lowerBound))° 到 \(Int(range.upperBound))°"
        case .exposure: return "曝光补偿，-2.6 到 +1.3 EV"
        case .master,.ocean,.rainfall,.gusts,.room,.steps,.thunder:
            return "音量；左右方向键每次调整 5%"
        default: return "左右方向键每次调整 5%"
        }
    }
    /// Move the slider by one keyboard step from its current value.
    func nudge(_ settings:inout GameOptions,by direction:Int){
        guard direction != 0 else { return }
        let position=Float(read(settings).0)
        let delta=keyboardStep*(direction>0 ? 1 : -1)
        apply(min(1,max(0,position+delta)),to:&settings)
    }
}

// MARK: - Quality / resolution / render-scale model (decoupled)
// quality, display resolution and the render-scale mode are three independent
// choices. Selecting a quality preset only changes `quality`; it never resets
// the user's MetalFX/render-scale choice, and "流畅" never implies dynamic
// scaling. Dynamic scaling is only entered by explicitly choosing `.auto`.
enum RenderMode:Int,CaseIterable,Equatable {
    case native=0, quality, balanced, auto

    /// Same wording as the old `GameOptions.resolutionName` so existing toasts
    /// and the HUD do not drift while the model moves here.
    var label:String {
        switch self {
        case .native: return "原生分辨率"
        case .quality: return "MetalFX 优质"
        case .balanced: return "MetalFX 均衡"
        case .auto: return "自动 MetalFX"
        }
    }
    var shortLabel:String {
        switch self {
        case .native: return "原生"
        case .quality: return "MetalFX 优质"
        case .balanced: return "MetalFX 均衡"
        case .auto: return "自动调节"
        }
    }
    var accessibilityLabel:String {
        switch self {
        case .native: return "原生分辨率，不缩放"
        case .quality: return "MetalFX 优质，渲染比例为四分之三"
        case .balanced: return "MetalFX 均衡，渲染比例为三分之二"
        case .auto: return "自动调节，根据显卡耗时动态改变渲染比例"
        }
    }
    var requiresMetalFX:Bool { self != .native }
    var usesDynamicScale:Bool { self == .auto }
    /// Scale written into `renderScale` for this mode. Auto keeps a nominal 1
    /// and lets AdaptiveScale choose the actual ratio.
    var scale:Float {
        switch self {
        case .native,.auto: return 1
        case .quality: return 0.75
        case .balanced: return 2.0/3.0
        }
    }
    /// X cycles native → quality → balanced → native. Auto is explicit only;
    /// leaving auto with X goes to quality (the old cycle behaviour), so the
    /// three X presses from a native start still end at native.
    var nextInCycle:RenderMode {
        switch self {
        case .native: return .quality
        case .quality: return .balanced
        case .balanced: return .native
        case .auto: return .quality
        }
    }
}

extension GameOptions {
    var renderMode:RenderMode {
        if dynamicScale { return .auto }
        if renderScale > 0.9 { return .native }
        if renderScale > 0.7 { return .quality }
        return .balanced
    }
    var renderModeLabel:String { renderMode.label }
    var qualityName:String { ["流畅","高画质","极致光追","摄影"][min(3,max(0,quality))] }

    /// Select one of the four quality presets. Only `quality` changes.
    @discardableResult
    mutating func selectQuality(_ value:Int)->Bool {
        let next=min(3,max(0,value))
        guard quality != next else { return false }
        quality=next
        return true
    }
    /// Select a display-resolution preset; out-of-range values are ignored.
    @discardableResult
    mutating func selectResolution(_ value:Int)->Bool {
        guard GameOptions.resolutionNames.indices.contains(value),resolution != value else { return false }
        resolution=value
        return true
    }
    /// Select native / MetalFX quality / MetalFX balanced / automatic. Both
    /// `dynamicScale` and `renderScale` change together so readers never see a
    /// half-applied mode. Devices without MetalFX can only use native.
    @discardableResult
    mutating func selectRenderMode(_ mode:RenderMode,metalFX:Bool)->Bool {
        let effective=metalFX ? mode : .native
        let before=(dynamicScale,renderScale)
        dynamicScale=effective.usesDynamicScale
        renderScale=effective.scale
        return before != (dynamicScale,renderScale)
    }
    /// X key: native → quality → balanced → native. From auto it leaves auto.
    @discardableResult
    mutating func cycleRenderMode(metalFX:Bool)->Bool {
        guard metalFX else { return selectRenderMode(.native,metalFX:false) }
        return selectRenderMode(renderMode.nextInCycle,metalFX:true)
    }
    /// Reset every setting to the device-adaptive defaults, keeping the user's
    /// fullscreen preference (same policy as before, now in one place).
    mutating func resetAll(to defaults:GameOptions) {
        let keepFullScreen=fullScreen
        self=defaults
        fullScreen=keepFullScreen
    }
    /// "恢复黄昏": restore the default weather/time/light, keep lightning off
    /// (same values as the old inline loop in GameView).
    mutating func resetDusk() {
        let defaults=GameOptions()
        for item in [Adjustment.hour,.rain,.wind,.windAngle,.swell,.mist,.clouds,.lamplight,.daylight,.lightningRate] {
            let path=item.control.path
            self[keyPath:path]=defaults[keyPath:path]
        }
        lightning=false
    }
    /// "重置混音": restore all volume sliders and unmute.
    mutating func resetMix() {
        let defaults=GameOptions()
        for item in [Adjustment.master,.ocean,.rainfall,.gusts,.room,.steps,.thunder] {
            let path=item.control.path
            self[keyPath:path]=defaults[keyPath:path]
        }
        muted=false
    }
}

/// Two-step confirmation for destructive resets. The first press arms the
/// button for a few seconds; a second press within the window confirms. Any
/// other action, menu change or expiry disarms it.
struct ResetConfirmation:Equatable {
    enum Scope:Int,Equatable { case all=223 }
    let window:Double
    private(set) var armed:Scope?
    private(set) var armedUntil:Double=0
    init(window:Double=4) { self.window=window }
    /// Returns true when this press confirms an already armed reset.
    mutating func press(_ scope:Scope,now:Double)->Bool {
        if armed == scope && now <= armedUntil { cancel(); return true }
        armed=scope;armedUntil=now+window
        return false
    }
    mutating func expire(now:Double) { if armed != nil && now > armedUntil { cancel() } }
    mutating func cancel() { armed=nil;armedUntil=0 }
    func isArmed(_ scope:Scope,now:Double)->Bool { armed == scope && now <= armedUntil }
}

// MARK: - Settings schema, persistence and salvage
// The stored fields still live in Player.swift. This is the single source of
// truth for their valid ranges, for tolerant reading (one bad field no longer
// discards every other preference) and for strict writing. Player.swift's
// `valid` / `save` / `saved` / `read` delegate here once fix-ux-frame applies
// the prepared patch.
enum SettingsSchema {
    static let quality=0...3
    static let resolutionCount=5
    static let photoSize=0...1
    static let photoSamples=[8,16,32,64]
    static let renderScale:ClosedRange<Float>=0.5...1
    static let hour:ClosedRange<Float>=0...24
    static let windAngle:ClosedRange<Float> = -180...180
    static let clouds:ClosedRange<Float>=0...1
    static let daylight:ClosedRange<Float>=0.025...2
    static let exposure:ClosedRange<Float>=0.16...2.4
    static let speed:ClosedRange<Float>=0.5...3
    static let sensitivity:ClosedRange<Float>=0.15...3
    static let fov:ClosedRange<Float>=35...82
    static let inertia:ClosedRange<Float>=0...1
    static let volume:ClosedRange<Float>=0...1
    static let amount:ClosedRange<Float>=0...2

    /// Lists every field that the strict writer would reject. Empty = valid.
    static func validate(_ options:GameOptions)->[String] {
        var bad:[String]=[]
        func check(_ name:String,_ range:ClosedRange<Float>,_ value:Float) {
            if !(value.isFinite && range.contains(value)) { bad.append(name) }
        }
        if !quality.contains(options.quality) { bad.append("quality") }
        if !(0..<resolutionCount).contains(options.resolution) { bad.append("resolution") }
        if !photoSize.contains(options.photoSize) { bad.append("photoSize") }
        if !photoSamples.contains(options.photoSamples) { bad.append("photoSamples") }
        check("renderScale",renderScale,options.renderScale)
        check("hour",hour,options.hour)
        check("windAngle",windAngle,options.windAngle)
        check("clouds",clouds,options.clouds)
        check("daylight",daylight,options.daylight)
        check("exposure",exposure,options.exposure)
        check("speed",speed,options.speed)
        check("sensitivity",sensitivity,options.sensitivity)
        check("fov",fov,options.fov)
        check("inertia",inertia,options.inertia)
        check("volume",volume,options.volume)
        check("rain",amount,options.rain)
        check("wind",amount,options.wind)
        check("swell",amount,options.swell)
        check("mist",amount,options.mist)
        check("lamplight",amount,options.lamplight)
        check("motion",amount,options.motion)
        check("lightningRate",amount,options.lightningRate)
        check("oceanVolume",amount,options.oceanVolume)
        check("rainVolume",amount,options.rainVolume)
        check("windVolume",amount,options.windVolume)
        check("roomVolume",amount,options.roomVolume)
        check("stepVolume",amount,options.stepVolume)
        check("thunderVolume",amount,options.thunderVolume)
        return bad
    }
}

struct SettingsLoad:Equatable {
    enum Status:Equatable {
        case missing
        case ok
        case repaired([String])
        case migrated(from:String,repaired:[String])
        case unreadable
    }
    var options:GameOptions
    var status:Status
    /// One-time message for the HUD, or nil when nothing needs reporting.
    var notice:String? {
        switch status {
        case .missing,.ok: return nil
        case .unreadable: return "已保存的设置无法读取，已使用启动默认值"
        case .repaired(let fields):
            return fields.isEmpty ? nil : "部分设置缺失或无效，已使用默认值补全（\(fields.count) 项）"
        case .migrated(_,let fields):
            return fields.isEmpty ? "已迁移旧版本设置" : "已迁移旧版本设置（\(fields.count) 项使用默认值）"
        }
    }
}

enum SettingsStore {
    /// Same key as before; existing v3 data keeps working.
    static let key="cape.options.v3"
    /// Older keys are only consulted when v3 is absent. No earlier key exists
    /// in the repository history, so these are best-effort migrations.
    static let legacyKeys=["cape.options.v2","cape.options"]

    static func load(_ store:UserDefaults = .standard)->SettingsLoad {
        if let data=store.data(forKey:key) {
            if let (options,repaired)=decode(data) {
                return SettingsLoad(options:options,status:repaired.isEmpty ? .ok : .repaired(repaired))
            }
            return SettingsLoad(options:GameOptions(),status:.unreadable)
        }
        for legacy in legacyKeys {
            guard let data=store.data(forKey:legacy),let (options,repaired)=decode(data) else { continue }
            if let encoded=try? JSONEncoder().encode(options) { store.set(encoded,forKey:key) }
            return SettingsLoad(options:options,status:.migrated(from:legacy,repaired:repaired))
        }
        return SettingsLoad(options:GameOptions(),status:.missing)
    }
    /// A saved choice (including a repaired one) wins over first-launch
    /// defaults. Missing or wholly unparseable data returns nil so the device
    /// adaptive default applies.
    static func saved(_ store:UserDefaults = .standard)->GameOptions? {
        let result=load(store)
        switch result.status {
        case .missing,.unreadable: return nil
        case .ok,.repaired,.migrated: return result.options
        }
    }
    static func read(_ store:UserDefaults = .standard)->GameOptions {
        saved(store) ?? GameOptions()
    }
    /// Strict writer: rejects the whole value when any field is invalid, so a
    /// bad preset can never overwrite a good stored one.
    @discardableResult
    static func save(_ options:GameOptions,to store:UserDefaults = .standard)->Bool {
        guard SettingsSchema.validate(options).isEmpty,let data=try? JSONEncoder().encode(options) else { return false }
        store.set(data,forKey:key)
        return true
    }

    // Tolerant reader: every known field is read independently. Missing or
    // wrong-typed fields fall back to the default; out-of-range numbers are
    // clamped to their valid range. Unknown keys are ignored. Returns nil only
    // when the data is not a JSON object at all.
    static func decode(_ data:Data)->(options:GameOptions,repaired:[String])? {
        guard let raw=RawSettings(data) else { return nil }
        let d=GameOptions()
        var issues:[String]=[]
        var o=d
        func amount(_ key:String,_ path:WritableKeyPath<GameOptions,Float>) {
            o[keyPath:path]=float(raw,key,SettingsSchema.amount,d[keyPath:path],&issues)
        }
        o.rain=float(raw,"rain",SettingsSchema.amount,d.rain,&issues)
        o.wind=float(raw,"wind",SettingsSchema.amount,d.wind,&issues)
        o.daylight=float(raw,"daylight",SettingsSchema.daylight,d.daylight,&issues)
        o.lamplight=float(raw,"lamplight",SettingsSchema.amount,d.lamplight,&issues)
        o.volume=float(raw,"volume",SettingsSchema.volume,d.volume,&issues)
        o.exposure=float(raw,"exposure",SettingsSchema.exposure,d.exposure,&issues)
        o.quality=integer(raw,"quality",SettingsSchema.quality,d.quality,&issues)
        o.lightning=boolean(raw,"lightning",d.lightning,&issues)
        o.muted=boolean(raw,"muted",d.muted,&issues)
        o.headBob=boolean(raw,"headBob",d.headBob,&issues)
        o.renderScale=float(raw,"renderScale",SettingsSchema.renderScale,d.renderScale,&issues)
        o.hour=float(raw,"hour",SettingsSchema.hour,d.hour,&issues)
        o.windAngle=float(raw,"windAngle",SettingsSchema.windAngle,d.windAngle,&issues)
        o.clouds=float(raw,"clouds",SettingsSchema.clouds,d.clouds,&issues)
        o.swell=float(raw,"swell",SettingsSchema.amount,d.swell,&issues)
        o.mist=float(raw,"mist",SettingsSchema.amount,d.mist,&issues)
        o.lightningRate=float(raw,"lightningRate",SettingsSchema.amount,d.lightningRate,&issues)
        amount("oceanVolume",\.oceanVolume)
        amount("rainVolume",\.rainVolume)
        amount("windVolume",\.windVolume)
        amount("roomVolume",\.roomVolume)
        amount("stepVolume",\.stepVolume)
        amount("thunderVolume",\.thunderVolume)
        o.speed=float(raw,"speed",SettingsSchema.speed,d.speed,&issues)
        o.sensitivity=float(raw,"sensitivity",SettingsSchema.sensitivity,d.sensitivity,&issues)
        o.fov=float(raw,"fov",SettingsSchema.fov,d.fov,&issues)
        o.motion=float(raw,"motion",SettingsSchema.amount,d.motion,&issues)
        o.inertia=float(raw,"inertia",SettingsSchema.inertia,d.inertia,&issues)
        o.resolution=integer(raw,"resolution",0...(SettingsSchema.resolutionCount-1),d.resolution,&issues)
        o.photoSize=integer(raw,"photoSize",SettingsSchema.photoSize,d.photoSize,&issues)
        o.photoSamples=choice(raw,"photoSamples",SettingsSchema.photoSamples,d.photoSamples,&issues)
        o.dynamicScale=boolean(raw,"dynamicScale",d.dynamicScale,&issues)
        o.fullScreen=boolean(raw,"fullScreen",d.fullScreen,&issues)
        return (o,issues)
    }

    private struct RawSettings {
        let values:[String:Any]
        init?(_ data:Data) {
            guard let object=try? JSONSerialization.jsonObject(with:data),
                  let dictionary=object as? [String:Any] else { return nil }
            values=dictionary
        }
        private func number(_ key:String)->Double? {
            guard let n=values[key] as? NSNumber else { return nil }
            // JSON booleans are NSNumber too; they are not numeric settings.
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
            let d=n.doubleValue
            guard d.isFinite else { return nil }
            return d
        }
        func float(_ key:String)->Float? {
            guard let d=number(key) else { return nil }
            let f=Float(d)
            return f.isFinite ? f : nil
        }
        func integer(_ key:String)->Int? {
            guard let d=number(key),d == d.rounded(),d >= -1_000_000,d <= 1_000_000 else { return nil }
            return Int(d)
        }
        func boolean(_ key:String)->Bool? {
            guard let n=values[key] as? NSNumber,CFGetTypeID(n) == CFBooleanGetTypeID() else { return nil }
            return n.boolValue
        }
    }
    private static func float(_ raw:RawSettings,_ key:String,_ range:ClosedRange<Float>,_ fallback:Float,_ issues:inout [String])->Float {
        guard let value=raw.float(key) else { issues.append(key); return fallback }
        guard range.contains(value) else {
            issues.append(key)
            return min(range.upperBound,max(range.lowerBound,value))
        }
        return value
    }
    private static func integer(_ raw:RawSettings,_ key:String,_ range:ClosedRange<Int>,_ fallback:Int,_ issues:inout [String])->Int {
        guard let value=raw.integer(key),range.contains(value) else { issues.append(key); return fallback }
        return value
    }
    private static func choice(_ raw:RawSettings,_ key:String,_ allowed:[Int],_ fallback:Int,_ issues:inout [String])->Int {
        guard let value=raw.integer(key),allowed.contains(value) else { issues.append(key); return fallback }
        return value
    }
    private static func boolean(_ raw:RawSettings,_ key:String,_ fallback:Bool,_ issues:inout [String])->Bool {
        guard let value=raw.boolean(key) else { issues.append(key); return fallback }
        return value
    }
}

// MARK: - Fullscreen preference state machine
// AppKit can send windowDidExitFullScreen while the user is actually closing
// or quitting a fullscreen window. That transient exit must not overwrite the
// saved preference with false. Launch.swift feeds window/application events
// here and only persists when `handle` returns true/false.
struct FullScreenPreference:Equatable {
    enum Event:Equatable {
        case willEnter,didEnter,willExit,didExit,failEnter,failExit
        case shouldClose,shouldTerminate,willTerminate
    }
    private(set) var target:Bool?
    private(set) var closing=false
    private(set) var terminating=false
    var isTransitioning:Bool { target != nil }
    /// Returns the preference to persist, or nil when the event carries no
    /// durable intent (will-events, close/terminate teardown, transient exits).
    mutating func handle(_ event:Event)->Bool? {
        switch event {
        case .willEnter:
            target=true;return nil
        case .didEnter:
            target=nil
            return (closing || terminating) ? nil : true
        case .willExit:
            target=false;return nil
        case .didExit:
            target=nil
            return (closing || terminating) ? nil : false
        case .failEnter:
            target=nil
            return (closing || terminating) ? nil : false
        case .failExit:
            target=nil
            return (closing || terminating) ? nil : true
        case .shouldClose:
            closing=true;return nil
        case .shouldTerminate:
            terminating=true
            if closing { return nil }
            // Quitting mid-transition records the direction the user chose.
            return target
        case .willTerminate:
            terminating=true;return nil
        }
    }
}

// MARK: - Window frame persistence
// Restores the last normal window frame when it is still on a connected
// display. Invalid, tiny or fully off-screen frames fall back to the launch
// default (centred near the main screen). Fullscreen frames are never saved.
enum WindowPreferences {
    static let key="cape.window.frame"
    static let minWidth:CGFloat=768
    static let minHeight:CGFloat=510
    private struct Stored:Codable {
        var x:Double,y:Double,width:Double,height:Double
        var zoomed:Bool
    }
    struct Restored:Equatable {
        enum Source:Equatable { case saved,clamped }
        var frame:CGRect
        var zoomed:Bool
        var source:Source
    }
    static func isPlausible(_ frame:CGRect)->Bool {
        guard frame.minX.isFinite,frame.minY.isFinite,frame.width.isFinite,frame.height.isFinite else { return false }
        return frame.width >= minWidth && frame.height >= minHeight && frame.width <= 20000 && frame.height <= 20000
    }
    static func read(_ store:UserDefaults = .standard)->(frame:CGRect,zoomed:Bool)? {
        guard let data=store.data(forKey:key),let stored=try? JSONDecoder().decode(Stored.self,from:data) else { return nil }
        let frame=CGRect(x:stored.x,y:stored.y,width:stored.width,height:stored.height)
        guard isPlausible(frame) else { return nil }
        return (frame,stored.zoomed)
    }
    static func save(_ frame:CGRect,zoomed:Bool = false,store:UserDefaults = .standard) {
        guard isPlausible(frame) else { return }
        let stored=Stored(x:Double(frame.minX),y:Double(frame.minY),
                          width:Double(frame.width),height:Double(frame.height),zoomed:zoomed)
        guard let data=try? JSONEncoder().encode(stored) else { return }
        store.set(data,forKey:key)
    }
    static func clear(_ store:UserDefaults = .standard) { store.removeObject(forKey:key) }
    /// Clamp a frame into a screen's visible area, keeping the top edge on
    /// screen when possible (window coordinates have their origin bottom-left).
    static func clamp(_ frame:CGRect,to visible:CGRect)->CGRect {
        let w=min(max(frame.width,minWidth),max(minWidth,visible.width))
        let h=min(max(frame.height,minHeight),max(minHeight,visible.height))
        let maxX=visible.maxX-w
        let x=maxX < visible.minX ? visible.minX : min(max(frame.minX,visible.minX),maxX)
        let top=min(max(frame.maxY,visible.minY+h),visible.maxY)
        let y=top-h
        return CGRect(x:x.rounded(),y:y.rounded(),width:w.rounded(),height:h.rounded())
    }
    /// Pick the screen the saved frame overlaps most. Returns nil when the
    /// frame is entirely off-screen or barely visible, so the caller falls
    /// back to its default placement.
    static func place(_ frame:CGRect,screens:[CGRect])->(frame:CGRect,source:Restored.Source)? {
        guard isPlausible(frame),!screens.isEmpty else { return nil }
        var best:(screen:CGRect,area:CGFloat)?
        for screen in screens {
            let intersection=frame.intersection(screen)
            let area=(intersection.isNull || intersection.isEmpty) ? 0 : intersection.width*intersection.height
            if best == nil || area > best!.area { best=(screen,area) }
        }
        guard let best,best.area > 0 else { return nil }
        let intersection=frame.intersection(best.screen)
        guard !intersection.isNull,!intersection.isEmpty else { return nil }
        let neededWidth=min(frame.width,240)
        let neededHeight=min(frame.height,160)
        guard intersection.width >= neededWidth-0.5,intersection.height >= neededHeight-0.5 else { return nil }
        let clamped=clamp(frame,to:best.screen)
        return (clamped,clamped == frame ? .saved : .clamped)
    }
    static func restore(screens:[CGRect],store:UserDefaults = .standard)->Restored? {
        guard let stored=read(store),let placed=place(stored.frame,screens:screens) else { return nil }
        return Restored(frame:placed.frame,zoomed:stored.zoomed,source:placed.source)
    }
}

// MARK: - Failure copy and on-disk diagnostics
// One classification/copy source for startup failures (Launch.swift), runtime
// render interruptions and photo-save failures (Game.swift, prepared patch).
// Raw technical detail is preserved verbatim and written to a log file; the
// Chinese summary tells the user what to do next.
// Errors whose failure category is known precisely (Renderer's RenderFailure)
// conform next to their definition; Adjustments.swift stays free of Renderer /
// Metal so the many tools that compile it without Renderer keep building.
// `FailureLog.report` prefers this authoritative category over detail keywords
// (a fatal MTLCommandBufferError would otherwise be misread as an allocation
// failure).
protocol RenderCauseProviding {
    var failureCause:FailureCopy.Cause {get}
}
struct FailureCopy:Equatable {
    enum Kind:Equatable { case startup,render,timeout,photo }
    enum Cause:Equatable { case memory,storage,shader,resources,render,unknown }
    let kind:Kind
    let cause:Cause
    let title:String
    let summary:String
    let hint:String
    let detail:String
    let logPath:String?

    init(kind:Kind,cause:Cause,detail:String,logPath:String? = nil) {
        self.kind=kind;self.cause=cause
        self.detail=detail.isEmpty ? "未知错误" : detail
        self.logPath=logPath
        let copy=Self.copy(for:kind,cause:cause)
        title=copy.title;summary=copy.summary;hint=copy.hint
    }
    init(kind:Kind,detail:String,logPath:String? = nil) {
        self.init(kind:kind,cause:Self.cause(for:kind,detail:detail),detail:detail,logPath:logPath)
    }
    init(kind:Kind,error:Error,logPath:String? = nil) {
        self.init(kind:kind,detail:String(describing:error),logPath:logPath)
    }
    /// Non-fatal startup watchdog message: loading is slow, not failed.
    init(timeoutAfter seconds:Int) {
        kind = .timeout;cause = .unknown
        title="仍在准备场景"
        summary="场景、光影与风雨的准备时间已超过 \(seconds) 秒，可能仍在编译着色器或分配显存。"
        hint="可以继续等待，或退出后重新启动应用。"
        detail="";logPath=nil
    }
    /// Text for the current single-string HUD error field. Structured fields
    /// above let the error page lay this out without clipping.
    var hudText:String {
        var parts=[summary]
        if !hint.isEmpty { parts.append(hint) }
        if !detail.isEmpty { parts.append("技术详情："+detail) }
        if let logPath { parts.append("日志："+logPath) }
        return parts.joined(separator:"\n\n")
    }
    var alertText:String {
        var parts=[summary]
        if !hint.isEmpty { parts.append(hint) }
        if !detail.isEmpty { parts.append("技术详情："+detail) }
        if let logPath { parts.append("日志："+logPath) }
        return parts.joined(separator:"\n\n")
    }
    static func cause(for kind:Kind,detail:String)->Cause {
        let text=detail.lowercased()
        func has(_ words:[String])->Bool { words.contains(where:{text.contains($0)}) }
        if has(["out of memory","insufficient memory","memory","allocation","allocate","mtlcommandbuffer","command buffer","cannot allocate"]) { return .memory }
        if has(["permission","not permitted","operation not permitted","read-only","read only","no space","disk full","denied","eacces","enospc","couldn’t be saved","couldn't be saved","could not be saved"]) { return .storage }
        if has(["shader","metallib","compile","pipeline","library","function"]) { return .shader }
        if has(["unsupported","not supported","metal rt","raytracing"]) { return .render }
        if kind == .photo { return .unknown }
        if has(["resource","scene","manifest","layout","byte","data","cloud","sea","vegetation","vertex","mesh","route","particle","rain","foliage","png","image","texture","missing","invalid","unexpected","bounds"]) { return .resources }
        return .unknown
    }
    static func copy(for kind:Kind,cause:Cause)->(title:String,summary:String,hint:String) {
        switch (kind,cause) {
        case (.startup,.resources):
            return ("无法启动","场景或资源文件无法读取。","应用安装包可能不完整或已损坏；请重新构建或重新安装应用。")
        case (.startup,.shader):
            return ("无法启动","着色器编译或 Metal 管线创建失败。","请确认系统与显卡驱动正常，然后重新启动应用。")
        case (.startup,.memory):
            return ("无法启动","内存或显存不足，无法完成场景初始化。","关闭其他占用显存的程序后重试。")
        case (.startup,_):
            return ("无法启动","初始化场景或渲染器时出错。","可以重新启动应用后再试；若仍失败，请附上日志反馈。")
        case (.render,.memory):
            return ("渲染中断","内存或显存不足，画面已停止更新。","请降低画质、显示分辨率或 MetalFX 档位，然后重新启动应用。")
        case (.render,_):
            return ("渲染中断","渲染过程出错，画面已停止更新。","可以重新启动应用后再试；若仍失败，请附上日志反馈。")
        case (.photo,.memory):
            return ("照片未能保存","内存或显存不足，照片未能渲染。","请在摄影页改用 4K 或减少累积采样后重试。")
        case (.photo,.storage):
            return ("照片未能保存","无法写入「图片 / 岬雨」。","请检查该目录是否可写，以及磁盘剩余空间。")
        case (.photo,.render):
            return ("照片未能保存","渲染照片时出错。","请尝试 4K 尺寸或减少累积采样后重试。")
        case (.photo,_):
            return ("照片未能保存","照片未能保存。","请重试；若仍失败，请附上日志反馈。")
        case (.timeout,_):
            return ("仍在准备场景","场景与光影准备时间较长。","可以继续等待，或退出后重新启动应用。")
        }
    }
}

enum FailureLog {
    static let directoryName="岬雨"
    static func directory()->URL? {
        let fm=FileManager.default
        guard let library=try? fm.url(for:.libraryDirectory,in:.userDomainMask,appropriateFor:nil,create:true) else { return nil }
        return library.appendingPathComponent("Logs",isDirectory:true).appendingPathComponent(directoryName,isDirectory:true)
    }
    static func logURL()->URL? {
        directory()?.appendingPathComponent("failure.log")
    }
    /// Writes the last failure to ~/Library/Logs/岬雨/failure.log. Never throws:
    /// diagnostics must not turn a recoverable error into a crash.
    @discardableResult
    static func write(kind:FailureCopy.Kind,error:Error? = nil,detail:String? = nil,stage:String? = nil,
                      build:String="",now:Date=Date())->URL? {
        let fm=FileManager.default
        guard let dir=directory() else { return nil }
        do {
            try fm.createDirectory(at:dir,withIntermediateDirectories:true)
            let url=dir.appendingPathComponent("failure.log")
            var lines=["time: \(ISO8601DateFormatter().string(from:now))","kind: \(kind)"]
            if let stage,!stage.isEmpty { lines.append("stage: \(stage)") }
            if !build.isEmpty { lines.append("build: \(build)") }
            lines.append("os: \(ProcessInfo.processInfo.operatingSystemVersionString)")
            if let error {
                lines.append("error: \(String(describing:error))")
                let ns=error as NSError
                lines.append("domain: \(ns.domain) code: \(ns.code)")
                lines.append("localized: \(ns.localizedDescription)")
            }
            if let detail,!detail.isEmpty { lines.append("detail: \(detail)") }
            try (lines.joined(separator:"\n")+"\n").write(to:url,atomically:true,encoding:.utf8)
            return url
        } catch { return nil }
    }
    /// Classifies, writes the log and returns the copy with its log path.
    static func report(kind:FailureCopy.Kind,error:Error? = nil,detail:String? = nil,stage:String? = nil,
                       build:String="")->FailureCopy {
        let url=write(kind:kind,error:error,detail:detail,stage:stage,build:build)
        let text=detail ?? error.map{String(describing:$0)} ?? ""
        if let error, let failure=error as? any RenderCauseProviding {
            return FailureCopy(kind:kind,cause:failure.failureCause,detail:text,logPath:url?.path)
        }
        return FailureCopy(kind:kind,detail:text,logPath:url?.path)
    }
}

// MARK: - Photo budget, progress text and preflight warning
// Pure helpers for the photo flow (cancel/ETA/preflight live in Game.swift).
// Peak figures follow the review estimates: 8K targets + readback + PNG
// encoding ~3.5–4 GB, 4K ~1–2 GB including the indoor light cache.
enum PhotoBudget {
    static func pixels(longEdge:Int)->Int {
        let width=max(0,longEdge),height=width*9/16
        return width*height
    }
    static func estimatedPeakBytes(longEdge:Int)->UInt64 {
        longEdge >= 7680 ? 3_700_000_000 : 1_100_000_000
    }
    /// Non-nil when the chosen export may exhaust memory or take a long time.
    /// 4K never warns; 8K warns below 24 GB unified memory, and 8K×64 warns
    /// about duration on any machine.
    static func warning(longEdge:Int,samples:Int,physicalMemory:UInt64)->String? {
        guard longEdge >= 7680 else { return nil }
        if physicalMemory < (24 << 30) {
            let gb=max(1,Int(physicalMemory >> 30))
            return "8K 照片峰值约需 3.5–4 GB 显存/内存，当前设备 \(gb) GB；建议改用 4K 或减少累积采样。仍可继续，按 Esc 或 P 取消。"
        }
        if samples >= 64 {
            return "8K × 64 次采样耗时较长，拍摄期间视角固定，按 Esc 或 P 取消。"
        }
        return nil
    }
    /// Live progress line: "正在渲染 8K 照片 3 / 16 · 预计还需 12 秒 · 按 Esc 取消".
    static func progressText(label:String,step:Int,total:Int,elapsed:Double)->String {
        var text="正在渲染 \(label) 照片 \(step) / \(total)"
        if step > 0,total > step,elapsed.isFinite,elapsed > 0 {
            let remaining=elapsed/Double(step)*Double(total-step)
            if remaining >= 1 { text+=String(format:" · 预计还需 %.0f 秒",remaining) }
        }
        return text+" · 按 Esc 取消（或按 P）"
    }
}

// MARK: - Canonical user-facing copy
// Shared wording for Interface.swift/README patches so H, Space, V, P and
// reset buttons say the same thing everywhere. Kept here (not in the locked
// Interface.swift) so the copy can be reviewed and asserted in one place.
enum UXCopy {
    static let hideInterface="隐藏界面"
    static let showInterface="显示界面"
    static let hideInterfaceHelp="隐藏或恢复全部界面（标题、提示、帧率与按钮）"
    static let pauseWorld="暂停风雨与海浪"
    static let resumeWorld="恢复风雨与海浪"
    static let pauseWorldHelp="冻结风雨与海浪画面与声场起伏（环境底噪继续，非静音）"
    static let spaceHelp="冻结/恢复风雨与海浪（画面与声场起伏同步停止；环境底噪继续）；打开菜单"
    static let pausedToast="已暂停风雨与海浪（画面与声场起伏冻结，环境底噪继续）"
    static let resumedToast="风雨与海浪已恢复"
    static let resetAll="重置所有设置"
    static let resetAllConfirm="再点一次确认重置"
    static let resetAllArmed="再点一次「重置所有设置」以确认（4 秒内有效）"
    static let resetAllDone="已恢复默认设置"
    static let resetDusk="恢复黄昏"
    static let resetDuskDone="已恢复黄昏默认天气"
    static let resetMix="重置混音"
    static let resetMixDone="已恢复默认混音"
    static let fullscreenEnter="进入全屏"
    static let fullscreenExit="退出全屏"
    static let showFPS="显示帧率"
    static let hideFPS="隐藏帧率"
    static let photoBanner="拍摄当前取景"
    static let photoCover="封面竖屏壁纸（固定机位）"
    static let photoNote="P 始终以摄影档、16:9 输出当前取景；V 使用固定封面机位输出 9:16 竖屏。"
    static let menuShortcuts="⌘L 地点 · ⌘, 天气 · ⌘1 画质 · ⌘2 漫游 · ⌘3 声音 · ⌘4 摄影 · ⌘/ 操作 · ⌘0 返回"
    static let loadingLong="仍在准备场景…\n已超过 120 秒，可继续等待，或按 ⌘Q 退出后重新启动。"
    static let startFailureAlert="可在错误页查看详情，或把日志发给开发者。"
    static let photoSaved="已保存到「图片 / 岬雨」"
    static let photoCancelled="已取消拍摄"
    static let photoBusy="正在渲染照片，按 Esc 取消（或按 P）"
    static let seatNoneHint="走近沙发或座椅，再按 Z 坐下"
    static let seatTourHint="自动漫步中：先按 T 结束漫步，再按 Z 坐下"
    static let menuPauseNote="打开菜单时暂停移动、入座与自动漫步；风雨与声音继续"
    static let photoMemoryPrefix="8K 照片约需 3.5–4 GB 显存/内存"
}
