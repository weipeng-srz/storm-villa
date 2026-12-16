// 032 acceptance tool: MetalFX temporal vs spatial upscaling A/B at the same
// internal size. It measures whole-frame GPU cost, slow-pan sharpness and
// trailing/ghosting against a native (scale=1) reference, and reports the
// decision gate (cost delta <= 10%, no obvious ghosting, sharpness gain).
//
// Build (from repository root; CLT only):
//   swiftc -O -swift-version 5 -target arm64-apple-macos14.0 \
//     -module-cache-path .mac-build/modules \
//     mac/Sources/{World,AssetCatalog,Forest,ForestPanels,ForestStill,Rest,Navigation,Player,Rain,Renderer,StillView,Visibility,Upscaler}.swift \
//     mac/Tools/temporal-check.swift -o .mac-build/temporal-check
//
// Measure each mode in its own process for clean GPU cost:
//   .mac-build/temporal-check measure <Resources> /tmp/t32/native  --mode native  --scenario pan
//   .mac-build/temporal-check measure <Resources> /tmp/t32/spatial --mode spatial --scenario pan
//   .mac-build/temporal-check measure <Resources> /tmp/t32/temporal --mode temporal --scenario pan
//   .mac-build/temporal-check compare /tmp/t32/native /tmp/t32/spatial /tmp/t32/temporal
// Optional: --scenario dynamic (fixed camera, wind/rain/water), --w 1920 --h 1080
// --scale 0.6667 --frames 36 --warm 20 --view 1 --pan 0.0021 (rad/frame).
import Foundation
import Metal
import AppKit
import ImageIO
import simd

typealias V4 = SIMD4<Float>

struct TCError: Error, CustomStringConvertible { let description: String; init(_ d: String) { description = d } }
func tcCheck<T>(_ v: T?, _ what: String) throws -> T { guard let v else { throw TCError("Missing " + what) }; return v }
func fin(_ x: Float) -> Float { x.isFinite ? x : 0 }
func fin(_ x: Double) -> Double { x.isFinite ? x : 0 }

func savePNG(_ bytes: [UInt8], width: Int, height: Int, to url: URL) throws {
    guard bytes.count == width * height * 4 else { throw TCError("PNG byte count") }
    let source = try tcCheck(CGDataProvider(data: Data(bytes) as CFData), "pixel data")
    let space = try tcCheck(CGColorSpace(name: CGColorSpace.sRGB), "sRGB")
    let info = CGBitmapInfo.byteOrder32Little.union(.init(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue))
    let cg = try tcCheck(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                 bytesPerRow: width * 4, space: space, bitmapInfo: info,
                                 provider: source, decode: nil, shouldInterpolate: false, intent: .defaultIntent), "CGImage")
    let data = try tcCheck(NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]), "PNG encode")
    try data.write(to: url, options: .atomic)
}

func blitBytes(_ tex: MTLTexture, _ queue: MTLCommandQueue) throws -> [UInt8] {
    let w = tex.width, h = tex.height, row = w * 4
    guard let buf = tex.device.makeBuffer(length: row * h, options: .storageModeShared),
          let cmd = queue.makeCommandBuffer(), let blit = cmd.makeBlitCommandEncoder() else {
        throw TCError("readback setup")
    }
    blit.copy(from: tex, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(),
              sourceSize: MTLSize(width: w, height: h, depth: 1), to: buf,
              destinationOffset: 0, destinationBytesPerRow: row, destinationBytesPerImage: row * h)
    blit.endEncoding(); cmd.commit(); cmd.waitUntilCompleted()
    if let e = cmd.error { throw TCError("readback: \(e)") }
    let p = buf.contents().bindMemory(to: UInt8.self, capacity: row * h)
    return Array(UnsafeBufferPointer(start: p, count: row * h))
}

struct MeasureOptions {
    let resources: URL, out: URL
    let mode: String, scenario: String, view: Int
    let width, height, frames, warm: Int
    let scale: Float, pan: Float
    let build: String
    init(_ args: [String]) throws {
        guard args.count >= 2 else { throw TCError("measure <Resources> <output-dir> --mode native|spatial|temporal") }
        resources = URL(fileURLWithPath: args[0]).standardizedFileURL
        out = URL(fileURLWithPath: args[1]).standardizedFileURL
        var mode = "spatial", scenario = "pan", view = 1
        var width = 1920, height = 1080, frames = 36, warm = 20
        var scale: Float = 2.0 / 3.0
        var pan: Float = 0.0021
        var i = 2
        while i < args.count {
            guard i + 1 < args.count else { throw TCError("Missing value for \(args[i])") }
            let value = args[i + 1]
            switch args[i] {
            case "--mode": mode = value
            case "--scenario": scenario = value
            case "--view": view = Int(value) ?? -1
            case "--w": width = Int(value) ?? -1
            case "--h": height = Int(value) ?? -1
            case "--frames": frames = Int(value) ?? -1
            case "--warm": warm = Int(value) ?? -1
            case "--scale": scale = Float(value) ?? -1
            case "--pan": pan = Float(value) ?? -1
            default: throw TCError("Unknown option \(args[i])")
            }
            i += 2
        }
        guard ["native", "spatial", "temporal"].contains(mode) else { throw TCError("Invalid --mode \(mode)") }
        guard ["pan", "dynamic"].contains(scenario) else { throw TCError("Invalid --scenario \(scenario)") }
        guard (1...64).contains(view), width >= 320, height >= 180, frames >= 4, warm >= 2,
              (0.5...1).contains(scale), pan.isFinite, pan > 0 else { throw TCError("Invalid measure options") }
        if mode != "native" { guard scale < 1 else { throw TCError("\(mode) requires --scale < 1") } }
        self.mode = mode; self.scenario = scenario; self.view = view
        self.width = width; self.height = height; self.frames = frames; self.warm = warm
        self.scale = mode == "native" ? 1 : scale; self.pan = pan
        let bp = resources.appendingPathComponent("build.json")
        if let d = try? Data(contentsOf: bp), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
           let id = o["id"] as? String { build = id } else { build = "development" }
    }
}

let shaderNames = ["Shared", "Botany", "Gallery", "House", "Kitchen", "Clouds", "Surfaces", "Paving",
                   "Water", "Ocean", "Rain", "Droplets", "Cove", "Pipeline", "Reflections", "Light",
                   "Transport", "Glazing", "Film"]
func loadShader(_ resources: URL) throws -> String {
    let env = ProcessInfo.processInfo.environment
    let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    func concat(_ dir: URL) throws -> String {
        try shaderNames.map { try String(contentsOf: dir.appendingPathComponent($0 + ".metal"), encoding: .utf8) }.joined(separator: "\n")
    }
    if let explicit = env["MV_SHADER_DIR"], !explicit.isEmpty { return try concat(URL(fileURLWithPath: explicit)) }
    let repo = cwd.appendingPathComponent("mac/Shaders")
    if FileManager.default.fileExists(atPath: repo.appendingPathComponent("Pipeline.metal").path) { return try concat(repo) }
    return try String(contentsOf: resources.appendingPathComponent("lighting.metal"), encoding: .utf8)
}

func measure(_ o: MeasureOptions) throws {
    try FileManager.default.createDirectory(at: o.out, withIntermediateDirectories: true)
    let framesDir = o.out.appendingPathComponent("frames")
    try FileManager.default.createDirectory(at: framesDir, withIntermediateDirectories: true)
    guard let gpu = MTLCreateSystemDefaultDevice() else { throw TCError("No Metal device") }
    let source = try loadShader(o.resources)
    let world = try World(gpu, path: o.resources)
    let mode: Upscaler.Mode = o.mode == "temporal" ? .temporal : .spatial
    let renderer = try Renderer(world, source: source, upscaleMode: mode, motionDebug: false)
    if o.mode != "native" {
        guard renderer.supportsMetalFX, renderer.upscaleMode == mode else {
            throw TCError("Requested \(o.mode) upscaling is unavailable (effective \(renderer.upscaleMode)); use CAPE_UPSCALER/spatial fallback")
        }
    } else {
        guard renderer.upscaleMode == .spatial else { throw TCError("native mode must not enable temporal upscaling") }
    }
    let player = try Player(at: o.resources)
    player.settings = GameOptions()
    player.settings.quality = Int(ProcessInfo.processInfo.environment["LEVEL"] ?? "") ?? 0
    player.settings.renderScale = o.scale
    player.settings.dynamicScale = false
    player.settings.rain = 1
    player.settings.wind = 0.92
    player.settings.swell = 1
    player.settings.lightning = false
    player.settings.inertia = 0
    player.setTime(4.735)
    guard player.action("snap", o.view - 1) else { throw TCError("Invalid view \(o.view)") }
    player.advance(0)
    let dst = try texture(gpu, o.width, o.height, .bgra8Unorm, "temporal-check target",
                          usage: [.shaderRead, .shaderWrite], shared: false)
    let dt: Float = 1.0 / 30
    var gpuMs: [Double] = []
    var yaw: [Float] = [], pos: [[Float]] = [], times: [Float] = []
    let total = o.warm + o.frames
    for i in 0..<total {
        if o.scenario == "pan" {
            player.input.pan = o.pan / max(0.05, player.camera.zoom)
        }
        player.advance(dt)
        let ms = try renderer.draw(player, dt, to: dst, sync: true)
        if i >= o.warm {
            gpuMs.append(ms)
            let c = player.camera
            yaw.append(c.yaw)
            pos.append([c.position.x, c.position.y, c.position.z])
            times.append(player.time)
            let bytes = try blitBytes(dst, world.queue)
            let idx = i - o.warm + 1
            try savePNG(bytes, width: o.width, height: o.height,
                        to: framesDir.appendingPathComponent(String(format: "frame-%03d.png", idx)))
        }
    }
    let sorted = gpuMs.sorted()
    let mean = gpuMs.reduce(0, +) / Double(gpuMs.count)
    let median = sorted[sorted.count / 2]
    let p95 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
    let info: [String: Any] = [
        "tool": "temporal-check", "mode": o.mode, "scenario": o.scenario, "view": o.view,
        "width": o.width, "height": o.height,
        "inputWidth": Int((Float(o.width) * o.scale).rounded()),
        "inputHeight": Int((Float(o.height) * o.scale).rounded()),
        "scale": o.scale, "frames": o.frames, "warm": o.warm, "dt": dt, "panRadPerFrame": o.pan,
        "quality": player.settings.quality, "build": o.build, "gpu": gpu.name,
        "effectiveUpscaler": renderer.upscaleMode == .temporal ? "temporal" : (o.mode == "native" ? "none" : "spatial"),
        "gpuMs": gpuMs.map { fin($0) }, "gpuMeanMs": fin(mean), "gpuMedianMs": fin(median), "gpuP95Ms": fin(p95),
        "yaw": yaw.map { fin($0) }, "position": pos, "simulationTime": times.map { fin($0) },
        "created": ISO8601DateFormatter().string(from: Date())
    ]
    let data = try JSONSerialization.data(withJSONObject: info, options: [.prettyPrinted, .sortedKeys])
    try data.write(to: o.out.appendingPathComponent("measure.json"), options: .atomic)
    print(String(format: "measured %@ %@ %dx%d scale=%.4f input=%dx%d  GPU mean %.3f ms median %.3f p95 %.3f ms",
                 o.mode, o.scenario, o.width, o.height, o.scale,
                 Int((Float(o.width) * o.scale).rounded()), Int((Float(o.height) * o.scale).rounded()),
                 mean, median, p95))
}

// MARK: - Image comparison

struct Frame {
    let w, h: Int
    let rgb: [UInt8]
    let y: [Float]
    init(_ url: URL) throws {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil),
              cg.width >= 16, cg.height >= 16 else { throw TCError("Cannot decode \(url.path)") }
        let w = cg.width, h = cg.height
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        rgba.withUnsafeMutableBytes { raw in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        var y = [Float](repeating: 0, count: w * h)
        for i in y.indices {
            y[i] = 0.2126 * Float(rgba[4 * i]) + 0.7152 * Float(rgba[4 * i + 1]) + 0.0722 * Float(rgba[4 * i + 2])
        }
        self.w = w; self.h = h; self.rgb = rgba; self.y = y
    }
    func gradient(_ i: Int) -> Double {
        let dx = Double(y[i + 1] - y[i - 1]), dy = Double(y[i + w] - y[i - w])
        return sqrt(dx * dx + dy * dy)
    }
    func detail(_ i: Int) -> Double {
        Double(abs(y[i] - 0.25 * (y[i + 1] + y[i - 1] + y[i + w] + y[i - w])))
    }
}

struct FrameMetrics {
    var maeY = 0.0, maeRGB = 0.0, ssim = 0.0
    var edgeRatio = 0.0, highRatio = 0.0, edgeWidth = 0.0
    var motionMAE = 0.0, lag = 0.0, motionPixels = 0
    var edgePixels = 0
}

func compareFrame(_ ref: Frame, _ test: Frame, _ refPrev: Frame?) throws -> FrameMetrics {
    guard ref.w == test.w, ref.h == test.h else { throw TCError("Frame size mismatch") }
    let w = ref.w, h = ref.h, n = Double(w * h)
    var m = FrameMetrics()
    var errY = 0.0, errRGB = 0.0, ssim = 0.0, delta = 0.0
    var edgeRef = 0.0, edgeTest = 0.0, detailRef = 0.0, detailTest = 0.0
    var motionErr = 0.0, motionN = 0.0, lagNum = 0.0, lagDen = 0.0
    var edgePixels = 0
    for by in stride(from: 0, to: h, by: 32) {
        for bx in stride(from: 0, to: w, by: 32) {
            let bottom = min(by + 32, h), right = min(bx + 32, w)
            for y0 in stride(from: by, to: bottom, by: 8) {
                for x0 in stride(from: bx, to: right, by: 8) {
                    let x1 = min(x0 + 8, right), y1 = min(y0 + 8, bottom)
                    var a = 0.0, b = 0.0, aa = 0.0, bb = 0.0, ab = 0.0
                    for y in y0..<y1 {
                        for x in x0..<x1 {
                            let i = y * w + x
                            let u = Double(ref.y[i]), v = Double(test.y[i])
                            a += u; b += v; aa += u * u; bb += v * v; ab += u * v
                            let d = abs(u - v)
                            errY += d
                            for k in 0..<3 { errRGB += abs(Double(ref.rgb[4 * i + k]) - Double(test.rgb[4 * i + k])) }
                            if x == 0 || y == 0 || x == w - 1 || y == h - 1 { continue }
                            let g = ref.gradient(i)
                            if g >= 30 {
                                edgeRef += g; edgeTest += Double(test.gradient(i)); edgePixels += 1
                            }
                            detailRef += ref.detail(i); detailTest += test.detail(i)
                            if let prev = refPrev {
                                let d0 = u - Double(prev.y[i])
                                let e = v - u
                                if abs(d0) > 6 {
                                    motionErr += abs(e); motionN += 1
                                    lagNum += e * d0; lagDen += d0 * d0
                                }
                            }
                        }
                    }
                    let count = Double((x1 - x0) * (y1 - y0))
                    delta += b - a
                    a /= count; b /= count
                    let lum = (2 * a * b + 6.5025) / (a * a + b * b + 6.5025)
                    let contrast = (2 * (ab / count - a * b) + 58.5225) / ((aa + bb) / count - a * a - b * b + 58.5225)
                    ssim += count * lum * contrast
                }
            }
        }
    }
    m.maeY = errY / n; m.maeRGB = errRGB / (3 * n); m.ssim = ssim / n
    m.edgeRatio = edgeTest / max(1, edgeRef)
    m.highRatio = detailTest / max(1, detailRef)
    m.edgePixels = edgePixels
    m.motionPixels = Int(motionN)
    m.motionMAE = motionN > 0 ? motionErr / motionN : 0
    m.lag = lagDen > 0 ? lagNum / lagDen : 0
    m.edgeWidth = edgeRef / max(1.0, Double(edgePixels))
    _ = delta
    return m
}

struct ModeSummary {
    let dir: URL
    let meta: [String: Any]
    let mode: String
    let gpuMean: Double, gpuMedian: Double, gpuP95: Double
    let maeY: Double, maeRGB: Double, ssim: Double
    let edgeRatio: Double, highRatio: Double
    let motionMAE: Double, lag: Double
}

func loadMeta(_ dir: URL) throws -> [String: Any] {
    let data = try Data(contentsOf: dir.appendingPathComponent("measure.json"))
    guard let o = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw TCError("Bad measure.json in \(dir.path)") }
    return o
}

func compare(_ nativeDir: URL, _ spatialDir: URL, _ temporalDir: URL, _ outDir: URL) throws {
    let nM = try loadMeta(nativeDir), sM = try loadMeta(spatialDir), tM = try loadMeta(temporalDir)
    guard let nW = nM["width"] as? Int, let nH = nM["height"] as? Int,
          sM["width"] as? Int == nW, sM["height"] as? Int == nH,
          tM["width"] as? Int == nW, tM["height"] as? Int == nH else { throw TCError("Output sizes differ") }
    let frames = try tcCheck(nM["frames"] as? Int, "frames")
    guard sM["frames"] as? Int == frames, tM["frames"] as? Int == frames else { throw TCError("Frame counts differ") }
    guard nM["scenario"] as? String == sM["scenario"] as? String, nM["scenario"] as? String == tM["scenario"] as? String,
          nM["view"] as? Int == sM["view"] as? Int, nM["view"] as? Int == tM["view"] as? Int else {
        throw TCError("Scenario or view differs between runs")
    }
    guard let sScale = sM["scale"] as? Double, let tScale = tM["scale"] as? Double,
          abs(sScale - tScale) < 1e-9, sScale < 1 else { throw TCError("Scaled modes must share the same internal scale < 1") }
    guard let sInW = sM["inputWidth"] as? Int, let tInW = tM["inputWidth"] as? Int,
          let sInH = sM["inputHeight"] as? Int, let tInH = tM["inputHeight"] as? Int,
          sInW == tInW, sInH == tInH else {
        throw TCError("Internal input sizes differ")
    }
    if let ny = nM["yaw"] as? [Double], let sy = sM["yaw"] as? [Double], let ty = tM["yaw"] as? [Double] {
        guard ny.count == frames, sy.count == frames, ty.count == frames else { throw TCError("Camera sequence length") }
        for i in 0..<frames where abs(ny[i] - sy[i]) > 1e-4 || abs(ny[i] - ty[i]) > 1e-4 {
            throw TCError("Camera path differs at frame \(i + 1); rerun the three modes with identical options")
        }
    }
    try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    var accum: [String: [FrameMetrics]] = ["spatial": [], "temporal": []]
    var prevNative: Frame?
    for i in 1...frames {
        let name = String(format: "frame-%03d.png", i)
        let n = try Frame(nativeDir.appendingPathComponent("frames").appendingPathComponent(name))
        let s = try Frame(spatialDir.appendingPathComponent("frames").appendingPathComponent(name))
        let t = try Frame(temporalDir.appendingPathComponent("frames").appendingPathComponent(name))
        accum["spatial"]!.append(try compareFrame(n, s, prevNative))
        accum["temporal"]!.append(try compareFrame(n, t, prevNative))
        prevNative = n
    }
    func avg(_ key: String, _ f: (FrameMetrics) -> Double) -> Double {
        let v = accum[key]!; return v.isEmpty ? 0 : v.map(f).reduce(0, +) / Double(v.count)
    }
    func sum(_ key: String, _ f: (FrameMetrics) -> Double) -> Double { accum[key]!.map(f).reduce(0, +) }
    func summary(_ key: String, _ dir: URL, _ meta: [String: Any]) -> ModeSummary {
        ModeSummary(dir: dir, meta: meta, mode: key,
                    gpuMean: meta["gpuMeanMs"] as? Double ?? 0,
                    gpuMedian: meta["gpuMedianMs"] as? Double ?? 0,
                    gpuP95: meta["gpuP95Ms"] as? Double ?? 0,
                    maeY: avg(key) { $0.maeY }, maeRGB: avg(key) { $0.maeRGB }, ssim: avg(key) { $0.ssim },
                    edgeRatio: sum(key) { $0.edgeRatio }, highRatio: sum(key) { $0.highRatio },
                    motionMAE: sum(key) { $0.motionMAE * Double($0.motionPixels) } / max(1, sum(key) { Double($0.motionPixels) }),
                    lag: sum(key) { $0.lag * Double($0.motionPixels) } / max(1, sum(key) { Double($0.motionPixels) }))
    }
    let nativeGPUM = nM["gpuMeanMs"] as? Double ?? 0
    let spatial = summary("spatial", spatialDir, sM)
    let temporal = summary("temporal", temporalDir, tM)
    let costDelta = temporal.gpuMean - spatial.gpuMean
    let costPct = spatial.gpuMean > 0 ? costDelta / spatial.gpuMean * 100 : 0
    let sharpGain = spatial.highRatio > 0 ? (temporal.highRatio / spatial.highRatio - 1) * 100 : 0
    let edgeGain = spatial.edgeRatio > 0 ? (temporal.edgeRatio / spatial.edgeRatio - 1) * 100 : 0
    let ghostDelta = spatial.motionMAE > 0 ? (temporal.motionMAE / spatial.motionMAE - 1) * 100 : 0
    let lagDelta = temporal.lag - spatial.lag
    let costPass = costPct <= 10 || costDelta <= 2.5
    let sharpPass = sharpGain >= 10 || edgeGain >= 5
    let ghostPass = ghostDelta <= 10 && abs(temporal.lag) <= max(0.20, abs(spatial.lag) + 0.10)
    let spatialDict: [String: Any] = ["mode": "spatial",
        "gpuMeanMs": fin(spatial.gpuMean), "gpuMedianMs": fin(spatial.gpuMedian), "gpuP95Ms": fin(spatial.gpuP95),
        "maeY": fin(spatial.maeY), "maeRGB": fin(spatial.maeRGB), "ssim": fin(spatial.ssim),
        "edgeRatioVsNative": fin(spatial.edgeRatio), "highFreqRatioVsNative": fin(spatial.highRatio),
        "motionMAE": fin(spatial.motionMAE), "lagCoefficient": fin(spatial.lag)]
    let temporalDict: [String: Any] = ["mode": "temporal",
        "gpuMeanMs": fin(temporal.gpuMean), "gpuMedianMs": fin(temporal.gpuMedian), "gpuP95Ms": fin(temporal.gpuP95),
        "maeY": fin(temporal.maeY), "maeRGB": fin(temporal.maeRGB), "ssim": fin(temporal.ssim),
        "edgeRatioVsNative": fin(temporal.edgeRatio), "highFreqRatioVsNative": fin(temporal.highRatio),
        "motionMAE": fin(temporal.motionMAE), "lagCoefficient": fin(temporal.lag)]
    let report: [String: Any] = [
        "tool": "temporal-check", "scenario": nM["scenario"] ?? "", "view": nM["view"] ?? 0,
        "width": nW, "height": nH, "inputWidth": sInW, "inputHeight": sInH,
        "frames": frames, "scale": sScale,
        "nativeGPUMeanMs": fin(nativeGPUM),
        "spatial": spatialDict,
        "temporal": temporalDict,
        "delta": ["gpuMeanMs": fin(costDelta), "gpuPercent": fin(costPct),
                  "sharpnessHighFreqPercent": fin(sharpGain), "sharpnessEdgePercent": fin(edgeGain),
                  "motionMAEPercent": fin(ghostDelta), "lagCoefficient": fin(lagDelta)],
        "gates": ["costDelta<=10% or <=2.5ms": costPass,
                  "sharpnessHighFreq>=10% or edge>=5%": sharpPass,
                  "ghostMAE<=10% and lagNotWorse": ghostPass],
        "recommendTemporalDefault": costPass && sharpPass && ghostPass,
        "recommendSpatialFallback": !(costPass && sharpPass && ghostPass),
        "ghostStatus": ghostPass ? "ok" : "review",
        "sharpStatus": sharpPass ? "improved" : "not-improved",
        "costStatus": costPass ? "within-gate" : "over-10%"
    ]
    let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
    try data.write(to: outDir.appendingPathComponent("temporal-report.json"), options: .atomic)
    print(String(format: "GPU mean: native %.3f  spatial %.3f  temporal %.3f ms  (temporal-spatial %+.3f ms / %+.1f%%)",
                 nativeGPUM, spatial.gpuMean, temporal.gpuMean, costDelta, costPct))
    print(String(format: "Sharpness vs native: spatial edge=%.4f high=%.4f | temporal edge=%.4f high=%.4f  (high %+.1f%% edge %+.1f%%)",
                 spatial.edgeRatio, spatial.highRatio, temporal.edgeRatio, temporal.highRatio, sharpGain, edgeGain))
    print(String(format: "Ghosting: motionMAE spatial=%.3f temporal=%.3f (%+.1f%%)  lag spatial=%+.3f temporal=%+.3f (%+.3f)",
                 spatial.motionMAE, temporal.motionMAE, ghostDelta, spatial.lag, temporal.lag, lagDelta))
    print("Gates: cost=\(costPass ? "PASS" : "FAIL") sharpness=\(sharpPass ? "PASS" : "FAIL") ghost=\(ghostPass ? "PASS" : "FAIL") -> recommendTemporalDefault=\(costPass && sharpPass && ghostPass)")
    print("temporal-check: wrote \(outDir.appendingPathComponent("temporal-report.json").path)")
}

// MARK: - Main

do {
    let args = Array(CommandLine.arguments.dropFirst())
    guard let cmd = args.first else {
        throw TCError("Usage: temporal-check measure <Resources> <out> --mode ... | compare <native> <spatial> <temporal> [out]")
    }
    switch cmd {
    case "measure":
        try measure(try MeasureOptions(Array(args.dropFirst())))
    case "compare":
        let rest = Array(args.dropFirst())
        guard rest.count >= 3 else { throw TCError("compare needs native, spatial and temporal directories") }
        let out = rest.count >= 4 ? URL(fileURLWithPath: rest[3]) : URL(fileURLWithPath: rest[0]).deletingLastPathComponent()
        try compare(URL(fileURLWithPath: rest[0]), URL(fileURLWithPath: rest[1]), URL(fileURLWithPath: rest[2]), out)
    default:
        throw TCError("Unknown command \(cmd)")
    }
} catch {
    FileHandle.standardError.write(Data(("temporal-check: \(error)\n").utf8))
    exit(2)
}
