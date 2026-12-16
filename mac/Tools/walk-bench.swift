// Continuous-route frame acceptance. Renders the deterministic Walk route
// through the same production Renderer offscreen and synchronous path as
// perf-check, while recording per-frame wall / GPU / submission timings and
// the scripted route, interaction and weather events.
//
// Compile with the same sources as perf-check (CURRENT renderer):
//   swiftc -O -swift-version 5 -target arm64-apple-macos14.0 \
//     mac/Sources/{World,AssetCatalog,Forest,ForestPanels,ForestStill,Rest,Navigation,Player,Walk,Rain,Renderer,StillView,Visibility,Upscaler}.swift \
//     mac/Tools/walk-bench.swift -o .mac-build/walk-bench
// Run:
//   EXPECTED_BUILD=cr-... W=1280 H=720 FPS=60 LEVEL=2 \
//     .mac-build/walk-bench mac/Build/岬雨.app/Contents/Resources new-output-directory
//
// Environment:
//   ROUTE=benchmark|movie  (default benchmark; movie is the 56 s capture route)
//   FROM=sec TO=sec DURATION=sec  optional route window (pre-roll is simulated
//                         without rendering, measurement covers [FROM, TO))
//   FPS=12...120         simulation step 1/FPS and target frame budget (default 60)
//   W,H                   output resolution (default 1280x720)
//   SCALE=0.5...1         internal render scale (MetalFX when < 1)
//   LEVEL=0...3           quality (default 2)
//   WARMUP=sec            warm-up renders at the first measured pose (default 2)
//   RAIN WIND DAYLIGHT LIGHT EV  weather (defaults match the app)
//   LIGHTNING=0|1 LIGHTNING_RATE=0.1...4  (benchmark default on, rate 1)
//   HEADBOB=0|1           (default 1)
//   EXPECTED_BUILD=cr-... optional build assertion
// Outputs: walk-bench.md, walk-bench.json, segments.csv, frames.csv, meta.json.
import Foundation
import Darwin
import Metal
import simd

private typealias Report = [String: Any]

private func wall() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }
private func cpu() -> UInt64 { clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) }
private func milliseconds(_ ns: UInt64) -> Double { Double(ns) / 1e6 }
private func sysString(_ key: String) -> String {
    var length = 0
    guard sysctlbyname(key, nil, &length, nil, 0) == 0, length > 0 else { return "unknown" }
    var bytes = [CChar](repeating: 0, count: length)
    guard sysctlbyname(key, &bytes, &length, nil, 0) == 0 else { return "unknown" }
    return String(cString: bytes)
}
private func thermalName(_ state: ProcessInfo.ThermalState) -> String {
    switch state {
    case .nominal: return "nominal"
    case .fair: return "fair"
    case .serious: return "serious"
    case .critical: return "critical"
    @unknown default: return "unknown"
    }
}

private struct Options {
    let resources, output: URL
    let route: Walk.Script
    let width, height, fps, level: Int
    let from, to: Double
    let warmupSeconds: Double
    let scale: Float
    let rain, wind, daylight, light, exposure: Float
    let lightning: Bool
    let lightningRate: Float
    let headBob: Bool
    let expected: String?
    let firstFrame, lastFrame: Int
    var totalFrames: Int { lastFrame - firstFrame }

    init() throws {
        let env = ProcessInfo.processInfo.environment
        let args = Array(CommandLine.arguments.dropFirst())
        guard args.count == 2 else {
            throw Failure("Usage: walk-bench <app/Contents/Resources> <new output directory>")
        }
        resources = URL(fileURLWithPath: args[0], isDirectory: true).standardizedFileURL
        output = URL(fileURLWithPath: args[1], isDirectory: true).standardizedFileURL
        let routeName = env["ROUTE"] ?? "benchmark"
        guard let route = Walk.Script(routeName) else { throw Failure("Invalid ROUTE \(routeName)") }
        self.route = route
        func integer(_ key: String, _ fallback: Int, _ range: ClosedRange<Int>) throws -> Int {
            guard let raw = env[key] else { return fallback }
            guard let n = Int(raw), range.contains(n) else { throw Failure("Invalid \(key) \(raw)") }
            return n
        }
        func number(_ key: String, _ fallback: Double, _ range: ClosedRange<Double>) throws -> Double {
            guard let raw = env[key] else { return fallback }
            guard let n = Double(raw), n.isFinite, range.contains(n) else { throw Failure("Invalid \(key) \(raw)") }
            return n
        }
        width = try integer("W", 1280, 16...8192)
        height = try integer("H", 720, 16...8192)
        guard width * height <= 34_000_000 else { throw Failure("Target too large") }
        fps = try integer("FPS", 60, 12...120)
        level = try integer("LEVEL", 2, 0...3)
        scale = Float(try number("SCALE", 1, 0.5...1))
        warmupSeconds = try number("WARMUP", 2, 0...600)
        rain = Float(try number("RAIN", 1, 0...2))
        wind = Float(try number("WIND", 0.92, 0...4))
        daylight = Float(try number("DAYLIGHT", 1, 0...4))
        light = Float(try number("LIGHT", 1, 0...4))
        exposure = Float(try number("EV", 1, 0...4))
        let lightningDefault = route == .benchmark ? 1 : 0
        lightning = try integer("LIGHTNING", lightningDefault, 0...1) == 1
        lightningRate = Float(try number("LIGHTNING_RATE", 1, 0.1...4))
        headBob = try integer("HEADBOB", 1, 0...1) == 1
        expected = env["EXPECTED_BUILD"]

        // Walk durations are Float; allow a millisecond of textual rounding
        // so env values such as TO=90.2 match the 90.199997 s route end.
        let routeTotal = Double(Walk.duration(for: route))
        let epsilon = 0.001
        let fromRaw = try number("FROM", 0, 0...(routeTotal + epsilon))
        let fromValue = min(fromRaw, routeTotal)
        var toValue: Double
        if let raw = env["TO"], !raw.isEmpty {
            toValue = try number("TO", routeTotal, 0...(routeTotal + epsilon))
        } else if let raw = env["DURATION"], !raw.isEmpty {
            let duration = try number("DURATION", routeTotal, 0.001...(routeTotal + epsilon))
            toValue = fromValue + duration
        } else {
            toValue = routeTotal
        }
        guard toValue > fromValue + 1e-6, toValue <= routeTotal + epsilon else {
            throw Failure("Invalid route window FROM=\(fromValue) TO=\(toValue) (route is \(routeTotal) s)")
        }
        from = fromValue
        to = min(toValue, routeTotal)
        let first = Int((from * Double(fps)).rounded())
        let last = min(Int((to * Double(fps)).rounded()), Int((routeTotal * Double(fps)).rounded()))
        guard last > first else { throw Failure("Route window is shorter than one frame") }
        firstFrame = first
        lastFrame = last
        guard totalFrames <= 2_000_000 else { throw Failure("Route window has too many frames") }
    }
}

private struct Sample {
    let frame, outputFrame: Int
    let segment: String
    let routeSeconds, simSeconds: Float
    let wallNS, drawNS, cpuNS: UInt64
    let gpuMS: Double
    let events: Int
    let flash: Float
    let seated: Bool
    let place, floor: Int
    let x, z, yaw: Float
    let draws, triangles, rain, refit: Int
    let actions: [String]
    let overBudget: Bool
    let missed: Int

    var wallMS: Double { milliseconds(wallNS) }
    var drawMS: Double { milliseconds(drawNS) }
    var cpuMS: Double { milliseconds(cpuNS) }
}

// Selects which measurement data define the acceptance verdict. Task 004 asks
// for per-segment average FPS, 1% Low, P95, P99 and missed frames. "Missed"
// counts extra target-frame intervals implied by a frame longer than one
// budget: max(0, ceil(wall / budget) - 1). "Stall" is a frame over 2 budgets.
private struct EventLog {
    var mask = 0
    var drySteps = 0, wetSteps = 0
    var splashes: [Double] = []
    var doorOpen: [Double] = []
    var doorClose: [Double] = []
    var lightning: [Double] = []
    var sit: [Double] = []
    var stand: [Double] = []
    var waterStart: Double?, waterEnd: Double?
    var seatedStart: Double?, seatedEnd: Double?
    var lookBackStart: Double?, lookBackEnd: Double?
    var actions: [String] = []

    mutating func add(_ s: Sample, benchmark: Bool) {
        let t = Double(s.routeSeconds)
        mask |= s.events
        if s.events & 1 != 0 { drySteps += 1 }
        if s.events & 2 != 0 { wetSteps += 1 }
        if s.events & 64 != 0 { splashes.append(t) }
        if s.events & 16 != 0 { doorOpen.append(t) }
        if s.events & 32 != 0 { doorClose.append(t) }
        if s.events & 128 != 0 { lightning.append(t) }
        for kind in s.actions {
            actions.append("\(kind)@\(ts(t))")
            if kind == "sit" { sit.append(t) }
            if kind == "stand" { stand.append(t) }
        }
        if s.place == 1 {
            if waterStart == nil { waterStart = t }
            waterEnd = t
        }
        if s.seated {
            if seatedStart == nil { seatedStart = t }
            seatedEnd = t
        }
        if benchmark && Walk.benchmarkLookBack.contains(s.routeSeconds) {
            if lookBackStart == nil { lookBackStart = t }
            lookBackEnd = t
        }
    }

    private func ts(_ value: Double) -> String { String(format: "%.2f", value) }
    private func list(_ values: [Double]) -> String { values.map(ts).joined(separator: "/") }
    private func pair(_ a: Double?, _ b: Double?) -> Any {
        guard let a, let b else { return NSNull() }
        return [a, b]
    }

    var csv: String {
        var parts = [String]()
        if drySteps > 0 { parts.append("dry-steps=\(drySteps)") }
        if wetSteps > 0 { parts.append("wet-steps=\(wetSteps)") }
        if !splashes.isEmpty { parts.append("splash@\(list(splashes))") }
        if !doorOpen.isEmpty { parts.append("door-open@\(list(doorOpen))") }
        if !doorClose.isEmpty { parts.append("door-close@\(list(doorClose))") }
        if !lightning.isEmpty { parts.append("lightning@\(list(lightning))") }
        if !sit.isEmpty { parts.append("sit@\(list(sit))") }
        if !stand.isEmpty { parts.append("stand@\(list(stand))") }
        if let a = waterStart, let b = waterEnd { parts.append("water=\(ts(a))-\(ts(b))") }
        if let a = seatedStart, let b = seatedEnd { parts.append("seated=\(ts(a))-\(ts(b))") }
        if let a = lookBackStart, let b = lookBackEnd { parts.append("look-back=\(ts(a))-\(ts(b))") }
        return parts.joined(separator: ";")
    }

    var report: Report {
        ["mask": mask,
         "drySteps": drySteps, "wetSteps": wetSteps,
         "splashes": splashes.map { Double(round($0 * 1000) / 1000) },
         "doorOpen": doorOpen, "doorClose": doorClose, "lightning": lightning,
         "sit": sit, "stand": stand,
         "waterSeconds": pair(waterStart, waterEnd),
         "seatedSeconds": pair(seatedStart, seatedEnd),
         "lookBackSeconds": pair(lookBackStart, lookBackEnd),
         "actions": actions]
    }
}

private func percentile(_ sorted: [Double], _ p: Int) -> Double {
    sorted[(sorted.count * p - 1) / 100]
}

private func distribution(sorted: [Double]) -> Report {
    ["mean": sorted.reduce(0, +) / Double(sorted.count),
     "min": sorted[0], "p50": percentile(sorted, 50), "p95": percentile(sorted, 95),
     "p99": percentile(sorted, 99), "max": sorted[sorted.count - 1]]
}

private func summarize(_ rows: [Sample], budgetMS: Double) -> Report {
    let wallNS = rows.reduce(UInt64(0)) { $0 + $1.wallNS }
    let walls = rows.map(\.wallMS).sorted()
    let gpus = rows.map(\.gpuMS).sorted()
    let draws = rows.map(\.drawMS).sorted()
    let cpus = rows.map(\.cpuMS)
    let slowCount = rows.count >= 100 ? (rows.count + 99) / 100 : 0
    let slowMS = walls.suffix(slowCount).reduce(0, +)
    let low: Any = slowCount > 0 ? Double(slowCount) * 1000 / slowMS : NSNull()
    let over = rows.filter(\.overBudget).count
    let missed = rows.reduce(0) { $0 + $1.missed }
    let stalls = rows.filter { $0.wallMS > 2 * budgetMS }.count
    let worst = rows.max { $0.wallMS < $1.wallMS }
    func mean(_ values: [Int]) -> Double { values.isEmpty ? 0 : Double(values.reduce(0, +)) / Double(values.count) }
    return [
        "frames": rows.count,
        "wallSeconds": Double(wallNS) / 1e9,
        "fps": Double(rows.count) * 1e9 / Double(wallNS),
        "targetFps": budgetMS > 0 ? 1000 / budgetMS : 0,
        "targetFrameMs": budgetMS,
        "onePercentLowFps": low,
        "onePercentLowFrames": slowCount,
        "wallMs": distribution(sorted: walls),
        "gpuMs": distribution(sorted: gpus),
        "drawMs": ["mean": draws.reduce(0, +) / Double(draws.count),
                   "p95": percentile(draws, 95), "max": draws[draws.count - 1]],
        "cpuMs": ["mean": cpus.reduce(0, +) / Double(cpus.count)],
        "overBudgetFrames": over,
        "overBudgetPct": rows.isEmpty ? 0 : 100 * Double(over) / Double(rows.count),
        "missedFrames": missed,
        "stallFrames": stalls,
        "stallPct": rows.isEmpty ? 0 : 100 * Double(stalls) / Double(rows.count),
        "longestFrameMs": worst?.wallMS ?? 0,
        "worstFrame": worst?.frame ?? -1,
        "drawCallsMean": mean(rows.map(\.draws)),
        "trianglesMean": mean(rows.map(\.triangles)),
        "rainParticlesMean": mean(rows.map(\.rain)),
        "refitTrianglesMean": mean(rows.map(\.refit))
    ]
}

private func number(_ report: Report, _ key: String) -> Double? {
    if let n = report[key] as? NSNumber { return n.doubleValue }
    if let d = report[key] as? Double { return d }
    return nil
}
private func nested(_ report: Report, _ group: String, _ key: String) -> Double? {
    guard let g = report[group] as? Report else { return nil }
    return number(g, key)
}
private func fixed(_ value: Double?, _ decimals: Int = 2) -> String {
    guard let value else { return "—" }
    return String(format: "%.*f", decimals, value)
}

private func labels(_ s: Sample, benchmark: Bool) -> String {
    var parts = [String]()
    if s.events & 1 != 0 { parts.append("step") }
    if s.events & 2 != 0 { parts.append("wet-step") }
    if s.events & 16 != 0 { parts.append("door-open") }
    if s.events & 32 != 0 { parts.append("door-close") }
    if s.events & 64 != 0 { parts.append("splash") }
    if s.events & 128 != 0 { parts.append("lightning") }
    if s.flash > 0.02 && s.events & 128 == 0 { parts.append("flash") }
    if s.place == 1 { parts.append("in-water") }
    if s.seated { parts.append("seated") }
    for action in s.actions { parts.append(action) }
    if benchmark && Walk.benchmarkLookBack.contains(s.routeSeconds) { parts.append("look-back") }
    if s.floor == 1 { parts.append("floor-1") }
    return parts.joined(separator: "|")
}

private func writeFrames(_ samples: [Sample], budgetMS: Double, benchmark: Bool, to url: URL) throws {
    var csv = "frame,output_frame,segment,route_s,simulation_s,wall_ms,draw_ms,gpu_ms,cpu_ms,budget_ms,over_budget,missed,events,flash,seated,place,floor,x_m,z_m,yaw_rad,draw_calls,triangles,rain_particles,refit_triangles,actions,labels\n"
    csv.reserveCapacity(samples.count * 160)
    let format = "%.3f"
    for s in samples {
        csv += "\(s.frame),\(s.outputFrame),\(s.segment),"
        csv += String(format: format, Double(s.routeSeconds)) + ","
        csv += String(format: format, Double(s.simSeconds)) + ","
        csv += String(format: "%.4f", s.wallMS) + ","
        csv += String(format: "%.4f", s.drawMS) + ","
        csv += String(format: "%.4f", s.gpuMS) + ","
        csv += String(format: "%.4f", s.cpuMS) + ","
        csv += String(format: "%.3f", budgetMS) + ","
        csv += "\(s.overBudget ? 1 : 0),\(s.missed),\(s.events),"
        csv += String(format: "%.4f", Double(s.flash)) + ","
        csv += "\(s.seated ? 1 : 0),\(s.place),\(s.floor),"
        csv += String(format: "%.4f", Double(s.x)) + ","
        csv += String(format: "%.4f", Double(s.z)) + ","
        csv += String(format: "%.5f", Double(s.yaw)) + ","
        csv += "\(s.draws),\(s.triangles),\(s.rain),\(s.refit),"
        csv += s.actions.joined(separator: "|") + ","
        csv += labels(s, benchmark: benchmark) + "\n"
    }
    try Data(csv.utf8).write(to: url, options: .atomic)
}

private struct SegmentRow {
    let name: String
    let plannedStart, plannedEnd: Double
    let firstFrame, lastFrame: Int
    let summary: Report
    let events: EventLog
    let samples: [Sample]
}

@main private enum WalkBench {
    static func main() {
        do { try run() }
        catch {
            FileHandle.standardError.write(Data("walk-bench: \(error)\n".utf8))
            exit(1)
        }
    }

    static func run() throws {
        let options = try Options()
        let fm = FileManager.default
        let root = options.resources, output = options.output
        let stamp = MeasureMeta.stamp(root)
        let build = stamp?["id"] as? String ?? "development"
        if let expected = options.expected, expected != build {
            throw Failure("Expected build \(expected), resources are \(build)")
        }
        // Validate the two small scene inputs against the signed manifest.
        let shaderData = try Data(contentsOf: root.appendingPathComponent("lighting.metal"))
        let routeData = try Data(contentsOf: root.appendingPathComponent("route.json"))
        let shaderHash = MeasureMeta.sha256(shaderData), routeHash = MeasureMeta.sha256(routeData)
        if let declared = stamp?["resources"] as? [String: String] {
            if let d = declared["Resources/lighting.metal"], d != shaderHash {
                throw Failure("lighting.metal differs from build.json")
            }
            if let d = declared["Resources/route.json"], d != routeHash {
                throw Failure("route.json differs from build.json")
            }
        }
        guard let source = String(data: shaderData, encoding: .utf8) else {
            throw Failure("Metal source is not UTF-8")
        }
        let gpu = try checked(MTLCreateSystemDefaultDevice(), "Metal unavailable")
        guard gpu.supportsRaytracing else { throw Failure("Metal ray tracing unavailable") }
        if options.scale < 1 && !Upscaler.supported(gpu) {
            throw Failure("SCALE < 1 requires MetalFX support")
        }
        if fm.fileExists(atPath: output.path) {
            let contents = try fm.contentsOfDirectory(atPath: output.path)
            guard contents.isEmpty else {
                throw Failure("Choose an empty output directory to preserve the previous run")
            }
        } else {
            try fm.createDirectory(at: output, withIntermediateDirectories: true)
        }
        let dt = 1 / Float(options.fps)
        let budgetMS = 1000.0 / Double(options.fps)
        let bench = options.route == .benchmark
        let world = try World(gpu, path: root)
        let renderer = try Renderer(world, source: source)
        let target = try texture(gpu, options.width, options.height, .bgra8Unorm, "Walk bench",
                                 usage: [.shaderRead, .shaderWrite], shared: true)
        let player = try Player(at: world.path)
        player.settings.quality = options.level
        player.settings.renderScale = options.scale
        player.settings.rain = options.rain
        player.settings.wind = options.wind
        player.settings.daylight = options.daylight
        player.settings.lamplight = options.light
        player.settings.exposure = options.exposure
        player.settings.lightning = options.lightning
        player.settings.lightningRate = options.lightningRate
        player.settings.headBob = options.headBob
        let walk = Walk(options.route)
        print("Walk bench", options.route.rawValue, build, gpu.name,
              "\(options.width)x\(options.height)", "LEVEL", options.level,
              "FPS", options.fps, "window", String(format: "%.2f-%.2f s", Double(options.firstFrame) / Double(options.fps), Double(options.lastFrame) / Double(options.fps)))

        // Pre-roll: simulate the skipped prefix without rendering. Scripted
        // actions (sit/stand) still run so the measured pose is exact.
        for frame in 0..<options.firstFrame {
            _ = try autoreleasepool { try walk.step(player, dt, frame: frame) }
        }
        // Warm the GPU/pipelines at the first measured pose without advancing
        // the route or including these frames in the report.
        var warmFrames = 0
        var warmSeconds = 0.0
        if options.warmupSeconds > 0 {
            let warmStart = wall()
            while Double(wall() - warmStart) < options.warmupSeconds * 1e9 {
                _ = try autoreleasepool { try renderer.draw(player, dt, to: target, sync: true) }
                warmFrames += 1
            }
            warmSeconds = Double(wall() - warmStart) / 1e9
        }

        var samples = [Sample]()
        samples.reserveCapacity(options.totalFrames)
        var previous = wall(), previousCPU = cpu()
        for frame in options.firstFrame..<options.lastFrame {
            try autoreleasepool {
                let actions = try walk.step(player, dt, frame: frame)
                let drawBegin = wall()
                let gpuMS = try renderer.draw(player, dt, to: target, sync: true)
                let now = wall(), nowCPU = cpu()
                guard now > previous else { throw Failure("Timing source unavailable") }
                guard gpuMS.isFinite, gpuMS > 0 else { throw Failure("Metal provided no valid GPU interval") }
                let wallNS = now - previous
                let drawNS = now - drawBegin
                let cpuNS = nowCPU >= previousCPU ? nowCPU - previousCPU : 0
                previous = now
                previousCPU = nowCPU
                let wallMS = milliseconds(wallNS)
                let missed = wallMS > budgetMS ? max(0, Int(ceil(wallMS / budgetMS)) - 1) : 0
                let state = player.state
                let elapsed = Double(walk.elapsed)
                let segment = walk.segment(at: Float(elapsed))?.name ?? "unknown"
                samples.append(Sample(
                    frame: frame, outputFrame: frame - options.firstFrame, segment: segment,
                    routeSeconds: walk.elapsed, simSeconds: player.time,
                    wallNS: wallNS, drawNS: drawNS, cpuNS: cpuNS, gpuMS: gpuMS,
                    events: state.events, flash: state.air.x, seated: state.seated,
                    place: state.place, floor: state.floor,
                    x: state.position.x, z: state.position.z, yaw: state.yaw,
                    draws: renderer.lastDrawCalls, triangles: renderer.lastTriangles,
                    rain: renderer.lastRainParticles, refit: renderer.lastRefitTriangles,
                    actions: actions,
                    overBudget: wallMS > budgetMS, missed: missed))
            }
        }
        guard !samples.isEmpty else { throw Failure("No frames measured") }
        let buildAfter = MeasureMeta.buildID(root)
        guard buildAfter == build else { throw Failure("Build changed during the walk benchmark") }

        let segmentDefs = walk.segments()
        var rows = [SegmentRow]()
        for def in segmentDefs {
            let picked = samples.filter { $0.segment == def.name }
            guard !picked.isEmpty else { continue }
            var events = EventLog()
            for s in picked { events.add(s, benchmark: bench) }
            rows.append(SegmentRow(name: def.name, plannedStart: Double(def.start), plannedEnd: Double(def.end),
                                   firstFrame: picked.first!.frame, lastFrame: picked.last!.frame,
                                   summary: summarize(picked, budgetMS: budgetMS), events: events, samples: picked))
        }
        let summary = summarize(samples, budgetMS: budgetMS)
        var allEvents = EventLog()
        for s in samples { allEvents.add(s, benchmark: bench) }

        // Worst segment by average FPS (primary), 1% Low and P99 when defined.
        let byFPS = rows.min { (number($0.summary, "fps") ?? 0) < (number($1.summary, "fps") ?? 0) }
        let withLow = rows.filter { number($0.summary, "onePercentLowFps") != nil }
        let byLow = withLow.min { (number($0.summary, "onePercentLowFps") ?? .infinity) < (number($1.summary, "onePercentLowFps") ?? .infinity) }
        let byP99 = rows.min { (nested($0.summary, "wallMs", "p99") ?? 0) < (nested($1.summary, "wallMs", "p99") ?? 0) }

        func command(segment: SegmentRow) -> String {
            var env = ["W=\(options.width)", "H=\(options.height)", "FPS=\(options.fps)", "LEVEL=\(options.level)"]
            env.append("ROUTE=\(options.route.rawValue)")
            env.append(String(format: "FROM=%.3f", segment.plannedStart))
            env.append(String(format: "TO=%.3f", segment.plannedEnd))
            if options.scale != 1 { env.append("SCALE=\(options.scale)") }
            if options.rain != 1 { env.append("RAIN=\(options.rain)") }
            if options.wind != 0.92 { env.append("WIND=\(options.wind)") }
            if options.daylight != 1 { env.append("DAYLIGHT=\(options.daylight)") }
            if options.light != 1 { env.append("LIGHT=\(options.light)") }
            if options.exposure != 1 { env.append("EV=\(options.exposure)") }
            if bench && !options.lightning { env.append("LIGHTNING=0") }
            if bench && options.lightning && options.lightningRate != 1 { env.append("LIGHTNING_RATE=\(options.lightningRate)") }
            if !bench && options.lightning { env.append("LIGHTNING=1") }
            if !options.headBob { env.append("HEADBOB=0") }
            return env.joined(separator: " ") + " bash mac/benchmark.sh walkclip <label>"
        }
        let worstCommand = byFPS.map(command) ?? ""
        let lowCommand = byLow.map(command) ?? ""

        // Report metadata (008): build, scene, dimensions, weather, switches.
        let scene = MeasureMeta.scene(root, stamp: stamp)
        let features = MeasureMeta.features()
        let weather: Report = ["rain": options.rain, "wind": options.wind, "windAngle": player.settings.windAngle,
                               "daylight": options.daylight, "lamplight": options.light, "exposure": options.exposure,
                               "hour": player.settings.hour, "clouds": player.settings.clouds,
                               "swell": player.settings.swell, "mist": player.settings.mist]
        var host = MeasureMeta.host(gpu.name)
        host["model"] = sysString("hw.model")
        host["gpuRegistryID"] = String(gpu.registryID)
        host["lowPowerMode"] = ProcessInfo.processInfo.isLowPowerModeEnabled
        host["thermalAtStart"] = thermalName(ProcessInfo.processInfo.thermalState)
        host["thermalAtEnd"] = thermalName(ProcessInfo.processInfo.thermalState)
        let input = renderer.attachments
        guard let input,
              abs(Double(input.width) - Double(target.width) * Double(options.scale)) <= 1.01,
              abs(Double(input.height) - Double(target.height) * Double(options.scale)) <= 1.01 else {
            throw Failure("Actual render dimensions disagree with the requested scale")
        }
        let created = MeasureMeta.created()
        let measurement: Report = [
            "outputWidth": target.width, "outputHeight": target.height,
            "inputWidth": input.width, "inputHeight": input.height,
            "scale": options.scale, "quality": options.level,
            "targetFPS": options.fps, "targetFrameMs": budgetMS,
            "route": options.route.rawValue,
            "fromSeconds": Double(options.firstFrame) / Double(options.fps),
            "toSeconds": Double(options.lastFrame) / Double(options.fps),
            "warmupSeconds": warmSeconds, "requestedWarmupSeconds": options.warmupSeconds, "warmupFrames": warmFrames,
            "weather": weather, "lightning": options.lightning,
            "lightningRate": options.lightningRate, "headBob": options.headBob,
            "features": features, "renderer": "offscreen-sync", "clock": "CLOCK_UPTIME_RAW"
        ]
        let meta: Report = [
            "schema": MeasureMeta.schema, "tool": "walk-bench", "toolVersion": 1,
            "created": created, "build": build,
            "buildSource": (stamp?["source"] as? String) ?? "unknown",
            "buildInputs": (stamp?["inputs"] as? [String: String]).map { ["count": $0.count] } ?? [:] as Report,
            "scene": scene, "resources": root.path, "host": host,
            "measurement": measurement
        ]

        var report: Report = meta
        report["mode"] = "walk-bench"
        report["route"] = options.route.rawValue
        report["shaderSHA256"] = shaderHash
        report["routeSHA256"] = routeHash
        report["sceneTriangles"] = world.config.ni / 3
        report["summary"] = summary
        report["events"] = allEvents.report
        report["warmupFrames"] = warmFrames
        report["warmupSeconds"] = warmSeconds
        report["requestedWarmupSeconds"] = options.warmupSeconds
        report["segments"] = rows.map { row -> Report in
            var r = row.summary
            r["name"] = row.name
            r["plannedStartSeconds"] = row.plannedStart
            r["plannedEndSeconds"] = row.plannedEnd
            r["firstFrame"] = row.firstFrame
            r["lastFrame"] = row.lastFrame
            r["events"] = row.events.report
            r["eventSummary"] = row.events.csv
            return r
        }
        if let worst = byFPS {
            report["worstSegment"] = ["name": worst.name, "by": "fps",
                                      "plannedStartSeconds": worst.plannedStart,
                                      "plannedEndSeconds": worst.plannedEnd,
                                      "fps": number(worst.summary, "fps") ?? 0 as Double,
                                      "onePercentLowFps": (number(worst.summary, "onePercentLowFps") ?? 0) as Any,
                                      "command": worstCommand]
        } else { report["worstSegment"] = NSNull() }
        report["worstByLow1"] = byLow.map { ["name": $0.name, "plannedStartSeconds": $0.plannedStart,
                                              "plannedEndSeconds": $0.plannedEnd,
                                              "onePercentLowFps": number($0.summary, "onePercentLowFps") ?? 0 as Double,
                                              "command": lowCommand] } ?? NSNull()
        report["worstByP99"] = byP99.map { ["name": $0.name, "plannedStartSeconds": $0.plannedStart,
                                             "plannedEndSeconds": $0.plannedEnd,
                                             "p99Ms": nested($0.summary, "wallMs", "p99") ?? 0 as Double] } ?? NSNull()
        report["method"] = [
            "clock": "Host uptime (CLOCK_UPTIME_RAW) wall intervals from the previous frame end through script tick, simulation advance, Metal encode, synchronous GPU completion and readback of the completed counters",
            "fps": "Measured frames divided by summed wall intervals",
            "onePercentLowFps": "Count divided by total seconds of the slowest ceil(N/100) wall intervals; null below 100 frames",
            "percentiles": "Nearest-rank quantiles over per-frame wall milliseconds",
            "missedFrames": "Sum over frames of max(0, ceil(wallMs / targetFrameMs) - 1); a frame at or under budget misses none",
            "stallFrames": "Frames slower than two target frame budgets",
            "wallMs": "Includes Walk script tick, simulation advance, renderer encoding, waiting for GPU completion and per-frame bookkeeping; excludes CSV/JSON I/O and warm-up",
            "gpuMs": "Metal gpuEndTime minus gpuStartTime for the frame command buffer, all passes",
            "submissions": "Read after synchronous completion from the renderer's completed-frame counters (draw calls, triangles, rain particles, acceleration-structure refit triangles)",
            "warmup": "Repeated synchronous draws at the first measured pose, excluded from all statistics. FROM>0 pre-roll advances the route without drawing or measuring",
            "target": "FPS defines both the simulation step (1/FPS) and the target frame budget (1000/FPS ms). Offscreen synchronous measurement excludes window presentation, VSync, UI and audio",
            "events": "door/wet/splash/lightning bits come from the scripted simulation tick; sit/stand from the benchmark seat actions; water from place 1; seated from the rest state"
        ]
        report["framing"] = [
            "scene":"\(options.width)x\(options.height)", "internal":"\(input.width)x\(input.height)",
            "level": options.level, "route": options.route.rawValue,
            "fps": options.fps, "windowSeconds": ["from": Double(options.firstFrame) / Double(options.fps), "to": Double(options.lastFrame) / Double(options.fps)],
            "weather": weather, "lightning": options.lightning, "features": features
        ]

        // Markdown page.
        let totalFPS = number(summary, "fps") ?? 0
        let lowOverall = number(summary, "onePercentLowFps")
        var md = """
        # 岬雨连续路线验收报告（walk-bench）

        构建 \(build) · \(created) · \(gpu.name) · \(sysString("hw.model")) · macOS \(ProcessInfo.processInfo.operatingSystemVersionString)

        路线 `\(options.route.rawValue)`，窗口 \(String(format: "%.2f", Double(options.firstFrame) / Double(options.fps)))–\(String(format: "%.2f", Double(options.lastFrame) / Double(options.fps))) s（\(options.totalFrames) 帧，实测 \(String(format: "%.1f", Double(options.lastFrame - 1 - options.firstFrame) / Double(options.fps))) s）。输出 \(target.width) × \(target.height)，内部 \(input.width) × \(input.height)（scale \(options.scale)），画质 \(options.level)，模拟步长 1/\(options.fps) s，目标 \(options.fps) FPS（\(String(format: "%.2f", budgetMS)) ms/帧）。预热 \(String(format: "%.1f", warmSeconds)) s（\(warmFrames) 帧，未计入）。天气 rain=\(options.rain) wind=\(options.wind) daylight=\(options.daylight) lamplight=\(options.light) EV=\(options.exposure)，闪电 \(options.lightning ? "开" : "关")（rate \(options.lightningRate)）。功能开关 \(features.isEmpty ? "无" : features.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: " "))。

        ## 总览

        | 帧数 | 墙钟 s | 平均 FPS | 1% Low FPS | P50 ms | P95 ms | P99 ms | 最长 ms | 超预算帧 | 漏帧 | 卡顿帧 | 最差帧 |
        |---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
        | \(summary["frames"]!) | \(fixed(number(summary, "wallSeconds"), 3)) | \(fixed(totalFPS)) | \(fixed(lowOverall)) | \(fixed(nested(summary, "wallMs", "p50"))) | \(fixed(nested(summary, "wallMs", "p95"))) | \(fixed(nested(summary, "wallMs", "p99"))) | \(fixed(number(summary, "longestFrameMs"))) | \(summary["overBudgetFrames"]!) (\(fixed(number(summary, "overBudgetPct"), 1))%) | \(summary["missedFrames"]!) | \(summary["stallFrames"]!) | \(summary["worstFrame"]!) |

        GPU 均值 \(fixed(nested(summary, "gpuMs", "mean"))) ms / P95 \(fixed(nested(summary, "gpuMs", "p95"))) ms / 最大 \(fixed(nested(summary, "gpuMs", "max"))) ms；绘制（编码到完成）均值 \(fixed(nested(summary, "drawMs", "mean"))) ms / P95 \(fixed(nested(summary, "drawMs", "p95"))) ms；CPU 均值 \(fixed(nested(summary, "cpuMs", "mean"))) ms。每帧提交均值：Draw Calls \(fixed(number(summary, "drawCallsMean"), 0))、三角形 \(fixed(number(summary, "trianglesMean"), 0))、雨粒子 \(fixed(number(summary, "rainParticlesMean"), 0))、加速结构更新三角形 \(fixed(number(summary, "refitTrianglesMean"), 0))。

        目标 \(options.fps) FPS：平均 \(fixed(totalFPS)) FPS，1% Low \(fixed(lowOverall)) FPS；超过目标帧预算 \(summary["overBudgetFrames"]!) 帧（\(fixed(number(summary, "overBudgetPct"), 1))%），折算漏帧 \(summary["missedFrames"]!)，超过两倍预算的卡顿帧 \(summary["stallFrames"]!)。1% Low 取最慢 1% 帧平均耗时换算，帧数不足 100 的路段记为未测量。分位数采用最近秩。

        """
        if let worst = byFPS {
            md += "**最差路段（平均 FPS）**：`\(worst.name)`（\(String(format: "%.2f", worst.plannedStart))–\(String(format: "%.2f", worst.plannedEnd)) s），平均 \(fixed(number(worst.summary, "fps"))) FPS，1% Low \(fixed(number(worst.summary, "onePercentLowFps"))) FPS，P99 \(fixed(nested(worst.summary, "wallMs", "p99"))) ms，漏帧 \(worst.summary["missedFrames"]!)。"
            if let low = byLow, low.name != worst.name {
                md += " 按 1% Low 的最差路段是 `\(low.name)`（\(fixed(number(low.summary, "onePercentLowFps"))) FPS）。"
            }
            md += "\n\n"
        }

        md += """
        ## 分路段

        | 路段 | 计划 s | 帧数 | 平均 FPS | 1% Low FPS | P95 ms | P99 ms | 最长 ms | 超预算 | 漏帧 | 卡顿 | GPU 均值 ms | 事件 |
        |---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---|
        """
        for row in rows {
            let s = row.summary
            md += "\n| \(row.name) | \(String(format: "%.1f–%.1f", row.plannedStart, row.plannedEnd)) | \(s["frames"]!) | \(fixed(number(s, "fps"))) | \(fixed(number(s, "onePercentLowFps"))) | \(fixed(nested(s, "wallMs", "p95"))) | \(fixed(nested(s, "wallMs", "p99"))) | \(fixed(number(s, "longestFrameMs"))) | \(s["overBudgetFrames"]!) | \(s["missedFrames"]!) | \(s["stallFrames"]!) | \(fixed(nested(s, "gpuMs", "mean"))) | \(row.events.csv.isEmpty ? "—" : row.events.csv) |"
        }
        md += """


        每帧的原始墙钟、GPU、绘制、提交量、路段与事件/动作标签见 [frames.csv](frames.csv)；每路段汇总见 [segments.csv](segments.csv)；完整数据见 [walk-bench.json](walk-bench.json)；测量元数据见 [meta.json](meta.json)。

        ## 事件覆盖

        \(allEvents.csv.isEmpty ? "本窗口未触发事件。" : allEvents.csv)

        """
        if bench {
            md += """
            事件由固定路线脚本触发：开门/关门（玻璃门），触水（浅水区湿步与拍水），闪电（Player 的确定性闪电时刻），起坐（`rest` 动作与 `seated` 状态），回头（朝玻璃门回望区间），上二楼（`floor` 由 0 变 1）。

            """
        }
        md += """
        ## 最差路段录像

        用 walk-movie 的同一路线、同一天气与时段裁剪重新采样（`FROM`/`TO` 为路线时间，单位秒；预卷只模拟不渲染，输出从 0 开始）。`mac/benchmark.sh walkclip` 会编译并运行 walk-movie，产物写入 `mac/Proof/<构建>/<标签>/`：

        ```sh
        \(worstCommand)
        ```

        """
        if let low = byLow, low.name != byFPS?.name {
            md += """

            按 1% Low 的最差路段：

            ```sh
            \(lowCommand)
            ```

            """
        }
        md += """

        也可以直接调用 walk-movie（先按 `benchmark.sh walkclip` 的编译参数构建 `.mac-build/walk-movie`）：

        ```sh
        W=\(options.width) H=\(options.height) FPS=\(options.fps) LEVEL=\(options.level) ROUTE=\(options.route.rawValue) FROM=\(String(format: "%.3f", byFPS?.plannedStart ?? 0)) TO=\(String(format: "%.3f", byFPS?.plannedEnd ?? 0)) \\
          .mac-build/walk-movie "mac/Build/岬雨.app/Contents/Resources" <新的空输出目录>
        ```

        """

        md += """

        ## 方法

        - 帧时间：从上一帧结束到本帧脚本推进、模拟、Metal 编码、同步等待 GPU 完成并读取提交计数的墙钟区间，包含逐帧记录开销；不含 CSV/JSON 写入、预热与预卷。
        - 漏帧：`max(0, ceil(wallMs / targetFrameMs) - 1)` 的逐帧合计；超预算帧为 `wallMs > targetFrameMs`；卡顿帧为超过两倍预算。
        - 1% Low：最慢 `ceil(N/100)` 帧平均耗时换算 FPS，样本少于 100 帧记为未测量。分位数采用最近秩。
        - GPU：该帧命令缓冲区 `gpuEndTime - gpuStartTime`，含全部阶段；绘制列为 `draw` 调用开始至返回。
        - 离线同步测量不含窗口呈现、垂直同步、界面与音频。目标 FPS 同时决定模拟步长与帧预算。
        - 预热在首个测量位姿重复同步绘制（不计入统计）；`FROM>0` 时先无渲染模拟前置路线，渲染历史从首测量帧重新累积，跨段对照建议整段或全路线运行。

        """

        try writeFrames(samples, budgetMS: budgetMS, benchmark: bench,
                        to: output.appendingPathComponent("frames.csv"))
        var segmentsCSV = "segment,planned_start_s,planned_end_s,first_frame,last_frame,frames,wall_s,fps,target_fps,low1_fps,low1_frames,p50_ms,p95_ms,p99_ms,max_ms,over_budget,missed_frames,stall_frames,over_budget_pct,gpu_mean_ms,gpu_p95_ms,gpu_max_ms,draw_mean_ms,cpu_mean_ms,draw_calls_mean,triangles_mean,rain_mean,refit_mean,events\n"
        for row in rows {
            let s = row.summary
            func opt(_ v: Any?) -> String {
                if let n = v as? NSNumber { return String(format: "%.4f", n.doubleValue) }
                if let d = v as? Double { return String(format: "%.4f", d) }
                return ""
            }
            segmentsCSV += "\(row.name),\(String(format: "%.3f", row.plannedStart)),\(String(format: "%.3f", row.plannedEnd)),\(row.firstFrame),\(row.lastFrame),\(s["frames"]!),"
            segmentsCSV += opt(s["wallSeconds"]) + "," + opt(s["fps"]) + "," + String(format: "%.3f", budgetMS) + ","
            segmentsCSV += opt(s["onePercentLowFps"]) + ",\(s["onePercentLowFrames"]!),"
            segmentsCSV += opt(nested(s, "wallMs", "p50")) + "," + opt(nested(s, "wallMs", "p95")) + ","
            segmentsCSV += opt(nested(s, "wallMs", "p99")) + "," + opt(s["longestFrameMs"]) + ","
            segmentsCSV += "\(s["overBudgetFrames"]!),\(s["missedFrames"]!),\(s["stallFrames"]!)," + opt(s["overBudgetPct"]) + ","
            segmentsCSV += opt(nested(s, "gpuMs", "mean")) + "," + opt(nested(s, "gpuMs", "p95")) + "," + opt(nested(s, "gpuMs", "max")) + ","
            segmentsCSV += opt(nested(s, "drawMs", "mean")) + "," + opt(nested(s, "cpuMs", "mean")) + ","
            segmentsCSV += opt(s["drawCallsMean"]) + "," + opt(s["trianglesMean"]) + "," + opt(s["rainParticlesMean"]) + "," + opt(s["refitTrianglesMean"]) + ","
            segmentsCSV += row.events.csv + "\n"
        }
        try Data(segmentsCSV.utf8).write(to: output.appendingPathComponent("segments.csv"), options: .atomic)
        try MeasureMeta.write(meta, to: output.appendingPathComponent("meta.json"))
        try MeasureMeta.write(report, to: output.appendingPathComponent("walk-bench.json"))
        try md.write(to: output.appendingPathComponent("walk-bench.md"), atomically: true, encoding: .utf8)
        print("Saved", output.appendingPathComponent("walk-bench.md").path,
              output.appendingPathComponent("walk-bench.json").path)
        print("Route", options.route.rawValue, "avg", String(format: "%.2f", totalFPS),
              "low1", lowOverall.map { String(format: "%.2f", $0) } ?? "-",
              "frames", samples.count, "missed", summary["missedFrames"]!)
    }
}
