// Build this same file with the matching app's World, Navigation, Player,
// Rain and Renderer sources. Add -D CURRENT and the new renderer dependencies
// for builds with GameOptions.renderScale. Add -D PROFILE only for renderers
// exposing the four completed-frame counters. Use -O -whole-module-optimization.
// EXPECTED_BUILD=cr-... VIEWS=1,2,3,6 WARMUP=4 DURATION=30 perf-check \
//   mac/Build/岬雨.app/Contents/Resources output-directory
// FRAMES=2400 instead of DURATION replays the same frame count. TIME is reset
// at every cut. FREEZE=1 holds simulation time without enabling photo jitter.
import Foundation
import Darwin
import Metal
import CryptoKit
import IOKit
import simd

private struct Options {
    let width, height, level, frames: Int
    let views: [Int]
    let warmup, duration: Double
    let dt, time, scale, rain, wind, daylight, light, exposure: Float
    let freeze: Bool
    let expected: String?

    init(_ env: [String: String], _ args: [String]) throws {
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
        let list = args.isEmpty ? (env["VIEWS"] ?? "1") : args.joined(separator: ",")
        views = try list.split(separator: ",", omittingEmptySubsequences: false).map {
            guard let n = Int($0.trimmingCharacters(in: .whitespaces)), n > 0 else { throw Failure("Invalid view \($0)") }
            return n
        }
        width = try integer("W", 1920, 16...8192)
        height = try integer("H", 1080, 16...8192)
        guard width * height <= 34_000_000 else { throw Failure("Target too large") }
        level = try integer("LEVEL", 2, 0...3)
        warmup = try number("WARMUP", 4, 0...3600)
        duration = try number("DURATION", 30, 0.001...86400)
        frames = try integer("FRAMES", 0, views.count...10_000_000)
        scale = Float(try number("SCALE", 1, 0.1...1))
        dt = Float(try number("DT", 1/60, 0.00001...1))
        time = Float(try number("TIME", 4.735, 0...86400))
        freeze = try integer("FREEZE", 0, 0...1) == 1
        rain = Float(try number("RAIN", 1, 0...4))
        wind = Float(try number("WIND", 0.92, 0...4))
        daylight = Float(try number("DAYLIGHT", 1, 0...4))
        light = Float(try number("LIGHT", 1, 0...4))
        exposure = Float(try number("EV", 1, 0...4))
        expected = env["EXPECTED_BUILD"]
        #if !CURRENT
        guard scale == 1 else { throw Failure("This renderer only supports SCALE=1") }
        #endif
    }
}

private struct Stamp: Decodable {
    let id: String
    let source: String?
    let resources: [String:String]?

    static func read(_ root: URL, expected: String?) throws -> Stamp {
        let url = root.appendingPathComponent("build.json")
        guard FileManager.default.fileExists(atPath: url.path) || expected != nil else {
            return Stamp(id: "development", source: nil, resources: nil)
        }
        let stamp = try JSONDecoder().decode(Stamp.self, from: Data(contentsOf: url))
        if let expected, stamp.id != expected {
            throw Failure("Expected build \(expected), found \(stamp.id)")
        }
        return stamp
    }

    func digest(_ file: String, data: Data) throws -> String {
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        if let declared = resources?["Resources/" + file], declared != hash {
            throw Failure("Resource differs from build.json for \(file)")
        }
        return hash
    }
}

private typealias Report = [String:Any]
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

private func deviceInfo(_ gpu: MTLDevice) -> Report {
    let p = ProcessInfo.processInfo
    var info: Report = [
        "model":sysString("hw.model"), "cpu":sysString("machdep.cpu.brand_string"),
        "os":p.operatingSystemVersionString, "logicalCPUs":p.processorCount,
        "activeCPUs":p.activeProcessorCount, "memoryBytes":p.physicalMemory,
        "gpu":gpu.name, "gpuRegistryID":String(gpu.registryID), "unifiedMemory":gpu.hasUnifiedMemory,
        "lowPowerMode":p.isLowPowerModeEnabled, "thermalStateAtStart":p.thermalState.rawValue
    ]
    let service = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(gpu.registryID))
    if service != 0 {
        defer { IOObjectRelease(service) }
        if let n = IORegistryEntryCreateCFProperty(service, "gpu-core-count" as CFString, nil, 0)?.takeRetainedValue() as? NSNumber {
            info["gpuCores"] = n.intValue
        }
    }
    return info
}

// Capture Mach and Metal memory separately. On unified memory hardware adding
// the two would count overlapping allocations twice. No formatting in the loop.
private struct Probe {
    let phase: String
    let sinceEntryNS: UInt64
    let completedFrames, metalBytes: Int
    let thermal = ProcessInfo.processInfo.thermalState
    let resident, residentPeak, footprint, footprintPeak: UInt64?

    init(_ phase: String, entry: UInt64, completed: Int, metalBytes: Int) {
        self.phase = phase
        sinceEntryNS = wall() - entry
        completedFrames = completed
        self.metalBytes = metalBytes
        var vm = task_vm_info_data_t()
        let capacity = MemoryLayout.size(ofValue: vm) / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(capacity)
        let status = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        // A shorter revision of TASK_VM_INFO leaves absent fields at zero.
        func valid(_ n: UInt64) -> UInt64? { status == KERN_SUCCESS && n > 0 ? n : nil }
        resident = valid(vm.resident_size)
        residentPeak = valid(vm.resident_size_peak)
        footprint = valid(vm.phys_footprint)
        footprintPeak = valid(UInt64(max(0, vm.ledger_phys_footprint_peak)))
    }

    var thermalName: String {
        switch thermal {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "unknown"
        }
    }

    var report: Report {
        ["phase":phase, "sinceEntryMs":milliseconds(sinceEntryNS), "measuredFrames":completedFrames,
         "metalAllocatedBytes":metalBytes, "thermal":thermalName, "thermalState":thermal.rawValue,
         "residentBytes":resident as Any, "residentPeakBytes":residentPeak as Any,
         "physicalFootprintBytes":footprint as Any, "physicalFootprintPeakBytes":footprintPeak as Any]
    }
}

private func telemetry(_ probes: [Probe]) -> Report {
    let first = probes[0], last = probes[probes.count - 1]
    let worst = probes.max { $0.thermal.rawValue < $1.thermal.rawValue } ?? first
    return [
        "thermalAtStart":first.thermalName, "thermalAtEnd":last.thermalName,
        "worstSampledThermal":worst.thermalName, "residentBytesAtEnd":last.resident as Any,
        "residentPeakBytes":last.residentPeak as Any, "physicalFootprintBytesAtEnd":last.footprint as Any,
        "physicalFootprintPeakBytes":last.footprintPeak as Any,
        "metalAllocatedBytesAtEnd":last.metalBytes, "metalSampledPeakBytes":probes.map(\.metalBytes).max() as Any,
        "samples":probes.map(\.report)
    ]
}

private struct Submission {
    #if PROFILE
    static let enabled = true
    let drawCalls, triangles, rainParticles, refitTriangles: Int
    static func read(_ renderer: Renderer) -> Submission {
        Submission(drawCalls:renderer.lastDrawCalls, triangles:renderer.lastTriangles,
                   rainParticles:renderer.lastRainParticles, refitTriangles:renderer.lastRefitTriangles)
    }
    #else
    static let enabled = false
    static func read(_ renderer: Renderer) -> Submission { Submission() }
    #endif
}

private struct Sample {
    let segment, view: Int
    let simulation: Float
    let elapsedNS, wallNS, drawNS, cpuNS: UInt64
    let gpuMS: Double
    let submitted: Submission
}

private func distribution(_ values: [Double]) -> Report { distribution(sorted:values.sorted()) }

private func distribution(sorted: [Double]) -> Report {
    func percentile(_ p: Int) -> Double { sorted[(sorted.count * p - 1) / 100] }
    return ["mean":sorted.reduce(0,+) / Double(sorted.count),
            "min":sorted[0], "p50":percentile(50), "p95":percentile(95),
            "p99":percentile(99), "max":sorted[sorted.count - 1]]
}

private func summarize(_ rows: ArraySlice<Sample>) -> Report {
    let wallNS = rows.reduce(UInt64(0)) { $0 + $1.wallNS }
    let cpuNS = rows.reduce(UInt64(0)) { $0 + $1.cpuNS }
    let times = rows.map { milliseconds($0.wallNS) }.sorted()
    let limits = [1000.0/120, 1000.0/90, 1000.0/60, 25, 1000.0/30, 50, 100]
    var buckets = [Int](repeating: 0, count: limits.count + 1)
    for t in times { buckets[limits.firstIndex(where: { t <= $0 }) ?? limits.count] += 1 }
    let slowCount = rows.count >= 100 ? (rows.count + 99) / 100 : 0
    let slowMS = times.suffix(slowCount).reduce(0,+)
    let low: Double? = slowCount > 0 ? Double(slowCount) * 1000 / slowMS : nil
    var report: Report = [
        "frames":rows.count, "wallSeconds":Double(wallNS)/1e9, "fps":Double(rows.count)*1e9/Double(wallNS),
        "onePercentLowFps":low as Any, "onePercentLowFrames":slowCount,
        "wallMs":distribution(sorted:times), "drawMs":distribution(rows.map { milliseconds($0.drawNS) }),
        "gpuMs":distribution(rows.map(\.gpuMS)), "cpuMs":distribution(rows.map { milliseconds($0.cpuNS) }),
        "cpuSeconds":Double(cpuNS)/1e9, "cpuPercentOneCore":100 * Double(cpuNS)/Double(wallNS),
        "over60HzBudget":times.filter { $0 > 1000.0/60 }.count,
        "wallHistogram":["upperInclusiveMs":limits, "countsIncludingOverflow":buckets]
    ]
    report["over30HzBudget"] = times.filter { $0 > 1000.0/30 }.count
    #if PROFILE
    func counts(_ key: KeyPath<Submission,Int>) -> Report {
        let values = rows.map { $0.submitted[keyPath:key] }
        var summary = distribution(values.map(Double.init))
        summary["total"] = values.reduce(0,+)
        return summary
    }
    report["drawCalls"] = counts(\.drawCalls)
    report["triangles"] = counts(\.triangles)
    report["rainParticles"] = counts(\.rainParticles)
    report["refitTriangles"] = counts(\.refitTriangles)
    #endif
    return report
}

private func writeFrames(_ samples: [Sample], to url: URL) throws {
    // Keep formatting and all file I/O outside both timed loops.
    var csv = "frame,segment,view,simulation_s,elapsed_ns,wall_ns,draw_ns,gpu_ms,process_cpu_ns"
    #if PROFILE
    csv += ",draw_calls,triangles,rain_particles,refit_triangles"
    #endif
    csv += "\n"
    csv.reserveCapacity(samples.count * 96)
    for (i,s) in samples.enumerated() {
        csv += "\(i+1),\(s.segment),\(s.view),\(s.simulation),\(s.elapsedNS),\(s.wallNS),\(s.drawNS),\(s.gpuMS),\(s.cpuNS)"
        #if PROFILE
        let c = s.submitted
        csv += ",\(c.drawCalls),\(c.triangles),\(c.rainParticles),\(c.refitTriangles)"
        #endif
        csv += "\n"
    }
    try Data(csv.utf8).write(to: url, options: .atomic)
}

private func performancePage(_ result: Report) throws -> String {
    guard let summary = result["summary"] as? Report, let segments = result["segments"] as? [Report],
          let startup = result["startup"] as? Report, let health = result["telemetry"] as? Report,
          let device = result["device"] as? Report else { throw Failure("Incomplete performance report") }
    let missing = "未测量"
    func label(_ source: Report, _ key: String) -> String { source[key] as? String ?? missing }
    func n(_ source: Report, _ key: String, _ decimals: Int = 2, divisor: Double = 1) -> String {
        guard let value = source[key] as? NSNumber else { return missing }
        return String(format:"%.*f",decimals,value.doubleValue/divisor)
    }
    func timing(_ name: String, _ group: Report) -> String {
        let times = group["wallMs"] as? Report ?? [:]
        let cpu = group["cpuMs"] as? Report ?? [:], gpu = group["gpuMs"] as? Report ?? [:]
        return "| \(name) | \(n(group,"frames",0)) | \(n(group,"wallSeconds",3)) | \(n(group,"fps")) | \(n(group,"onePercentLowFps")) | \(n(times,"p50")) | \(n(times,"p95")) | \(n(times,"p99")) | \(n(cpu,"mean")) | \(n(gpu,"mean")) |"
    }
    let measured = result["durationAtLeast30s"] as? Bool == true
    let window = measured ? "实测时长达到 30 秒。" : "**实测时长不足 30 秒，用于短时检查。**"
    var page = """
    # 岬雨离屏性能报告

    构建 \(label(result,"build")) · \(label(result,"created")) · \(label(device,"gpu")) · \(label(device,"os"))

    画质 \(n(result,"quality",0))，内部 \(n(result,"inputWidth",0)) × \(n(result,"inputHeight",0))，输出 \(n(result,"width",0)) × \(n(result,"height",0))。预热 \(n(result,"warmupSeconds",3)) 秒。\(window)

    ## 帧时间

    | 机位 | 帧数 | 秒 | FPS | 1% Low FPS | P50 ms | P95 ms | P99 ms | CPU 均值 ms | GPU 均值 ms |
    |---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
    \(timing("全程",summary))

    """
    for segment in segments {
        let name = label(segment,"name").replacingOccurrences(of:"|",with:"／").replacingOccurrences(of:"\n",with:" ")
        page += timing(n(segment,"view",0) + " " + name, segment["summary"] as? Report ?? [:]) + "\n"
    }
    page += """

    FPS 按连续墙钟时间计算，包含模拟、切换机位、编码、等待 GPU 完成与采样开销。离屏同步测试不含窗口呈现、垂直同步、界面或音频。分位数采用最近秩。1% Low 取最慢 1% 帧的平均耗时换算为 FPS，帧数向上取整，样本不足 100 帧时记为未测量。

    CPU 时间累计进程所有线程，在测量期间平均占单核的 \(n(summary,"cpuPercentOneCore"))%。GPU 时间取整帧 Metal 命令缓冲区的执行区间。超过 60 Hz 和 30 Hz 单帧预算的分别有 \(n(summary,"over60HzBudget",0)) 帧和 \(n(summary,"over30HzBudget",0)) 帧。

    ## 首次加载和内存

    基准程序入口到首帧离屏渲染完成共 \(n(startup,"timeToFirstFrameMs")) ms，包含资源准备、设备初始化和计时工具自身开销。场景加载 \(n(startup,"worldLoadMs")) ms，渲染器初始化 \(n(startup,"rendererInitMs")) ms，首帧绘制 \(n(startup,"firstDrawMs")) ms。未清空系统缓存，未测应用窗口启动时间。

    | 内存口径 | 结束 MiB | 峰值 MiB |
    |---|---:|---:|

    """
    for (name,end,peak) in [("进程常驻内存","residentBytesAtEnd","residentPeakBytes"),
                            ("进程物理内存占用","physicalFootprintBytesAtEnd","physicalFootprintPeakBytes"),
                            ("Metal 分配量","metalAllocatedBytesAtEnd","metalSampledPeakBytes")] {
        page += "| \(name) | \(n(health,end,1,divisor:1048576)) | \(n(health,peak,1,divisor:1048576)) |\n"
    }
    page += """

    进程峰值截至测量结束。Metal 分配量和系统热状态在加载前后、测量起止及测量期间约每秒采样一次，可能漏掉短时峰值。统一内存各项有重叠，不能直接相加。热状态从 \(label(health,"thermalAtStart")) 到 \(label(health,"thermalAtEnd"))，采样最热为 \(label(health,"worstSampledThermal"))。

    ## 渲染提交量

    场景索引对应 \(n(result,"sceneTriangles",0)) 个三角形，这是裁剪前的资源数量。

    """
    if result["profileEnabled"] as? Bool == true {
        page += """

        | 每帧提交 | 均值 | 最小 | P95 | 最大 |
        |---|---:|---:|---:|---:|

        """
        for (name,key) in [("Draw Calls","drawCalls"),("三角形","triangles"),("雨粒子","rainParticles"),("加速结构更新三角形","refitTriangles")] {
            let counts = summary[key] as? Report ?? [:]
            page += "| \(name) | \(n(counts,"mean")) | \(n(counts,"min",0)) | \(n(counts,"p95",0)) | \(n(counts,"max",0)) |\n"
        }
        page += "\n每帧等待 GPU 完成后读取光栅提交计数。三角量包含降雨条带，雨粒子按实际提交的雨丝和雨幕实例计数。加速结构更新单列。\n"
    } else {
        page += "\n未启用 PROFILE，实际 Draw Calls、提交三角量、雨粒子与加速结构更新量未测量。\n"
    }
    return page + "\n控制台错误、资源加载失败与视觉回归由独立检查记录，本工具未测量这些项目。\n\n[完整数据](perf.json) · [逐帧记录](frames.csv)\n"
}

@main private enum PerformanceCheck {
    static func run() throws {
        let entry = wall()
        let args = CommandLine.arguments
        guard args.count >= 3 else { throw Failure("Usage: perf-check Contents/Resources output-directory [1 2 3 6]") }
        let options = try Options(ProcessInfo.processInfo.environment, Array(args.dropFirst(3)))
        let root = URL(fileURLWithPath:args[1], isDirectory:true).standardizedFileURL
        let output = URL(fileURLWithPath:args[2], isDirectory:true)
        let json = output.appendingPathComponent("perf.json"), csv = output.appendingPathComponent("frames.csv")
        let markdown = output.appendingPathComponent("perf.md")
        let stamp = try Stamp.read(root, expected:options.expected)
        let fm = FileManager.default
        guard ![json,csv,markdown].contains(where:{ fm.fileExists(atPath:$0.path) }) else {
            throw Failure("Choose another output directory to preserve the previous run")
        }
        let shader = try Data(contentsOf:root.appendingPathComponent("lighting.metal"))
        let shaderID = try stamp.digest("lighting.metal", data:shader)
        let routeID = try stamp.digest("route.json", data:Data(contentsOf:root.appendingPathComponent("route.json")))
        let source = try checked(String(data:shader, encoding:.utf8), "Metal source is not UTF-8")
        let gpu = try checked(MTLCreateSystemDefaultDevice(), "GPU unavailable")
        var probes = [Probe]()
        probes.reserveCapacity(options.frames > 0 ? 128 : Int(options.duration)+6)
        func sample(_ phase: String, _ frames: Int = 0) {
            probes.append(Probe(phase,entry:entry,completed:frames,metalBytes:gpu.currentAllocatedSize))
        }
        sample("beforeWorld")
        let worldStart = wall()
        let world = try World(gpu, path:root)
        guard options.views.allSatisfy({ $0 <= world.config.locations.count }) else { throw Failure("Unknown view") }
        let rendererStart = wall()
        let renderer = try Renderer(world, source:source)
        let targetStart = wall()
        let target = try texture(gpu,options.width,options.height,.bgra8Unorm,"Performance",
                                 usage:[.shaderRead,.shaderWrite])
        let p = try Player(at:world.path)
        p.settings.rain = options.rain
        p.settings.wind = options.wind
        p.settings.daylight = options.daylight
        p.settings.lamplight = options.light
        p.settings.exposure = options.exposure
        p.settings.quality = options.level
        p.settings.lightning = false
        #if CURRENT
        p.settings.renderScale = options.scale
        let variant = "current"
        #else
        let variant = "baseline"
        #endif
        let ready = wall()
        sample("ready")
        try fm.createDirectory(at:output,withIntermediateDirectories:true)
        var hardware = deviceInfo(gpu)
        hardware["thermalStateAtStart"] = probes[0].thermal.rawValue
        let created = ISO8601DateFormatter().string(from:Date())
        let advance: Float = options.freeze ? 0 : options.dt
        func snap(_ view: Int) throws {
            guard p.action("snap",view-1) else { throw Failure("Cannot select view \(view)") }
            p.setTime(options.time)
        }
        var firstDrawStart: UInt64 = 0, firstDrawEnd: UInt64 = 0, firstGPU = 0.0
        func render() throws -> Double {
            if firstDrawEnd == 0 { firstDrawStart = wall() }
            let ms = try renderer.draw(p,options.dt,to:target,sync:true)
            if firstDrawEnd == 0 {
                firstDrawEnd = wall()
                firstGPU = ms
            }
            guard ms.isFinite, ms > 0 else { throw Failure("Metal provided no valid GPU interval") }
            return ms
        }
        print("Offscreen synchronous Metal", variant, stamp.id, gpu.name, options.views)
        try snap(options.views[0])
        var warmFrames = 0
        let warmStart = wall()
        while Double(wall()-warmStart) < options.warmup * 1e9 {
            try autoreleasepool {
                p.advance(advance)
                _ = try render()
            }
            warmFrames += 1
        }
        let warmSeconds = Double(wall()-warmStart)/1e9
        let count = options.views.count
        let segmentNS = UInt64((options.duration * 1e9 / Double(count)).rounded(.up))
        var samples = [Sample](), cameras = [PlayerState](), ends = [Int]()
        samples.reserveCapacity(options.frames > 0 ? options.frames : Int(min(1e6,options.duration*360)))
        cameras.reserveCapacity(count)
        ends.reserveCapacity(count)

        // One contiguous measured interval. Each frame is the interval from
        // the last synchronous completion, including advance, cuts, CPU
        // encoding, queue wait, GPU execution and draining the local pool.
        sample("measuredStart")
        let startCPU = cpu(), start = wall()
        var previous = start, previousCPU = startCPU
        var nextProbe = start + 1_000_000_000
        for (i,view) in options.views.enumerated() {
            let first = samples.count, segmentStart = previous
            let quota = options.frames/count + (i < options.frames%count ? 1 : 0)
            try snap(view)
            repeat {
                let (ms,drawNS) = try autoreleasepool { () throws -> (Double,UInt64) in
                    p.advance(advance)
                    let begin = wall()
                    let gpuMS = try render()
                    return (gpuMS, wall() - begin)
                }
                let nowCPU = cpu(), now = wall()
                guard now > previous, nowCPU >= previousCPU else { throw Failure("Timing source unavailable") }
                if samples.count == first { cameras.append(p.camera) }
                samples.append(Sample(segment:i+1,view:view,simulation:p.time,elapsedNS:now-start,
                                      wallNS:now-previous,drawNS:drawNS,cpuNS:nowCPU-previousCPU,
                                      gpuMS:ms,submitted:Submission.read(renderer)))
                if now >= nextProbe {
                    sample("interval",samples.count)
                    nextProbe = now + 1_000_000_000
                }
                previous = now
                previousCPU = nowCPU
            } while options.frames > 0 ? samples.count-first < quota : previous-segmentStart < segmentNS
            ends.append(samples.count)
        }
        guard previousCPU > startCPU else { throw Failure("Process CPU clock unavailable") }
        sample("measuredEnd",samples.count)
        let health = telemetry(probes)
        hardware["thermalStateAtEnd"] = probes.last?.thermal.rawValue
        hardware["metalAllocatedBytesAtEnd"] = probes.last?.metalBytes
        guard let input = renderer.attachments,
              abs(Double(input.width) - Double(target.width)*Double(options.scale)) <= 1.01,
              abs(Double(input.height) - Double(target.height)*Double(options.scale)) <= 1.01 else {
            throw Failure("Actual render dimensions disagree with the requested scale")
        }
        _ = try Stamp.read(root,expected:stamp.id == "development" ? nil : stamp.id)
        let startup: Report = [
            "timeToFirstFrameMs":milliseconds(firstDrawEnd-entry),
            "preflightAndDeviceMs":milliseconds(worldStart-entry),
            "worldLoadMs":milliseconds(rendererStart-worldStart),
            "rendererInitMs":milliseconds(targetStart-rendererStart),
            "targetAndPlayerMs":milliseconds(ready-targetStart),
            "beforeFirstDrawMs":milliseconds(firstDrawStart-ready),
            "firstDrawMs":milliseconds(firstDrawEnd-firstDrawStart),
            "firstGpuMs":firstGPU, "firstFrameInWarmup":warmFrames > 0
        ]
        let summary = summarize(samples[...])
        var segments = [Report]()
        for (i,view) in options.views.enumerated() {
            let first = i == 0 ? 0 : ends[i-1]
            let camera = cameras[i], eye = camera.position
            let projection = camera.matrix(input.width,input.height,.zero)
            // The projection's Y row also contains the terrace lens shift.
            // Its unjittered X row gives focal length without that bias.
            let horizontal = simd_length(Vec3(projection[0].x,projection[1].x,projection[2].x))
            let tangent = horizontal * Float(input.width) / Float(input.height)
            let segment: Report = [
                "view":view, "name":world.config.locations[view-1].name, "firstFrame":first+1,
                "position":[eye.x,eye.y,eye.z], "yaw":camera.yaw, "pitch":camera.pitch,
                "roll":camera.roll, "zoom":camera.zoom, "verticalFovDegrees":2*atan(1/tangent)*180/Float.pi,
                "summary":summarize(samples[first..<ends[i]])
            ]
            segments.append(segment)
        }
        let report: Report = [
            "created":created, "build":stamp.id, "source":stamp.source ?? "unknown",
            "rendererVariant":variant, "resources":root.path, "shaderSHA256":shaderID, "routeSHA256":routeID,
            "startup":startup, "telemetry":health, "profileEnabled":Submission.enabled,
            "sceneTriangles":world.config.ni/3, "markdown":"perf.md",
            "device":hardware, "width":target.width, "height":target.height, "quality":options.level,
            "inputWidth":input.width, "inputHeight":input.height, "scale":options.scale,
            "views":options.views, "segments":segments, "warmupFrames":warmFrames,
            "warmupSeconds":warmSeconds, "requestedWarmupSeconds":options.warmup,
            "mode":options.frames > 0 ? "fixedFrames" : "wallClock",
            "requestedFrames":options.frames, "requestedSeconds":options.frames > 0 ? 0 : options.duration,
            "durationAtLeast30s":previous-start >= 30_000_000_000,
            "settings":["dt":options.dt, "initialTime":options.time, "freeze":options.freeze,
                        "rain":options.rain, "wind":options.wind, "daylight":options.daylight,
                        "lamplight":options.light, "exposure":options.exposure, "lightning":false] as Report,
            "summary":summary, "raw":"frames.csv",
            "method":[
                "fps":"Frames divided by real elapsed seconds, synchronous offscreen Metal, no presentation, VSync, UI or audio",
                "startup":"Tool run entry to first synchronous draw return, including preflight, offscreen setup and first advance. No extra frame or cache flush. First GPU interval is within firstDrawMs",
                "onePercentLowFps":"Count divided by total seconds for the slowest ceil(N / 100) complete wall intervals. Null below 100 samples",
                "wallMs":"Contiguous frame intervals including simulation, camera cuts, encoding, GPU wait and measurement overhead",
                "drawMs":"Renderer.draw entry to return after waitUntilCompleted, including CPU encoding",
                "gpuMs":"Metal gpuEndTime minus gpuStartTime for the frame command buffer, all passes combined",
                "cpuMs":"Process CPU time across all threads per interval. One fully busy core is 100 percent",
                "telemetry":"Process TASK_VM_INFO in bytes. Kernel RSS and footprint peaks span process lifetime through final sample. Unavailable fields are null. Metal currentAllocatedSize and system thermal state sampled during setup, at measurement boundaries and about every second. Unified memory categories overlap",
                "sceneTriangles":"Scene index count divided by three, before culling. Separate from submitted triangles",
                "submissions":Submission.enabled
                    ? "After synchronous completion. Raster draw calls and submitted triangles before clipping including rain strips. Rain particles count compacted traces and sheets. Acceleration structure refit triangle counts are separate"
                    : "Unmeasured. Compile with PROFILE and a renderer exposing completed-frame counters",
                "sampling":"Nearest-rank quantiles. Equal wall time per view or total frames split evenly, warmup excluded",
                "clock":"TIME resets on each cut. Simulation advances by DT before each draw unless frozen. Draw DT remains positive",
                "dimensions":"Input from live render attachments. Output from the private BGRA8 target. No browser or Retina multiplier"
            ]
        ]
        let data = try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes])
        let page = try performancePage(report)
        try writeFrames(samples,to:csv)
        try page.write(to:markdown,atomically:true,encoding:.utf8)
        try data.write(to:json,options:.atomic)
        print("Input", input.width, input.height, "output", target.width, target.height, "quality", options.level)
        print(String(decoding:try JSONSerialization.data(withJSONObject:summary,options:.sortedKeys),as:UTF8.self))
        print("Saved",json.path,csv.path,markdown.path)
    }

    static func main() {
        do { try run() }
        catch {
            FileHandle.standardError.write(Data("perf-check: \(error)\n".utf8))
            exit(1)
        }
    }
}
