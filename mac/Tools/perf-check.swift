// Build this same file with the matching app's World, Navigation, Player,
// Rain and Renderer sources. Add -D CURRENT and the new renderer dependencies
// for builds with GameOptions.renderScale. Add -D PROFILE only for renderers
// exposing the four completed-frame counters. Use -O -whole-module-optimization.
// EXPECTED_BUILD=cr-... VIEWS=1,2,3,6 WARMUP=4 DURATION=30 perf-check \
//   mac/Build/岬雨.app/Contents/Resources output-directory
// FRAMES=2400 instead of DURATION replays the same frame count. TIME is reset
// at every cut. FREEZE=1 holds simulation time without enabling photo jitter.
// Per-view warm-up (P0 root-cause fix, opt-in to keep the old baseline
// comparable): WARMUP_PER_VIEW=seconds and/or SETTLE_FRAMES=N run after each
// snap(view), excluded from every statistic and recorded per segment and in
// frames.csv (view_warmup_frames). Default 0 keeps the original cold-cut
// behaviour; the report states which mode was used.
// SNAP_KEEP_TIME=1 sets TIME only before the first view; later cuts keep the
// running simulation clock like the interactive Game does, so the Forest
// timeJump resync is no longer triggered at every cut. Default 0 resets TIME
// at each cut (the historical measurement protocol).
// STABILITY=1 enables the long-run thermal mode (P1 006): without an explicit
// DURATION it measures for 1200 s and records per-minute rows, first/last five
// minute comparisons, thermal transitions and the power source. Every output
// also writes meta.json binding build, scene fingerprint, actual resolution,
// quality, weather and feature switches (P1 008).
import Foundation
import Darwin
import Metal
import CryptoKit
import IOKit
import IOKit.ps
import simd

private struct Options {
    let width, height, level, frames: Int
    let views: [Int]
    let warmup, duration: Double
    let dt, time, scale, rain, wind, daylight, light, exposure: Float
    let freeze, stability: Bool
    let snapKeepTime: Bool
    let warmupPerView: Double
    let settleFrames: Int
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
        stability = try integer("STABILITY", 0, 0...1) == 1
        snapKeepTime = try integer("SNAP_KEEP_TIME", 0, 0...1) == 1
        let durationDefault = stability && env["DURATION"] == nil ? 1200.0 : 30.0
        duration = try number("DURATION", durationDefault, 0.001...86400)
        frames = try integer("FRAMES", 0, views.count...10_000_000)
        scale = Float(try number("SCALE", 1, 0.1...1))
        dt = Float(try number("DT", 1/60, 0.00001...1))
        time = Float(try number("TIME", 4.735, 0...86400))
        freeze = try integer("FREEZE", 0, 0...1) == 1
        warmupPerView = try number("WARMUP_PER_VIEW", 0, 0...3600)
        settleFrames = try integer("SETTLE_FRAMES", 0, 0...100000)
        rain = Float(try number("RAIN", 1, 0...2))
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
    let inputs: [String: String]?
    let resources: [String:String]?

    static func read(_ root: URL, expected: String?) throws -> Stamp {
        let url = root.appendingPathComponent("build.json")
        guard FileManager.default.fileExists(atPath: url.path) || expected != nil else {
            return Stamp(id: "development", source: nil, inputs: nil, resources: nil)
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

// Power source at measurement boundaries (AC / battery and charge). The
// stability report also samples ProcessInfo.isLowPowerModeEnabled per probe.
private func powerInfo() -> Report {
    guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
          let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else {
        return ["source": "unknown"]
    }
    for item in list {
        guard let raw = IOPSGetPowerSourceDescription(blob, item)?.takeUnretainedValue(),
              let desc = raw as? [String: Any] else { continue }
        let state = desc["Power Source State"] as? String ?? "unknown"
        var info: Report = ["source": state, "rawState": state]
        if let current = desc["Current Capacity"] as? Int, let maximum = desc["Max Capacity"] as? Int, maximum > 0 {
            info["batteryPercent"] = 100 * current / maximum
        }
        if let charging = desc["Is Charging"] as? Bool { info["charging"] = charging }
        return info
    }
    return ["source": "unknown"]
}

// Capture Mach and Metal memory separately. On unified memory hardware adding
// the two would count overlapping allocations twice. No formatting in the loop.
private struct Probe {
    let phase: String
    let sinceEntryNS: UInt64
    let completedFrames, metalBytes: Int
    let thermal = ProcessInfo.processInfo.thermalState
    let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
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
         "lowPowerMode":lowPower,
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

private func writeFrames(_ samples: [Sample], warmupByView: [Int: Int], to url: URL) throws {
    // Keep formatting and all file I/O outside both timed loops.
    var csv = "frame,segment,view,simulation_s,elapsed_ns,wall_ns,draw_ns,gpu_ms,process_cpu_ns"
    #if PROFILE
    csv += ",draw_calls,triangles,rain_particles,refit_triangles"
    #endif
    csv += ",view_warmup_frames\n"
    csv.reserveCapacity(samples.count * 96)
    for (i,s) in samples.enumerated() {
        csv += "\(i+1),\(s.segment),\(s.view),\(s.simulation),\(s.elapsedNS),\(s.wallNS),\(s.drawNS),\(s.gpuMS),\(s.cpuNS)"
        #if PROFILE
        let c = s.submitted
        csv += ",\(c.drawCalls),\(c.triangles),\(c.rainParticles),\(c.refitTriangles)"
        #endif
        csv += ",\(warmupByView[s.view] ?? 0)"
        csv += "\n"
    }
    try Data(csv.utf8).write(to: url, options: .atomic)
}

// Long-run thermal stability (P1 006). Minute buckets, first/last five minute
// comparisons with the slowest view, and the 1% Low before/after each sampled
// thermal or power-mode transition. All windows use the same nearest-rank
// definitions as the main report; 1% Low is null when a window has <100 frames.
private func stabilityReport(_ samples: [Sample], _ probes: [Probe], startNS: UInt64, entryNS: UInt64,
                             views: [Int], names: [String], warmups: [(UInt64, UInt64)] = []) -> Report {
    let totalNS = samples.last?.elapsedNS ?? 0
    let minuteNS: UInt64 = 60_000_000_000
    let minuteCount = max(1, Int((Double(totalNS) / Double(minuteNS)).rounded(.up)))
    let offsetNS = startNS > entryNS ? startNS - entryNS : 0
    // Sample elapsedNS and stability minutes use measured wall time, which
    // excludes per-view warm-up. Map probe wall time onto the same timeline.
    func measuredRel(_ rel: UInt64) -> UInt64 {
        var skipped: UInt64 = 0
        for (lo, hi) in warmups where rel > lo { skipped += min(rel, hi) - lo }
        return rel > skipped ? rel - skipped : 0
    }
    func thermalLabel(_ raw: Int) -> String {
        switch raw {
        case 0: return "nominal"
        case 1: return "fair"
        case 2: return "serious"
        case 3: return "critical"
        default: return "unknown"
        }
    }
    func probeRel(_ p: Probe) -> UInt64? {
        guard p.sinceEntryNS >= offsetNS else { return nil }
        return measuredRel(p.sinceEntryNS - offsetNS)
    }
    func probesBetween(_ start: UInt64, _ end: UInt64) -> [Probe] {
        probes.filter { p in
            guard let rel = probeRel(p) else { return false }
            return rel >= start && rel < end
        }
    }
    func compact(_ rows: [Sample]) -> Report {
        guard !rows.isEmpty else { return ["frames": 0] }
        let s = summarize(rows[...])
        let w = s["wallMs"] as? Report ?? [:]
        let g = s["gpuMs"] as? Report ?? [:]
        return ["frames": s["frames"]!, "seconds": s["wallSeconds"]!, "fps": s["fps"]!,
                "onePercentLowFps": s["onePercentLowFps"]!, "onePercentLowFrames": s["onePercentLowFrames"]!,
                "p50Ms": w["p50"] ?? NSNull(), "p95Ms": w["p95"] ?? NSNull(),
                "p99Ms": w["p99"] ?? NSNull(), "maxMs": w["max"] ?? NSNull(),
                "gpuMeanMs": g["mean"] ?? NSNull(), "overBudgetFrames": s["overBudgetFrames"]!]
    }
    func window(_ rows: [Sample], _ p: [Probe]) -> Report {
        var out = compact(rows)
        var perView = [Report]()
        var slowest: Report?
        for (index, view) in views.enumerated() {
            let picked = rows.filter { $0.view == view }
            guard !picked.isEmpty else { continue }
            var item = compact(picked)
            item["view"] = view
            item["name"] = index < names.count ? names[index] : ""
            perView.append(item)
            if slowest == nil || (item["fps"] as? Double ?? 0) < (slowest!["fps"] as? Double ?? 0) { slowest = item }
        }
        out["perView"] = perView
        out["slowestView"] = slowest ?? NSNull()
        let worstThermal = p.map(\.thermal.rawValue).max()
        out["thermalWorst"] = worstThermal.map(thermalLabel) ?? NSNull()
        out["thermalEnd"] = p.last.map { thermalLabel($0.thermal.rawValue) } ?? NSNull()
        out["lowPowerModeEnd"] = p.last.map(\.lowPower) ?? NSNull()
        return out
    }
    // Per-minute rows.
    var minutes = [Report]()
    for m in 0..<minuteCount {
        let lo = UInt64(m) * minuteNS, hi = lo + minuteNS
        let rows = samples.filter { $0.elapsedNS >= lo && $0.elapsedNS < hi }
        let p = probesBetween(lo, hi)
        var item = compact(rows)
        item["minute"] = m + 1
        item["thermalWorst"] = p.map(\.thermal.rawValue).max().map(thermalLabel) ?? NSNull()
        item["thermalEnd"] = p.last.map { thermalLabel($0.thermal.rawValue) } ?? NSNull()
        item["lowPowerMode"] = p.last.map(\.lowPower) ?? NSNull()
        item["residentPeakBytes"] = p.compactMap(\.residentPeak).max() ?? NSNull()
        item["physicalFootprintPeakBytes"] = p.compactMap(\.footprintPeak).max() ?? NSNull()
        item["metalPeakBytes"] = p.map(\.metalBytes).max() ?? NSNull()
        minutes.append(item)
    }
    let fiveNS: UInt64 = 300_000_000_000
    let firstRows = samples.filter { $0.elapsedNS < fiveNS }
    let lastStart = totalNS > fiveNS ? totalNS - fiveNS : 0
    let lastRows = samples.filter { $0.elapsedNS >= lastStart }
    let first = window(firstRows, probesBetween(0, fiveNS))
    let last = window(lastRows, probesBetween(lastStart, totalNS + 1))
    let overlap = totalNS < 2 * fiveNS
    // State transitions between minute buckets (thermal or low-power mode).
    struct State: Equatable { let thermal: String; let lowPower: Bool }
    var states = [State]()
    for item in minutes {
        let thermal = item["thermalWorst"] as? String ?? "unknown"
        let low = item["lowPowerMode"] as? Bool ?? false
        states.append(State(thermal: thermal, lowPower: low))
    }
    var transitions = [Report]()
    if states.count > 1 {
        for m in 1..<states.count where states[m] != states[m - 1] {
            let atNS = UInt64(m) * minuteNS
            let beforeStart = atNS > fiveNS ? atNS - fiveNS : 0
            let afterEnd = min(totalNS + 1, atNS + fiveNS)
            let before = samples.filter { $0.elapsedNS >= beforeStart && $0.elapsedNS < atNS }
            let after = samples.filter { $0.elapsedNS >= atNS && $0.elapsedNS < afterEnd }
            transitions.append([
                "minute": m + 1, "atSeconds": Double(atNS) / 1e9,
                "thermalFrom": states[m - 1].thermal, "thermalTo": states[m].thermal,
                "lowPowerFrom": states[m - 1].lowPower, "lowPowerTo": states[m].lowPower,
                "before": window(before, probesBetween(beforeStart, atNS)),
                "after": window(after, probesBetween(atNS, afterEnd))
            ])
        }
    }
    return ["enabled": true, "requestedSeconds": totalNS > 0 ? Double(totalNS) / 1e9 : 0,
            "minuteCount": minuteCount, "windowSeconds": 300,
            "power": ["start": powerInfo(), "end": powerInfo()],
            "lowPowerModeAtStart": probes.first?.lowPower ?? NSNull(),
            "lowPowerModeAtEnd": probes.last?.lowPower ?? NSNull(),
            "firstFiveMinutes": first, "lastFiveMinutes": last,
            "fiveMinuteWindowsOverlap": overlap,
            "transitions": transitions, "minutes": minutes,
            "method": "Minute buckets are [60m, 60m+60) s of measured wall time. First/last five minutes compare the slowest view by average FPS. Transitions compare the five measured minutes before and after the first minute whose sampled thermal/power state changes. 1% Low follows the main report and is null below 100 frames per window."]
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

    画质 \(n(result,"quality",0))，内部 \(n(result,"inputWidth",0)) × \(n(result,"inputHeight",0))，输出 \(n(result,"width",0)) × \(n(result,"height",0))。首机位前预热 \(n(result,"warmupSeconds",3)) 秒。\(window)

    每机位切镜预热：\(result["perViewWarmupEnabled"] as? Bool == true ? "开启（WARMUP_PER_VIEW=\(n(result,"warmupPerViewSeconds",2)) s，SETTLE_FRAMES=\(n(result,"settleFrames",0))），切镜帧不计入统计" : "未开启（仅首机位前预热；后续机位切镜后直接采样）")。切镜时间策略：\(result["snapKeepTime"] as? Bool == true ? "SNAP_KEEP_TIME=1，仅首次切镜设 TIME，后续保留运行中的模拟时钟" : "每个机位切镜重置 TIME（历史测量协议）")。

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
    if let stability = result["stability"] as? Report {
        let power = stability["power"] as? Report ?? [:]
        let pStart = power["start"] as? Report ?? [:], pEnd = power["end"] as? Report ?? [:]
        func windowRow(_ title: String, _ w: Report) -> String {
            let slow = w["slowestView"] as? Report
            let slowText = slow.map { s in
                let view = (s["view"] as? NSNumber)?.stringValue ?? "?"
                return view + " " + ((s["name"] as? String) ?? "")
            } ?? "—"
            let low = w["onePercentLowFps"] as? NSNumber
            let lowText = low.map { String(format: "%.2f", $0.doubleValue) } ?? "未测量"
            return "| \(title) | \(n(w,"frames",0)) | \(n(w,"seconds",1)) | \(n(w,"fps")) | \(lowText) | \(n(w,"p95Ms")) | \(n(w,"p99Ms")) | \(slowText) | \(w["thermalWorst"] as? String ?? "—") |"
        }
        page += """

        ## 持续运行与热稳定

        启用 `STABILITY=1`。实测 \(n(stability,"requestedSeconds",1)) 秒，共 \(n(stability,"minuteCount",0)) 个分钟桶，每桶 60 秒墙钟。电源 \(label(pStart,"source")) → \(label(pEnd,"source"))；低电量模式 \(stability["lowPowerModeAtStart"] ?? "—") → \(stability["lowPowerModeAtEnd"] ?? "—")。开头与末尾各五分钟\(stability["fiveMinuteWindowsOverlap"] as? Bool == true ? "有重叠" : "不重叠")。

        | 窗口 | 帧数 | 秒 | FPS | 1% Low FPS | P95 ms | P99 ms | 最慢机位 | 最热采样 |
        |---|---:|---:|---:|---:|---:|---:|---|---|
        \(windowRow("开头 5 分钟", stability["firstFiveMinutes"] as? Report ?? [:]))

        \(windowRow("末尾 5 分钟", stability["lastFiveMinutes"] as? Report ?? [:]))

        """
        if let transitions = stability["transitions"] as? [Report], !transitions.isEmpty {
            page += "### 热状态/电源模式变化前后\n\n| 分钟 | 时刻 s | 变化 | 变化前 1% Low | 变化后 1% Low | 前 FPS | 后 FPS | 前帧数 | 后帧数 |\n|---:|---:|---|---:|---:|---:|---:|---:|---:|\n"
            for t in transitions {
                let before = t["before"] as? Report ?? [:], after = t["after"] as? Report ?? [:]
                func low(_ w: Report) -> String {
                    guard let v = w["onePercentLowFps"] as? NSNumber else { return "未测量" }
                    return String(format: "%.2f", v.doubleValue)
                }
                let change = "\(t["thermalFrom"] ?? "—") → \(t["thermalTo"] ?? "—")" + ((t["lowPowerFrom"] as? Bool) != (t["lowPowerTo"] as? Bool) ? "；低电量 \(t["lowPowerFrom"] ?? "—") → \(t["lowPowerTo"] ?? "—")" : "")
                page += "| \(n(t,"minute",0)) | \(n(t,"atSeconds",0)) | \(change) | \(low(before)) | \(low(after)) | \(n(before,"fps")) | \(n(after,"fps")) | \(n(before,"frames",0)) | \(n(after,"frames",0)) |\n"
            }
            page += "\n"
        } else {
            page += "采样期间热状态与低电量模式未发生变化；所有分钟行见下方逐分钟表与 perf.json。\n\n"
        }
        page += "### 逐分钟\n\n| 分钟 | 帧数 | FPS | P95 ms | P99 ms | GPU 均值 ms | 热状态 | 低电量 | 常驻峰值 MiB | 物理峰值 MiB | Metal 峰值 MiB |\n|---:|---:|---:|---:|---:|---:|---|---:|---:|---:|---:|\n"
        for m in stability["minutes"] as? [Report] ?? [] {
            page += "| \(n(m,"minute",0)) | \(n(m,"frames",0)) | \(n(m,"fps")) | \(n(m,"p95Ms")) | \(n(m,"p99Ms")) | \(n(m,"gpuMeanMs")) | \(m["thermalWorst"] as? String ?? "—") | \(m["lowPowerMode"] as? Bool == true ? "是" : "否") | \(n(m,"residentPeakBytes",1,divisor:1048576)) | \(n(m,"physicalFootprintPeakBytes",1,divisor:1048576)) | \(n(m,"metalPeakBytes",1,divisor:1048576)) |\n"
        }
        page += "\n分钟桶内帧数不足 100 时该分钟不计算 1% Low；首末分钟可能不足 60 秒。记忆与 Metal 采样约每秒一次，可能漏掉短时峰值。\n"
    }
    return page + "\n控制台错误、资源加载失败与视觉回归由独立检查记录，本工具未测量这些项目。\n\n[完整数据](perf.json) · [逐帧记录](frames.csv) · [元数据](meta.json)\n"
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
        let metaURL = output.appendingPathComponent("meta.json")
        let stamp = try Stamp.read(root, expected:options.expected)
        let fm = FileManager.default
        guard ![json,csv,markdown,metaURL].contains(where:{ fm.fileExists(atPath:$0.path) }) else {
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
        var timeInitialised = false
        func snap(_ view: Int) throws {
            guard p.action("snap",view-1) else { throw Failure("Cannot select view \(view)") }
            // SNAP_KEEP_TIME keeps the running simulation clock after the first
            // cut, matching interactive Game view switches; otherwise TIME is
            // reset at every cut as in the historical measurement protocol.
            if !options.snapKeepTime || !timeInitialised {
                p.setTime(options.time)
                timeInitialised = true
            }
        }
        var firstDrawStart: UInt64 = 0, firstDrawEnd: UInt64 = 0, firstGPU = 0.0
        var viewWarmupFrames = [Int]()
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

        // Measured intervals exclude per-view warm-up: after a warm-up the
        // interval boundary and CPU clock are reset, so the first measured
        // frame is not charged for settle frames and each view's wall quota
        // counts only measured frames. Samples' elapsedNS is cumulative
        // measured wall time (the same timeline visual-check recomputes).
        sample("measuredStart")
        let startCPU = cpu(), start = wall()
        var previous = start, previousCPU = startCPU
        var measuredNS: UInt64 = 0
        var warmupSpans = [(UInt64, UInt64)]()
        var nextProbe = start + 1_000_000_000
        for (i,view) in options.views.enumerated() {
            let first = samples.count
            let quota = options.frames/count + (i < options.frames%count ? 1 : 0)
            try snap(view)
            // Per-view warm-up after the cut. Excluded from samples, frames.csv
            // and every statistic; the count is recorded for the segment.
            var perViewWarm = 0
            if options.warmupPerView > 0 || options.settleFrames > 0 {
                let warmStart = wall()
                repeat {
                    try autoreleasepool {
                        p.advance(advance)
                        _ = try render()
                    }
                    perViewWarm += 1
                } while perViewWarm < options.settleFrames ||
                        Double(wall() - warmStart) < options.warmupPerView * 1e9
                let warmEnd = wall()
                warmupSpans.append((warmStart - start, warmEnd - start))
                previous = warmEnd
                previousCPU = cpu()
            }
            viewWarmupFrames.append(perViewWarm)
            let segmentStart = previous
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
                let wallNS = now - previous
                measuredNS += wallNS
                samples.append(Sample(segment:i+1,view:view,simulation:p.time,elapsedNS:measuredNS,
                                      wallNS:wallNS,drawNS:drawNS,cpuNS:nowCPU-previousCPU,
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
        guard measuredNS > 0 else { throw Failure("No measured frames") }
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
                "warmupFrames":viewWarmupFrames[i],
                "position":[eye.x,eye.y,eye.z], "yaw":camera.yaw, "pitch":camera.pitch,
                "roll":camera.roll, "zoom":camera.zoom, "verticalFovDegrees":2*atan(1/tangent)*180/Float.pi,
                "summary":summarize(samples[first..<ends[i]])
            ]
            segments.append(segment)
        }
        let names = options.views.map { world.config.locations[$0-1].name }
        let stability: Report? = options.stability
            ? stabilityReport(samples, probes, startNS: start, entryNS: entry, views: options.views,
                              names: names, warmups: warmupSpans)
            : nil
        let scene = MeasureMeta.scene(root, stamp: MeasureMeta.stamp(root))
        let features = MeasureMeta.features()
        let weather: Report = ["rain": options.rain, "wind": options.wind,
                               "windAngle": p.settings.windAngle, "daylight": options.daylight,
                               "lamplight": options.light, "exposure": options.exposure,
                               "hour": p.settings.hour, "clouds": p.settings.clouds,
                               "swell": p.settings.swell, "mist": p.settings.mist]
        let meta: Report = [
            "schema": MeasureMeta.schema, "tool": "perf-check", "toolVersion": 1,
            "created": created, "build": stamp.id,
            "buildSource": stamp.source ?? "unknown",
            "buildInputs": ["count": stamp.inputs?.count ?? 0],
            "scene": scene, "resources": root.path,
            "host": hardware, "measurement": [
                "outputWidth": target.width, "outputHeight": target.height,
                "inputWidth": input.width, "inputHeight": input.height,
                "scale": options.scale, "quality": options.level,
                "targetFPS": NSNull(), "mode": options.frames > 0 ? "fixedFrames" : "wallClock",
                "warmupSeconds": options.warmup, "requestedSeconds": options.frames > 0 ? NSNull() : options.duration,
                "weather": weather, "lightning": false, "features": features,
                "stability": ["enabled": options.stability, "requestedDurationSeconds": options.duration],
                "snapKeepTime": options.snapKeepTime,
                "timePolicy": options.snapKeepTime ? "keep-simulation-time-across-cuts" : "reset-to-initial-time-each-cut",
                "renderer": "offscreen-sync", "clock": "CLOCK_UPTIME_RAW"
            ] as Report
        ]
        let warmupExcludedNS = warmupSpans.reduce(UInt64(0)) { $0 + ($1.1 - $1.0) }
        let interViewGapNS = (previous - start) > measuredNS + warmupExcludedNS
            ? (previous - start) - measuredNS - warmupExcludedNS : 0
        var report: Report = [
            "created":created, "build":stamp.id, "source":stamp.source ?? "unknown",
            "rendererVariant":variant, "resources":root.path, "shaderSHA256":shaderID, "routeSHA256":routeID,
            "startup":startup, "telemetry":health, "profileEnabled":Submission.enabled,
            "sceneTriangles":world.config.ni/3, "markdown":"perf.md",
            "device":hardware, "width":target.width, "height":target.height, "quality":options.level,
            "inputWidth":input.width, "inputHeight":input.height, "scale":options.scale,
            "views":options.views, "segments":segments, "warmupFrames":warmFrames,
            "warmupSeconds":warmSeconds, "requestedWarmupSeconds":options.warmup,
            "warmupPerViewSeconds":options.warmupPerView, "settleFrames":options.settleFrames,
            "viewWarmupFrames":viewWarmupFrames,
            "perViewWarmupEnabled":options.warmupPerView > 0 || options.settleFrames > 0,
            "mode":options.frames > 0 ? "fixedFrames" : "wallClock",
            "requestedFrames":options.frames, "requestedSeconds":options.frames > 0 ? 0 : options.duration,
            "durationAtLeast30s":measuredNS >= 30_000_000_000,
            "measuredWallSeconds":Double(measuredNS)/1e9,
            "warmupExcludedSeconds":Double(warmupExcludedNS)/1e9,
            "interViewGapSeconds":Double(interViewGapNS)/1e9,
            "snapKeepTime":options.snapKeepTime,
            "timePolicy":options.snapKeepTime ? "keep-simulation-time-across-cuts" : "reset-to-initial-time-each-cut",
            "settings":["dt":options.dt, "initialTime":options.time, "freeze":options.freeze, "snapKeepTime":options.snapKeepTime,
                        "rain":options.rain, "wind":options.wind, "daylight":options.daylight,
                        "lamplight":options.light, "exposure":options.exposure, "lightning":false] as Report,
            "summary":summary, "raw":"frames.csv", "meta":"meta.json",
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
                "perViewWarmup":options.warmupPerView > 0 || options.settleFrames > 0
                    ? "After every snap(view), frames are advanced and rendered for at least WARMUP_PER_VIEW seconds and SETTLE_FRAMES frames; those frames are excluded from samples, frames.csv and all statistics. The measured interval boundary and CPU clock are reset after warm-up, so warm-up wall time is not charged to the first measured frame and does not consume the per-view DURATION quota; sample elapsedNS is cumulative measured wall time"
                    : "Disabled (WARMUP_PER_VIEW=0, SETTLE_FRAMES=0). Only the global WARMUP before the first view is excluded, so later views start cold after their cut; pass WARMUP_PER_VIEW or SETTLE_FRAMES to exclude settle frames per view",
                "elapsedNS":"Cumulative sum of measured wall_ns; per-view warm-up gaps are excluded so elapsedNS always equals the running sum of wall_ns",
                "clock":options.snapKeepTime
                    ? "SNAP_KEEP_TIME=1 sets TIME only before the first view; later cuts keep the running simulation clock (like interactive Game view switches). Simulation advances by DT before each draw unless frozen"
                    : "TIME resets to the initial time on each cut. Simulation advances by DT before each draw unless frozen. Draw DT remains positive",
                "dimensions":"Input from live render attachments. Output from the private BGRA8 target. No browser or Retina multiplier"
            ]
        ]
        if let stability { report["stability"] = stability }
        let data = try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes])
        let page = try performancePage(report)
        var warmupByView = [Int: Int]()
        for (i, view) in options.views.enumerated() { warmupByView[view] = viewWarmupFrames[i] }
        try writeFrames(samples,warmupByView:warmupByView,to:csv)
        try page.write(to:markdown,atomically:true,encoding:.utf8)
        try MeasureMeta.write(meta,to:metaURL)
        try data.write(to:json,options:.atomic)
        print("Input", input.width, input.height, "output", target.width, target.height, "quality", options.level)
        print(String(decoding:try JSONSerialization.data(withJSONObject:summary,options:.sortedKeys),as:UTF8.self))
        print("Saved",json.path,csv.path,markdown.path,metaURL.path)
    }

    static func main() {
        do { try run() }
        catch {
            FileHandle.standardError.write(Data("perf-check: \(error)\n".utf8))
            exit(1)
        }
    }
}
