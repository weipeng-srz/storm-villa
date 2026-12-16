// From storm-villa (check.sh compiles this with the navigation actors plus
// Adjustments, Rain, Renderer, StillView, Visibility and Upscaler):
//   swiftc -target arm64-apple-macos14.0 -swift-version 5 -O \
//     mac/Sources/{World,AssetCatalog,AssetValidation,Forest,ForestPanels,ForestStill,Rest,Navigation,Player}.swift \
//     mac/Sources/{Adjustments,Rain,Renderer,StillView,Visibility,Upscaler}.swift \
//     mac/Tools/options-check.swift -o .mac-build/options-check
//   .mac-build/options-check "mac/Build/岬雨.app/Contents/Resources"
// The resource directory only needs route.json. Settings persistence is tested
// against an isolated in-memory UserDefaults, so neither success nor failure
// writes under ~/Library/Preferences (the old defer-based cleanup could not
// prevent cfprefsd from flushing an empty studio.caperain.tests.*.plist when
// the process exited early).
import Foundation
import CoreGraphics
import simd

private final class TestDefaults: UserDefaults {
    private var storage: [String: Any] = [:]
    var isEmpty: Bool { storage.isEmpty }

    override func data(forKey defaultName: String) -> Data? { storage[defaultName] as? Data }
    override func object(forKey defaultName: String) -> Any? { storage[defaultName] }
    override func set(_ value: Any?, forKey defaultName: String) {
        if let value { storage[defaultName] = value } else { storage.removeValue(forKey: defaultName) }
    }
    override func removeObject(forKey defaultName: String) { storage.removeValue(forKey: defaultName) }
    override func removePersistentDomain(forName domainName: String) { storage.removeAll() }
    override func persistentDomain(forName domainName: String) -> [String: Any]? { storage }
    override func synchronize() -> Bool { true }
    func clear() { storage.removeAll() }
}

@main enum VerifyOptions {
    private struct UsageError: Error, CustomStringConvertible { let description: String }
    private static let defaultResources = "mac/Build/岬雨.app/Contents/Resources"
    private static let expectedSliders = 23
    private static let usage = """
    usage: options-check [<resources>]
      <resources>  a built app's Contents/Resources directory containing route.json
                   (check.sh passes CAPE_RESOURCES); defaults to $CAPE_RESOURCES, then
                   \(defaultResources)
      -h, --help   show this help
    """

    private static func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        guard condition() else { throw Failure(message) }
    }

    private static func parseArguments(_ arguments: [String]) throws -> URL? {
        var path: String?
        var index = 1
        while index < arguments.count {
            let argument = arguments[index]
            switch argument {
            case "-h", "--help":
                print(usage)
                return nil
            default:
                if argument.hasPrefix("-") {
                    throw UsageError(description: "Unknown option \(argument)")
                }
                guard path == nil else { throw UsageError(description: "Unexpected extra argument \(argument)") }
                path = argument
            }
            index += 1
        }
        let environment = ProcessInfo.processInfo.environment["CAPE_RESOURCES"].flatMap { $0.isEmpty ? nil : $0 }
        let root = URL(fileURLWithPath: path ?? environment ?? defaultResources)
        let route = root.appendingPathComponent("route.json")
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: route.path, isDirectory: &directory), !directory.boolValue else {
            throw Failure("Missing route.json under \(root.path). Pass the built app's Contents/Resources directory (check.sh sets CAPE_RESOURCES) after running mac/build.sh.")
        }
        return root
    }

    private static func main() {
        do {
            guard let root = try parseArguments(CommandLine.arguments) else { return }
            try run(root)
        } catch let error as UsageError {
            FileHandle.standardError.write(Data("options-check: \(error.description)\n\(usage)\n".utf8))
            exit(2)
        } catch {
            FileHandle.standardError.write(Data("Options check failed: \(error)\n".utf8))
            exit(1)
        }
    }

    private static func run(_ root: URL) throws {
        print("Resources:", root.path)
        try checkSliders()
        try checkSavedOptions()
        try checkSettingsStore()
        try checkQualityAndRenderMode()
        try checkAdaptiveDefaults()
        try checkPlayer(root)
        print("\(Adjustment.allCases.count) slider settings + saved option fields + tolerant/strict persistence + quality/render-scale decoupling + adaptive defaults OK")
    }

    // MARK: - 23 sliders

    private static func checkSliders() throws {
        try require(Adjustment.allCases.count == expectedSliders,
                    "Expected \(expectedSliders) slider adjustments, found \(Adjustment.allCases.count); update the check and docs")
        var config = GameOptions()
        for item in Adjustment.allCases {
            let (name, path, range) = item.control
            for point: Float in [0, 0.5, 1] {
                item.apply(point, to: &config)
                let shown = item.read(config)
                try require(abs(Float(shown.0) - point) < 0.001 && !shown.1.isEmpty,
                            "Slider \(name) readback failed at \(point)")
                let expected = range.lowerBound + min(1, max(0, point)) * (range.upperBound - range.lowerBound)
                try require(abs(config[keyPath: path] - expected) <= 0.001,
                            "Slider \(name) stored \(config[keyPath: path]) at \(point), expected \(expected)")
            }
            for out: Float in [-5, 5] {
                item.apply(out, to: &config)
                let bound = out < 0 ? range.lowerBound : range.upperBound
                try require(abs(config[keyPath: path] - bound) <= 0.001,
                            "Slider \(name) did not clamp at \(out): \(config[keyPath: path]) vs \(bound)")
            }
        }
        // Coupled and formatted endpoints from Adjustments.swift.
        var labels = GameOptions()
        Adjustment.hour.apply(1, to: &labels)
        try require(Adjustment.hour.read(labels).1 == "24:00", "Hour endpoint should read 24:00, got \(Adjustment.hour.read(labels).1)")
        Adjustment.hour.apply(0, to: &labels)
        try require(Adjustment.hour.read(labels).1 == "00:00", "Hour origin should read 00:00")
        var coupled = GameOptions()
        Adjustment.lightningRate.apply(0, to: &coupled)
        try require(!coupled.lightning && Adjustment.lightningRate.read(coupled).1 == "关闭",
                    "Zero lightning rate must switch lightning off and read 关闭")
        Adjustment.lightningRate.apply(0.5, to: &coupled)
        try require(coupled.lightning, "Positive lightning rate must switch lightning on")
        Adjustment.motion.apply(0, to: &coupled)
        try require(!coupled.headBob, "Zero motion must switch head bob off")
        Adjustment.motion.apply(0.5, to: &coupled)
        try require(coupled.headBob, "Positive motion must switch head bob on")
        var unmute = GameOptions()
        unmute.muted = true
        Adjustment.master.apply(0.5, to: &unmute)
        try require(!unmute.muted, "Master volume slider must unmute")
    }

    // MARK: - GameOptions save / read / invalid fallback

    private static func checkSavedOptions() throws {
        let store = TestDefaults()
        defer { store.clear() }
        try require(GameOptions.saved(store) == nil && GameOptions.read(store) == GameOptions(),
                    "An empty store must report no saved options")

        func roundTrip(_ label: String, _ mutate: (inout GameOptions) -> Void) throws {
            var candidate = GameOptions()
            mutate(&candidate)
            candidate.save(store)
            guard let saved = GameOptions.saved(store), saved == candidate, GameOptions.read(store) == candidate else {
                throw Failure("Saved option \(label) did not round-trip")
            }
        }
        for quality in 0...3 { try roundTrip("quality=\(quality)") { $0.quality = quality } }
        for resolution in 0..<GameOptions.resolutionNames.count {
            try roundTrip("resolution=\(resolution)") { $0.resolution = resolution }
        }
        for photoSize in 0...1 { try roundTrip("photoSize=\(photoSize)") { $0.photoSize = photoSize } }
        for samples in [8, 16, 32, 64] { try roundTrip("photoSamples=\(samples)") { $0.photoSamples = samples } }
        for scale: Float in [0.5, 2.0 / 3.0, 0.75, 1] {
            try roundTrip("renderScale=\(scale)") { $0.renderScale = scale }
        }
        for flag in [false, true] {
            try roundTrip("dynamicScale=\(flag)") { $0.dynamicScale = flag }
            try roundTrip("fullScreen=\(flag)") { $0.fullScreen = flag }
            try roundTrip("headBob=\(flag)") { $0.headBob = flag }
            try roundTrip("lightning=\(flag)") { $0.lightning = flag }
            try roundTrip("muted=\(flag)") { $0.muted = flag }
        }
        // Derived labels used by the HUD/menu.
        var derived = GameOptions()
        derived.dynamicScale = true
        try require(derived.resolutionName == "自动 MetalFX", "dynamicScale should read 自动 MetalFX")
        derived.dynamicScale = false
        derived.renderScale = 1
        try require(derived.resolutionName == "原生分辨率", "native renderScale should read 原生分辨率")
        derived.renderScale = 0.75
        try require(derived.resolutionName == "MetalFX 优质", "0.75 should read MetalFX 优质")
        derived.renderScale = 2.0 / 3.0
        try require(derived.resolutionName == "MetalFX 均衡", "2/3 should read MetalFX 均衡")
        derived.photoSize = 0
        try require(derived.photoLabel == "4K" && derived.longEdge == 3840, "photoSize 0 should be 4K/3840")
        derived.photoSize = 1
        try require(derived.photoLabel == "8K" && derived.longEdge == 7680, "photoSize 1 should be 8K/7680")

        // Strict writer: any invalid field rejects the whole preset and keeps
        // the previously stored valid value.
        var baseline = GameOptions()
        baseline.quality = 2
        baseline.resolution = 1
        baseline.photoSize = 0
        baseline.photoSamples = 32
        baseline.renderScale = 0.8
        baseline.dynamicScale = false
        baseline.fullScreen = true
        baseline.hour = 12
        baseline.rain = 0.6
        baseline.save(store)
        try require(GameOptions.saved(store) == baseline && GameOptions.read(store) == baseline,
                    "Baseline options were not saved")
        let invalid: [(String, (inout GameOptions) -> Void)] = [
            ("quality=-1", { $0.quality = -1 }), ("quality=4", { $0.quality = 4 }),
            ("resolution=-1", { $0.resolution = -1 }), ("resolution=5", { $0.resolution = 5 }),
            ("photoSize=-1", { $0.photoSize = -1 }), ("photoSize=2", { $0.photoSize = 2 }),
            ("photoSamples=0", { $0.photoSamples = 0 }), ("photoSamples=12", { $0.photoSamples = 12 }),
            ("renderScale=0.49", { $0.renderScale = 0.49 }), ("renderScale=1.01", { $0.renderScale = 1.01 }),
            ("renderScale=nan", { $0.renderScale = .nan }), ("hour=-0.1", { $0.hour = -0.1 }),
            ("hour=24.1", { $0.hour = 24.1 }), ("windAngle=-181", { $0.windAngle = -181 }),
            ("windAngle=181", { $0.windAngle = 181 }), ("clouds=-0.1", { $0.clouds = -0.1 }),
            ("clouds=1.1", { $0.clouds = 1.1 }), ("daylight=0", { $0.daylight = 0 }),
            ("daylight=2.1", { $0.daylight = 2.1 }), ("exposure=0.1", { $0.exposure = 0.1 }),
            ("exposure=2.5", { $0.exposure = 2.5 }), ("speed=0.4", { $0.speed = 0.4 }),
            ("speed=3.1", { $0.speed = 3.1 }), ("sensitivity=0.1", { $0.sensitivity = 0.1 }),
            ("sensitivity=3.1", { $0.sensitivity = 3.1 }), ("fov=34", { $0.fov = 34 }),
            ("fov=83", { $0.fov = 83 }), ("inertia=-0.1", { $0.inertia = -0.1 }),
            ("inertia=1.1", { $0.inertia = 1.1 }), ("volume=-0.1", { $0.volume = -0.1 }),
            ("volume=1.1", { $0.volume = 1.1 }),
            ("rain=-0.1", { $0.rain = -0.1 }), ("rain=2.1", { $0.rain = 2.1 }),
            ("wind=-0.1", { $0.wind = -0.1 }), ("wind=2.1", { $0.wind = 2.1 }),
            ("swell=-0.1", { $0.swell = -0.1 }), ("swell=2.1", { $0.swell = 2.1 }),
            ("mist=-0.1", { $0.mist = -0.1 }), ("mist=2.1", { $0.mist = 2.1 }),
            ("lamplight=-0.1", { $0.lamplight = -0.1 }), ("lamplight=2.1", { $0.lamplight = 2.1 }),
            ("motion=-0.1", { $0.motion = -0.1 }), ("motion=2.1", { $0.motion = 2.1 }),
            ("lightningRate=-0.1", { $0.lightningRate = -0.1 }), ("lightningRate=2.1", { $0.lightningRate = 2.1 }),
            ("oceanVolume=-0.1", { $0.oceanVolume = -0.1 }), ("oceanVolume=2.1", { $0.oceanVolume = 2.1 }),
            ("rainVolume=-0.1", { $0.rainVolume = -0.1 }), ("rainVolume=2.1", { $0.rainVolume = 2.1 }),
            ("windVolume=-0.1", { $0.windVolume = -0.1 }), ("windVolume=2.1", { $0.windVolume = 2.1 }),
            ("roomVolume=-0.1", { $0.roomVolume = -0.1 }), ("roomVolume=2.1", { $0.roomVolume = 2.1 }),
            ("stepVolume=-0.1", { $0.stepVolume = -0.1 }), ("stepVolume=2.1", { $0.stepVolume = 2.1 }),
            ("thunderVolume=-0.1", { $0.thunderVolume = -0.1 }), ("thunderVolume=2.1", { $0.thunderVolume = 2.1 })
        ]
        for (name, mutate) in invalid {
            var bad = baseline
            mutate(&bad)
            bad.save(store)
            try require(GameOptions.saved(store) == baseline && GameOptions.read(store) == baseline,
                        "Invalid save \(name) overwrote the stored options")
        }
        let empty = TestDefaults()
        defer { empty.clear() }
        var bad = GameOptions()
        bad.quality = 9
        bad.save(empty)
        try require(GameOptions.saved(empty) == nil && GameOptions.read(empty) == GameOptions(),
                    "Invalid save into an empty store must not create a preference")
        try require(empty.isEmpty, "Invalid save wrote to the empty test store")
        store.removePersistentDomain(forName: "studio.caperain.tests.options")
        try require(store.isEmpty, "In-memory test defaults cleanup failed")
    }

    // MARK: - SettingsStore: tolerant read, strict write, legacy migration

    private static func checkSettingsStore() throws {
        let store = TestDefaults()
        defer { store.clear() }
        let defaults = GameOptions()

        let missing = SettingsStore.load(store)
        try require(missing.status == .missing && missing.options == defaults && missing.notice == nil,
                    "Empty store should be .missing with defaults")
        try require(SettingsStore.saved(store) == nil && SettingsStore.read(store) == defaults,
                    "Empty store should have no saved choice")

        var good = GameOptions()
        good.quality = 1
        good.resolution = 3
        good.photoSamples = 64
        good.renderScale = 2.0 / 3.0
        good.dynamicScale = false
        good.fullScreen = true
        good.hour = 6.25
        good.rain = 1.25
        try require(SettingsSchema.validate(good).isEmpty, "Valid preset reported schema errors")
        try require(SettingsStore.save(good, to: store), "Strict save rejected a valid preset")
        let loaded = SettingsStore.load(store)
        try require(loaded.status == .ok && loaded.options == good && loaded.notice == nil,
                    "Stored preset did not load as .ok")
        try require(SettingsStore.saved(store) == good && SettingsStore.read(store) == good,
                    "SettingsStore.saved/read did not return the stored preset")

        var invalid = good
        invalid.quality = 9
        invalid.renderScale = 2
        invalid.photoSamples = 12
        try require(Set(SettingsSchema.validate(invalid)).isSuperset(of: ["quality", "renderScale", "photoSamples"]),
                    "SettingsSchema.validate missed invalid fields")
        try require(!SettingsStore.save(invalid, to: store), "Strict save accepted an invalid preset")
        try require(SettingsStore.saved(store) == good && SettingsStore.read(store) == good,
                    "Failed strict save changed the stored preset")

        // Tolerant decode: clamp in-range floats, fall back on wrong types /
        // missing fields / bad integer choices, ignore unknown keys.
        let mixed: [String: Any] = [
            "rain": 5.0, "quality": 9, "wind": "bad", "hour": 25.0,
            "photoSamples": 12, "renderScale": 0.2, "lightning": 1, "unknown": 1
        ]
        let data = try JSONSerialization.data(withJSONObject: mixed)
        guard let (decoded, issues) = SettingsStore.decode(data) else {
            throw Failure("Tolerant decode rejected a JSON object")
        }
        try require(decoded.rain == 2 && decoded.quality == defaults.quality && decoded.wind == defaults.wind,
                    "Tolerant decode did not clamp/fall back as expected")
        try require(decoded.hour == 24 && decoded.photoSamples == defaults.photoSamples,
                    "Tolerant decode hour/photoSamples unexpected: \(decoded.hour), \(decoded.photoSamples)")
        try require(decoded.renderScale == 0.5 && decoded.lightning == defaults.lightning,
                    "Tolerant decode renderScale/lightning unexpected")
        for field in ["rain", "quality", "wind", "hour", "photoSamples", "renderScale", "lightning"] {
            try require(issues.contains(field), "Tolerant decode did not report issue \(field): \(issues)")
        }
        try require(!issues.contains("unknown"), "Tolerant decode should ignore unknown keys")
        try require(SettingsStore.decode(Data("[]".utf8)) == nil && SettingsStore.decode(Data("not json".utf8)) == nil,
                    "Unreadable data must decode to nil")

        // Repaired partial data: one bad/missing field no longer discards the
        // others; the repaired choice still wins over first-launch defaults.
        let partial = TestDefaults()
        defer { partial.clear() }
        partial.set(Data(#"{"rain":0.5}"#.utf8), forKey: SettingsStore.key)
        let repaired = SettingsStore.load(partial)
        if case .repaired(let fields) = repaired.status {
            try require(fields.contains("wind") && fields.contains("quality"), "Repaired status missed fields")
            try require(repaired.notice != nil, "Repaired settings should produce a notice")
        } else {
            throw Failure("Partial settings should load as .repaired, got \(repaired.status)")
        }
        try require(repaired.options.rain == 0.5 && repaired.options.wind == defaults.wind,
                    "Repaired settings did not keep rain and default the rest")
        try require(SettingsStore.saved(partial) == repaired.options, "Repaired settings should count as saved")

        // Wholly unreadable v3: first-launch defaults, saved is nil, notice set.
        let corrupt = TestDefaults()
        defer { corrupt.clear() }
        corrupt.set(Data("not json".utf8), forKey: SettingsStore.key)
        let unreadable = SettingsStore.load(corrupt)
        try require(unreadable.status == .unreadable && unreadable.options == defaults && unreadable.notice != nil,
                    "Unreadable v3 should fall back to defaults with a notice")
        try require(SettingsStore.saved(corrupt) == nil && SettingsStore.read(corrupt) == defaults,
                    "Unreadable v3 should not count as a saved choice")

        // Legacy keys only fill v3 when v3 is absent.
        let legacy = TestDefaults()
        defer { legacy.clear() }
        var migrated = GameOptions()
        migrated.rain = 0.5
        legacy.set(try JSONEncoder().encode(migrated), forKey: "cape.options.v2")
        let migration = SettingsStore.load(legacy)
        try require(migration.status == .migrated(from: "cape.options.v2", repaired: []),
                    "Legacy v2 should migrate, got \(migration.status)")
        try require(migration.options.rain == 0.5 && migration.notice != nil,
                    "Legacy migration did not preserve rain or produce a notice")
        try require(SettingsStore.saved(legacy) == migrated, "Migrated choice should count as saved")
        try require(legacy.data(forKey: SettingsStore.key) != nil, "Migration did not write v3")
        good.rain = 0.3
        try require(SettingsStore.save(good, to: legacy), "Could not save v3 beside legacy data")
        legacy.set(try JSONEncoder().encode(migrated), forKey: "cape.options.v2")
        let precedence = SettingsStore.load(legacy)
        try require(precedence.status == .ok && precedence.options.rain == 0.3,
                    "v3 must take precedence over the legacy key")
        store.removePersistentDomain(forName: "studio.caperain.tests.options")
        try require(store.isEmpty, "SettingsStore cleanup failed")
        legacy.removePersistentDomain(forName: "studio.caperain.tests.options")
        try require(legacy.isEmpty, "Legacy test defaults cleanup failed")
    }

    // MARK: - Quality / resolution / render-scale are independent

    private static func checkQualityAndRenderMode() throws {
        var options = GameOptions()
        options.quality = 2
        options.resolution = 1
        options.renderScale = 0.75
        options.dynamicScale = false
        try require(options.selectQuality(0) && options.quality == 0, "selectQuality did not change quality")
        try require(options.renderScale == 0.75 && !options.dynamicScale && options.resolution == 1,
                    "selectQuality must not change render scale, dynamic scaling or resolution")
        try require(!options.selectQuality(0), "selectQuality reported a change for the same value")
        try require(options.selectResolution(4) && options.resolution == 4, "selectResolution failed")
        try require(!options.selectResolution(5) && options.resolution == 4, "selectResolution accepted an invalid preset")
        try require(options.quality == 0 && options.renderScale == 0.75, "selectResolution changed quality/scale")

        try require(RenderMode.native.scale == 1 && !RenderMode.native.requiresMetalFX && !RenderMode.native.usesDynamicScale,
                    "Native render mode constants changed")
        try require(RenderMode.quality.scale == 0.75 && RenderMode.quality.requiresMetalFX, "MetalFX quality constants changed")
        try require(RenderMode.balanced.scale == 2.0 / 3.0 && RenderMode.balanced.requiresMetalFX, "MetalFX balanced constants changed")
        try require(RenderMode.auto.usesDynamicScale && RenderMode.auto.scale == 1 && RenderMode.auto.requiresMetalFX,
                    "Auto render mode constants changed")

        for mode in RenderMode.allCases {
            var preset = GameOptions()
            let changed = preset.selectRenderMode(mode, metalFX: true)
            try require(changed == (mode != .native), "selectRenderMode(\(mode)) reported change \(changed)")
            try require(preset.dynamicScale == mode.usesDynamicScale && abs(preset.renderScale - mode.scale) < 0.0001,
                        "selectRenderMode(\(mode)) did not apply both fields atomically")
            try require(preset.renderMode == mode, "renderMode readback \(preset.renderMode) != \(mode)")
            try require(!preset.selectRenderMode(mode, metalFX: true), "selectRenderMode should be idempotent")
        }
        var noFX = GameOptions()
        noFX.selectRenderMode(.balanced, metalFX: false)
        try require(noFX.renderMode == .native && !noFX.dynamicScale && noFX.renderScale == 1,
                    "Without MetalFX every render mode must fall back to native")
        var dynamic = GameOptions()
        dynamic.dynamicScale = true
        dynamic.renderScale = 0.75
        try require(dynamic.renderMode == .auto && dynamic.renderModeLabel == "自动 MetalFX",
                    "dynamicScale must win in renderMode readback")
        dynamic.dynamicScale = false
        dynamic.renderScale = 0.65
        try require(dynamic.renderMode == .balanced, "0.65 renderScale should read balanced")

        var cycle = GameOptions()
        try require(cycle.cycleRenderMode(metalFX: true) && cycle.renderMode == .quality, "X cycle native→quality failed")
        try require(cycle.cycleRenderMode(metalFX: true) && cycle.renderMode == .balanced, "X cycle quality→balanced failed")
        try require(cycle.cycleRenderMode(metalFX: true) && cycle.renderMode == .native, "X cycle balanced→native failed")
        cycle.selectRenderMode(.auto, metalFX: true)
        try require(cycle.cycleRenderMode(metalFX: true) && cycle.renderMode == .quality, "X cycle auto→quality failed")
        cycle.selectRenderMode(.balanced, metalFX: true)
        try require(cycle.cycleRenderMode(metalFX: false) && cycle.renderMode == .native, "X without MetalFX should force native")

        // Reset helpers keep unrelated settings and the fullscreen preference.
        var reset = GameOptions()
        reset.quality = 3
        reset.renderScale = 0.75
        reset.fullScreen = true
        reset.volume = 0.8
        let adaptive = GameOptions.adaptiveDefault(workingSetBytes: 16 << 30, deviceName: "Apple M4", metalFX: true)
        reset.resetAll(to: adaptive)
        var expected = adaptive
        expected.fullScreen = true
        try require(reset == expected, "resetAll must restore adaptive defaults and keep fullScreen")
        reset.fullScreen = false
        reset.resetAll(to: adaptive)
        try require(reset == adaptive, "resetAll must keep fullScreen=false")

        let defaults = GameOptions()
        var dusk = GameOptions()
        dusk.quality = 3
        dusk.volume = 0.8
        dusk.lightning = true
        let duskItems: [Adjustment] = [.hour, .rain, .wind, .windAngle, .swell, .mist, .clouds, .lamplight, .daylight, .lightningRate]
        for item in duskItems { item.apply(0.2, to: &dusk) }
        dusk.resetDusk()
        for item in duskItems {
            let path = item.control.path
            try require(dusk[keyPath: path] == defaults[keyPath: path], "resetDusk did not restore \(item.control.name)")
        }
        try require(!dusk.lightning && dusk.quality == 3 && dusk.volume == 0.8,
                    "resetDusk touched unrelated settings")

        var mix = GameOptions()
        mix.hour = 7
        mix.muted = true
        let mixItems: [Adjustment] = [.master, .ocean, .rainfall, .gusts, .room, .steps, .thunder]
        for item in mixItems { item.apply(0, to: &mix) }
        mix.resetMix()
        for item in mixItems {
            let path = item.control.path
            try require(mix[keyPath: path] == defaults[keyPath: path], "resetMix did not restore \(item.control.name)")
        }
        try require(!mix.muted && mix.hour == 7, "resetMix touched unrelated settings or left muted")
        for (quality, name) in [(0, "流畅"), (1, "高画质"), (2, "极致光追"), (3, "摄影")] {
            var named = GameOptions()
            named.quality = quality
            try require(named.qualityName == name, "qualityName for \(quality) was \(named.qualityName)")
        }
    }

    // MARK: - First-launch adaptive defaults

    private static func checkAdaptiveDefaults() throws {
        let high = GameOptions.adaptiveDefault(workingSetBytes: 32 << 30, deviceName: "Apple M3 Max", metalFX: true)
        try require(high.quality == 1 && high.renderScale == 1 && !high.dynamicScale,
                    "Large-memory Max/Ultra GPU should start at quality 1 native")
        try require(SettingsSchema.validate(high).isEmpty, "Adaptive high default is not a valid preset")
        let low = GameOptions.adaptiveDefault(workingSetBytes: 16 << 30, deviceName: "Apple M4", metalFX: true)
        try require(low.quality == 0 && abs(low.renderScale - 2.0 / 3.0) < 0.0001 && !low.dynamicScale,
                    "Low-memory GPU with MetalFX should start at quality 0 balanced (2/3), not dynamic")
        try require(SettingsSchema.validate(low).isEmpty, "Adaptive low default is not a valid preset")
        let noFX = GameOptions.adaptiveDefault(workingSetBytes: 16 << 30, deviceName: "Apple M4", metalFX: false)
        try require(noFX.quality == 0 && noFX.renderScale == 1 && !noFX.dynamicScale,
                    "Without MetalFX the adaptive default must stay native")
        let store = TestDefaults()
        defer { store.clear() }
        try require(SettingsStore.save(low, to: store) && SettingsStore.saved(store) == low,
                    "Adaptive default should survive the strict persistence path")
    }

    // MARK: - Player, storm timing, still camera, paused drawing and AdaptiveScale

    private static func checkPlayer(_ root: URL) throws {
        let game = try Player(at: root)
        guard MemoryLayout<FrameData>.stride == 384 && MemoryLayout<Rig>.stride == 80 else {
            throw Failure("MSL packing mismatch")
        }
        var locations = Set<Int>()
        for index in 0...19 {
            game.action("snap", index)
            game.advance(0)
            let snap = game.state
            guard snap.place == index && snap.position.y > 0 else { throw Failure("Invalid viewpoint " + String(index)) }
            let transform = snap.matrix(1920, 1080, .zero)
            let pos = Vec4(snap.position + snap.forward * 0.72, 1)
            guard length(transform.inverse * (transform * pos) - pos) < 0.003 else { throw Failure("projection") }
            locations.insert(index)
        }
        guard locations == Set(0..<20) else { throw Failure("Missing viewpoints: \(Set(0..<20).subtracting(locations))") }
        game.action("snap", 6)
        game.advance(0)
        game.settings.renderScale = 0.75
        game.settings.rain = 0
        let saturated = game.wetness
        for _ in 0..<60 { game.advance(1 / 60) }
        guard game.wetness < saturated && game.wetness > 0.85 && game.state.air.y > 0.8 else { throw Failure("Retained film") }
        let live = game.state
        let now = game.time
        let landscape = try game.still(at: root, wallpaper: false)
        let portrait = try game.still(at: root, wallpaper: true)
        guard landscape.time == now && portrait.time == now && landscape.travel == game.travel &&
            portrait.travel == game.travel && landscape.camera.position == live.position &&
            landscape.camera.forward == live.forward && landscape.camera.place == live.place &&
            portrait.camera.fixedCover && portrait.camera.place == 0 && landscape.settings.quality == 3 &&
            landscape.wetness == game.wetness && portrait.wetness == game.wetness &&
            landscape.settings.renderScale == 1 && portrait.settings.renderScale == 1 &&
            portrait.settings.quality == 3 && game.state.place == 6 && game.settings.quality == 2 &&
            game.settings.renderScale == 0.75
        else { throw Failure("Capture changed the running game") }
        let A = portrait.frame(width: 2160, height: 3840, count: 1, previous: I4, history: false, dt: 0, lightCount: 0, tripod: true)
        let B = portrait.frame(width: 2160, height: 3840, count: 2, previous: A.viewProj, history: true, dt: 0, lightCount: 0, tripod: true)
        guard A.eye == B.eye && A.eye.w == now && A.viewProj.columns.2 != B.viewProj.columns.2 &&
              A.optics.w == 1 && B.optics.w == 1 else { throw Failure("Photo samples") }
        let C = game.frame(width: 1920, height: 1080, count: 0, previous: I4, history: false, dt: 1 / 60, lightCount: 0)
        let D = game.frame(width: 1920, height: 1080, count: 1, previous: C.viewProj, history: true, dt: 1 / 60, lightCount: 0)
        guard C.viewProj == D.viewProj && C.optics.w == 0 && D.optics.w == 0 && C.lens.x > 1 &&
              C.weather.z == game.wetness && C.weather.z > 0 && C.climate.x < 0.011 && C.climate.x > 0 else {
            throw Failure("Live lens or moisture")
        }
        game.settings.rain = 1
        for _ in 0..<360 { game.advance(1 / 60) }
        guard game.wetness > 0.999 else { throw Failure("Rewetting") }
        game.action("snap", 0)
        game.advance(0)
        game.action("tour")
        var route = Set<Int>()
        for _ in 0..<2465 {
            game.advance(1 / 30)
            route.insert(game.state.place)
        }
        guard route == Set(0...5) && !game.state.touring else { throw Failure("Tour incomplete " + String(describing: route)) }
        // Midnight, wind reversal, timed flash, FOV and still-camera framing.
        let player = try Player(at: root)
        player.settings.windAngle = 175
        player.settings.hour = 23.5
        player.setTime(620)
        var prev = player.frame(width: 1920, height: 1080, count: 0, previous: I4, history: false, dt: 1 / 60, lightCount: 0)
        player.settings.windAngle = -175
        player.settings.hour = 0.5
        player.settings.lightning = true
        player.settings.lightningRate = 2
        player.settings.fov = 68
        player.settings.swell = 0.01
        var flashes = 0
        var flashSteps: [Int] = []
        for step in 1...480 {
            player.advance(1 / 60)
            let f = player.frame(width: 1920, height: 1080, count: step, previous: prev.viewProj, history: true, dt: 1 / 60, lightCount: 0)
            let d = SIMD2(f.door.z - prev.door.z, f.door.w - prev.door.w)
            if player.state.events & 128 != 0 { flashes += 1; flashSteps.append(step) }
            guard length(d) < 0.04 && length(d) > 0.035, f.weather.x < -0.99,
                  (f.environment.w >= 23.499 || f.environment.w <= 0.501),
                  f.environment.y > 0, f.environment.y < prev.environment.y
            else { throw Failure("Wind, midnight or wave discontinuity at frame \(step)") }
            prev = f
        }
        // setTime(620) re-arms nextFlash=11; at rate 2 the first strike lands
        // at 5.5 s (frame 330), and the next is far beyond the 8 s window.
        guard flashes == 1, flashSteps.count == 1, let firstFlash = flashSteps.first,
              (324...336).contains(firstFlash), abs(Float(firstFlash) / 60 - 5.5) < 0.2,
              abs(player.camera.baseFov - 68) < 0.01 else {
            throw Failure("Timed storm event (\(flashSteps)) or field of view")
        }
        player.frozen = true
        let at = player.time
        player.advance(2)
        let shot = try player.still(at: root, wallpaper: false)
        guard player.time == at, shot.time == at, player.camera.forward == shot.camera.forward,
              shot.mixed == player.mixed else { throw Failure("Photo framing / simulation clock") }
        print("\(Adjustment.allCases.count) settings, saved endpoints, invalid settings, midnight, wind reversal, flash timing, FOV, still camera OK")

        // Paused drawing: active rain, settled pause, resize, look, disturbance, resume.
        let scene = try Player(at: root)
        var hold = PausedDrawing()
        func retained(_ w: Int = 1920) -> Bool {
            hold.hold(scene, width: w, height: 1080, sourceWidth: 1920, sourceHeight: 1080)
        }
        _ = scene.frame(width: 1920, height: 1080, count: 0, previous: I4, history: false, dt: 1 / 60, lightCount: 0)
        for _ in 0..<100 {
            scene.advance(1 / 60)
            guard !retained() else { throw Failure("Live storm stalled") }
        }
        scene.frozen = true
        for _ in 0..<600 { scene.advance(1 / 60); _ = retained() }
        guard retained(), !retained(1919), !retained() else { throw Failure("Pause / resize") }
        for _ in 0...PausedDrawing.settleFrames { _ = retained() }
        guard retained() else { throw Failure("Did not settle") }
        scene.input.pan = 0.2
        scene.advance(1 / 60)
        guard !retained() else { throw Failure("Frozen pan") }
        for _ in 0...PausedDrawing.settleFrames { _ = retained() }
        guard retained() else { throw Failure("Unstable pause") }
        scene.disturb(1, 2)
        guard !retained() else { throw Failure("Wake lost") }
        scene.frozen = false
        guard !retained() else { throw Failure("Resume") }
        print("Active rain, settled pause, resize, look, disturbance and resume OK")

        // AdaptiveScale: 4 modes, overshoot, stale timing, hysteresis and recovery.
        let meter = AdaptiveScale()
        for mode in 0...3 {
            let original = meter.request(width: 1920, height: 1080, quality: mode)
            for _ in 0..<65 { meter.record(48, for: original.1) }
            let reduced = meter.request(width: 1920, height: 1080, quality: mode)
            guard reduced.0 < original.0, reduced.0 >= [0.5, 0.625, 0.75, 0.875][mode] else { throw Failure("Budget scaling") }
            for _ in 0..<180 { meter.record(6, for: original.1) }
            guard meter.request(width: 1920, height: 1080, quality: mode) == reduced else { throw Failure("Stale timing accepted") }
            for _ in 0..<180 { meter.record(6, for: reduced.1) }
            guard meter.request(width: 1920, height: 1080, quality: mode).0 > reduced.0 else { throw Failure("Budget recovery") }
            meter.reset()
        }
        print("4 modes, overshoot, timing invalidation, hysteresis and recovery OK (synthetic timings)")
        print(locations.count, "positions, wet film, exposure, both photo lenses, fixed live samples and the 82s route verified")
    }
}
